# Review: Task 6.0 - Sonda de respostas de e-mail e aposentadoria do warm-up

**Revisor**: AI Code Reviewer
**Data**: 2026-11-06
**Arquivo da task**: 6_task.md (publicada às 21:08:34 UTC; observação de uma semana até 13/11 pendente). Inclui a
migração da decisão K1 da 5.0 (`alertas_05c_limite_janela_mais_1h`, 20:56:25 UTC).
**Status**: MUDANÇAS SOLICITADAS **na sonda** (A1 e A2) · APROVADO o resto (remoção dos ramos 6 e 9, cron 37, motivo,
K1)

## Resumo

O que está no banco é o que está no repo, byte a byte:

- as duas migrações têm `statements[1]` com o md5 dos arquivos (`4bd3d51e…` e `e984bce6…`);
- os 7 corpos têm os md5 declarados, e o `ob_tick` continua em `066a986c`;
- o espelho do detector dá `85efb7fe`;
- a remoção dos ramos 6 e 9 foi provada de forma independente: os trechos tirados do **git** (espelho de antes da 5.0)
  reinseridos no corpo vivo devolvem `4274e8ef`.

A K1 está certa e coerente com a decisão: "uma janela + 1 h". O "limite 11h" da TP offer é a janela do mercado `us`
do LinkedIn (9–19 = 10 h) mais 1.

A reprodução de 60 dias também bate. Refiz a sonda publicada a cada 15 min e achei a mesma abertura (08/10 16:45, último
ponto às 19:45) e o mesmo maior silêncio normal (9,4 h em 26/10).

O problema é **o que a sonda mede**. A tarefa, o runbook e a techspec dizem que o `email_events` é gravado pelo
`resend-webhook`. Não é:

- o `resend-webhook` (v29 publicada) só chama `ingest_outbound_event` e grava no `outbound_events`;
- o `email_events` é gravado por um **cliente externo** (`axios/1.13.5`, IP 31.97.162.99, fora do Supabase) que chama
  `rpc/ingest_email_event_v1`. Entre 20:00 e 21:30 foram 266 chamadas para as 266 linhas novas.

O caso de 08/10, que a tarefa dá como "verdadeiro, o Resend entregou tarde", foi **esse alimentador externo parado**
de ~03h a ~19h UTC: 0 linhas no `email_events` enquanto o `outbound_events` recebia 250–370 eventos por hora. Os
nossos dois canos estavam em dia: o `resend-webhook` recebeu as 12 respostas com atraso 0, e o `email-inbound`
registrou as 13 em `messages_received` na hora. O stop-on-reply funcionou. Um operador que seguisse o "O que fazer" do
aviso iria conferir o Resend Receiving e o `email-inbound`, que estavam bons.

Disso saem dois furos:

- **A1:** a quebra do `email-inbound`, que era o que o ramo 6 vigiava, ficou sem sonda. Desde 28/07 ele é ponto único
  (o poller está desligado).
- **A2:** os envios contados vêm do **mesmo** alimentador. Se ele morre de sexta à tarde a segunda de manhã, a sonda
  **nunca** abre (19% dos instantes de morte simulados).

Há também o M1: o mínimo de 400 envios é fraco no estatístico. Ele só não pesou porque o volume histórico ficou
sempre bem acima dele.

Nada disso piora a produção: a sonda só avisa. Os ajustes são trocar a fonte das respostas e a dos envios, e subir o
mínimo. Pela grade da própria tarefa, o mínimo mais alto não muda nada no histórico.

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Publicado = arquivo | `md5(statements[1])` das migrações `20261106210834` e `20261106205625` × `tr -d '\r' \| md5sum` | `4bd3d51e7d0b0c425068a9e07db00561` (22.932 car.) e `e984bce6212115b89953708b855e2829` (4.118 car.) nos dois lados. Os arquivos já são LF |
| Corpos | `md5(prosrc)` em `pg_proc` às 21:26 | detector `85efb7fe`, motivo `c0489bf4`, fonte `email` `83fc5bdf`, `ob_email_respostas_limites` `9da026db`, `ob_email_respostas_mudas` `e322ef28`, `ob_motor_limite_sem_envio` `ee20aee4`, `ob_tick` `066a986c`, `warmup_health_alerts` `fda57e4e`, `ob_alert_reconcile_v2` `10357d91` |
| **17 peças (prova independente)** | split do corpo vivo em `E'\n  union all\n'`; split do espelho de `git show HEAD:` (corpo `684c0890`, 18 peças, antes da 5.0) | as 17 peças vivas têm a lista de md5 da migração. As peças 6 e 9 do **git** são byte a byte os `$r6$`/`$r9$` da migração. As 11 peças que nem a 5.0 nem a 6.0 tocaram (1–4, 7, 10–12, 15–17 do git) têm o md5 das vivas. **Corpo vivo com as peças 6 e 9 do git reinseridas = `4274e8ef1a53cdb82778795690e891f6`** |
| Prova reversa das outras 3 | `replace(prosrc vivo, $para$, $de$)` com os trechos lidos do `statements` no banco | fonte `email` → `08bcde6d`; motivo (2 trechos) → `7a857716`; `ob_motor_limite_sem_envio` → `1cd86005` |
| Espelho | corpo entre `as $function$` e `$function$;` de `ob_engine_alerts_campanha_parada.sql` | `85efb7fe…`, 39.519 car. = banco |
| Grants e atributos | `proacl`, `prosecdef`, `provolatile`, `proconfig` | novas: `{postgres=X, service_role=X}`, invoker, `limites` imutável com `search_path=""`, `mudas` estável com `search_path=public`. Detector, fonte `email` e motivo seguem `secdef` com `search_path=public` |
| **Quem grava o `email_events`** | `pg_proc` (quem insere), triggers de `outbound_events`, edge `resend-webhook` publicada (v29), `edge_logs` 20:00–21:30 | só `ingest_email_event_v1` insere. Ninguém no banco o chama, e o `resend-webhook` também não. As 266 chamadas vêm de `axios/1.13.5` (31.97.162.99), igual às 266 linhas novas. O `outbound_events` (266 linhas no mesmo período) vem das edges |
| **08/10, hora a hora** | contagem por hora de `email_events` × `outbound_events` (resend) × `messages_received` (e-mail) | `email_events`: **0 linhas de ~03h a 18h59**, e o atraso médio foi de 2,5 a 7,9 h quando voltou. `outbound_events`: 250–373 por hora e 12 `email.received` no horário. `messages_received`: 13 respostas, com `reply_at = updated_at` na hora. Nos 75 dias, é a **única** faixa com `outbound_events` ≥ 20 por hora e `email_events` = 0 |
| Reprodução 60 d | `ob_email_respostas_mudas(t, false)` a cada 15 min de 07/09 20:00 a 06/11 20:00 | 1 episódio: 08/10 16:45 → 19:45 (13 pontos). O maior silêncio por dia útil na faixa, desde 29/09: 27,1 h (08/10), depois 9,4 h, 8,8 h, 8,1 h, 8,1 h |
| **Nossos canos, 60 d** | intervalos entre chegadas consecutivas em `messages_received` (e-mail) e em `outbound_events` (`email.received`), desde 29/09 | nenhum intervalo ≥ 24 h nos dois; o maior foi de 23,2 h (domingo → segunda). 30 d: `messages_received` 238, `outbound_events` 237, `email_events` 238 |
| **Morte total do alimentador (A2)** | 745 instantes de morte T0, de hora em hora (29/09–30/10). Primeiro ponto t ≤ T0 + 7 d em que a sonda abriria: (A) envios lidos do `email_events`, que morre junto; (B) envios contados por fonte própria | (A) **139/745 nunca abrem**: sexta 56/97, sábado 24/96, domingo 24/96, segunda 35/96. (B) 0 nunca abrem; o atraso vai de 19 a 62 h em média, com máximo de 101 h (morte na sexta) |
| Volume × falso positivo (M1) | `email.received`/`email.sent` de 29/09 a 05/11; envios por dia útil | 287 / 29.878 = **0,96%**. Dia útil: mínimo de 286 envios, p10 de 421 |
| K1 | `ob_motor_horas_envio_canal(TP offer, 'linkedin', …)`, `ob_campaigns`, ramo 8 vivo (peça 7) | a TP offer tem janela de campanha 9–18 em Nova York, mas o LinkedIn conta a janela do **mercado** (05b, M2.4): `janela = 10` → limite 11. O ramo 8 abre com `x.horas >= x.limite`, com borda inclusiva |
| Suítes e mutantes | `query_logs` (`%MUTANTES%`, `%PLACAR%`, `%ARQUIVO%`, 20:40–21:35) × `md5sum` local | 06: `4d2c489c…` 44/44 às 21:06:53 (M0) e 21:09:57 (arquivo). Mutantes M1–M10 caem por asserção além da 39, e M11/M12 pela guarda. A rodada das 21:03 caiu inteira pelo literal de array, como declarado. 05: `9703ec24…` = arquivo, 65/65. M3 → 33, M14 → 33/37/65, M15 → 36/37/57, M18 → 17/30/65 |
| Rodadas reais | `cron.job_run_details` 38, `ob_alert_log`, `ob_alert_state`, `cron.job` | 20:45, 21:00, 21:15 e 21:30 com `succeeded`; 0 linhas em `ob_alert_log` desde 20:50. Estado: `campaign_stale` da TP offer e as 2 chaves do ICP B. O job 37 sumiu; o 36 (`warmup_tick`) teve 78 rodadas em 24 h, e o `warmup_log` não tem linha desde 28/09 |
| Consumidores das chaves | `grep` no repo inteiro (plugin, edges, docs) | nenhum código cita `resend_down` nem `webhook_silent:email_inbound` (plugin limpo; a edge v19 lê só `engine`/`email`). Ainda há docs que dão a cobertura como viva (B1) |
| Resíduo meu | — | só leitura. Nenhum `do`, nenhuma escrita |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `motor/alertas_06_sonda_respostas.sql` | ❌ Crítico na fonte da sonda | A1, A2, M1 (o patch do detector, o do motor e o cron estão certos) |
| `motor/alertas_06_sonda_respostas.test.sql` (44) | ⚠️ Problemas | M2 |
| `motor/alertas_06_sonda_respostas.mutantes.py` | ✅ OK | 0 |
| `motor/alertas_06_sonda_respostas.reproducao.sql` / `.ensaio.sql` | ⚠️ Problemas | A1 (o diagnóstico do 08/10) |
| `motor/alertas_06_rollback.sql` | ✅ OK | 0 (o cron volta com o segredo lido do Vault, sem literal) |
| `motor/alertas_05c_limite_janela_mais_1h.sql` / `alertas_05c_rollback.sql` | ✅ OK | 0 |
| `motor/alertas_05_calendario_campanha_parada.test.sql` (65) | ✅ OK | 0 |
| `motor/alertas_05_calendario_campanha_parada.mutantes_vivo.py` | ✅ OK | 0 (muta o `prosrc` vivo numa subtransação e roda a suíte; M0 sem mutação) |
| `motor/ob_engine_alerts_campanha_parada.sql` (espelho) | ✅ OK | 0 (`85efb7fe`) |
| `v2/implementacoes/INDEX.md` | ⚠️ Problemas | B1 (md5 batem; o warm-up continua "NO AR" na linha 18) |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` | ⚠️ Problemas | A1 (a fonte e o diagnóstico do 08/10 estão errados) |
| `6_task.md`, `techspec.md` | ⚠️ Problemas | A1 (techspec:206 e 119; 6_task:113 e 256) |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum. A mudança só mexe em alerta: não envia, não pausa e não toca em matrícula.

### 🟠 Problemas Altos

**A1 — A sonda vigia o alimentador externo do `email_events`, não o recebimento de respostas. A quebra do
`email-inbound`, que era o que o ramo 6 vigiava, ficou sem sonda.**

Onde: `alertas_06…sql:108-123` (`ob_email_respostas_mudas` lê `email_events`). A premissa está na techspec:206, no
runbook ("o `email.received` que o `resend-webhook` grava") e no `6_task.md:113,256`.

Os três canos que recebem o mesmo `email.received` do Resend:

| Cano | Quem grava | Para quê | 08/10 |
|---|---|---|---|
| `email-inbound` → `ob_register_inbound` → `messages_received` + `ob_stop_on_reply` | edge do projeto | **tirar quem respondeu da cadência** | 13 respostas na hora |
| `resend-webhook` → `outbound_events` | edge do projeto | analytics | 12 `email.received` com atraso 0 |
| cliente externo `axios` → `ingest_email_event_v1` → `email_events` | **fora do Supabase** (não está em doc nenhum; o doc do n8n diz que os ramos do Resend saíram em 28/07) | é o que a sonda e a fonte `email` (3.0) leem | **parado de ~03h a ~19h**, depois a fila veio com 2,5 a 7,9 h de atraso |

Consequências:

- o ramo 6 antigo media o `email-inbound`, porque a resposta de warm-up era gravada por ele no `warmup_log`. A sonda nova
  não mede esse cano. A tarefa admite isso como "limite conhecido", mas é justamente o caso que o RF-26 manda
  substituir, e o que o próprio aviso descreve ("quem responde não sai da cadência"). Desde 28/07 o `email-inbound` é
  ponto único (o poller está desligado), e agora está sem sonda;
- a única abertura dos 60 dias seria um aviso com diagnóstico e "O que fazer" errados: mandaria conferir o Resend
  Receiving e o `email-inbound`, que estavam bons. A classificação "1 verdadeira, 0 falsas" não se sustenta. Ela é
  verdadeira para "o alimentador do `email_events` parou" e falsa para "as respostas pararam de chegar";
- esse mesmo alimentador sustenta a fonte `email` inteira da 3.0: os denominadores e os bounces de
  `resend_conta_bounce`, `bounce_invalido` e `bounce_bloqueio`. Se ele parar, a fonte fica cega e não diz nada.

**Correção:**

1. Trocar a fonte das respostas da sonda por **`messages_received`** (canal e-mail, pela hora de chegada). É o efeito
   que importa, o stop-on-reply. Mesmo volume (238 em 30 d) e nenhum intervalo ≥ 24 h desde 29/09, ou seja, a mesma
   calibração. O 🟢 do motivo lê a mesma tabela.
   - Conferir antes qual coluna é a hora de chegada. Em 08/10, `reply_at = updated_at` na inserção. Se o upsert
     reescrever `updated_at`, usar `reply_at`.
   - Medir o custo: a leitura de 60 d sem índice estourou os 120 s do MCP. Um índice parcial em `(reply_at)` para o
     canal e-mail resolve.
2. Proposta (decisão K3): uma segunda chave barata, **`email_events_parado`**. Abre quando o `outbound_events`
   (resend) recebeu ≥ N eventos em 2 h e o `email_events` recebeu 0. Pega o 08/10 pelo motivo certo e avisa quando a
   fonte `email` da 3.0 fica cega.
3. Corrigir o diagnóstico do 08/10 e a fonte em `6_task.md`, techspec, runbook e no cabeçalho da migração e da
   reprodução.
4. Na suíte: uma fixture com `messages_received` mudo e `email_events`/`outbound_events` normais tem de abrir, e o
   caso inverso não pode abrir.

**A2 — Os envios são contados pelo mesmo alimentador que a sonda vigia. Se ele morre de sexta à tarde a segunda de
manhã, a sonda nunca abre.**

Onde: `alertas_06…sql:117-121` (`count(*) from email_events where event_type = 'email.sent'`).

A janela de envios `[agora − 72 h, agora − 24 h)` protege a morte num dia útil de manhã: no dia seguinte, a janela
ainda tem os envios de antes da morte. Mas se as primeiras 24 h de silêncio caem fora da faixa (sexta à noite, fim de
semana ou segunda cedo), quando a faixa volta a janela de 48 h já está **depois** da morte. Ela conta 0 envios, porque
os `email.sent` morreram junto, e continua em 0 para sempre. Na simulação, **139 de 745 instantes de morte** (19%)
nunca abrem:

- sexta: 56 de 97;
- sábado: 24 de 96;
- domingo: 24 de 96;
- segunda: 35 de 96.

O teste da suíte que congela esse comportamento é a 17: "segunda 15h depois de fim de semana sem envio: não abre".

**Correção:** contar os envios pela nossa própria gravação, não pelo webhook:

- `email_outbox.sent_at`, ou
- `ob_activities` `email_sent` (escrita pelo envio, em `ob_activities`, não pelo Resend).

Com isso, nenhuma morte fica sem aviso: no cenário B da simulação, o atraso máximo foi de 101 h, na morte de sexta.
Medir o custo da contagem de 48 h (hoje são ~2.000 linhas; usar o índice por `sent_at`/`created_at` que já existir, ou
criar um). Mutante: "envios do `email_events`" tem de cair numa fixture com envio próprio e sem `email.sent`.

### 🟡 Problemas Médios

**M1 — 400 envios em 48 h é pouco para dizer "seria muito improvável não chegar nenhuma resposta".**

A taxa medida é 0,96%. Com 400 envios em 48 h (~200 por dia), o esperado é **~1,9 respostas em 24 h**, e a chance
de zero é **~15% por dia útil**. Isso dá ~3 falsos por mês se o volume chegar perto do mínimo. Hoje ele não chega
(p10 de 421 por dia, ~840 em 48 h), mas há dias úteis com 286 envios. E a meta ("≤ 1 falso por mês") é justamente
sobre o que acontece quando o volume cai: fim de ano, campanhas acabando, feriado dos EUA com envio (Thanksgiving,
26/11). A reprodução não testa esse regime porque nunca passou por ele. O "0 falsos" é do volume de setembro a
novembro, não do limiar.

**Correção:** subir `envios_minimos` para **1.000–1.200**: ~4,8–5,8 respostas esperadas e P(0) ≤ 0,8%. Pela grade da
própria tarefa, de 0 a 1.200 a abertura histórica é a mesma, ou seja, não custa nada no histórico. É uma troca de uma
linha em `ob_email_respostas_limites()` (decisão K2). Outra opção é deixar o mínimo proporcional à taxa medida
(esperado ≥ 5).

**M2 — Asserções que passam pelo motivo errado ou que congelam um furo.**

- **30** ("recover 🟢 'respostas voltaram a chegar'"): o reconcile grava `opened_at = now()` (2026). Por isso o motivo
  procura `email.received > 2026-11-06…` e acha a **fixture do S1** (02/03/2032 14:59), não a resposta de 14/04 16:00
  que a asserção insere. Ela só confere o prefixo do texto, então passa com a prova errada. A 20 cobre o filtro
  `> opened_at`, mas a 30 não prova o que diz. Correção: conferir o texto inteiro, com a data, depois de ajustar
  `opened_at` da linha de estado para `t6` na própria transação.
- **17** dá como desejado o furo do A2. Ela continua certa para "sem envio próprio no fim de semana", mas precisa de
  uma irmã: "envio próprio na sexta, sem `email.sent` no `email_events`, segunda 15h: abre".
- Faltam as fixtures do A1 (cano certo mudo com os outros normais, e o inverso).

### 🟢 Problemas Minor

**B1 — Docs que dão como viva uma cobertura que saiu:**

- `v2/ARQUITETURA-v3-outbound-email.md:185` e `fase2/webhooks-outbound-events-feed-e-desligamento-n8n.md:130` ainda
  dizem que o ponto único do `email-inbound` é "mitigado pelo alerta `webhook_silent:email_inbound`";
- `INDEX.md:18` mostra o warm-up "🟢 NO AR (28/07)", mas ele não envia desde 28/09;
- o doc do n8n diz que o Resend saiu do n8n em 28/07, mas um cliente externo segue gravando o `email_events`
  (ver A1). Registrar quem é esse cliente.

**B2 — A retenção não tem saída se o cano for desligado de propósito.** Aberta, a chave só fecha com resposta. Se o
alimentador do `email_events` for aposentado, ou se o e-mail parar de vez, ela fica 🔴 para sempre no estado e no
resumo. Com a fonte do A1 (`messages_received`) o risco é o mesmo se o `email-inbound` for trocado. Hoje não há saída
⚪ prevista. Sugestão: anotar no runbook o fechamento manual, ou encerrar ⚪ quando não houver campanha de e-mail
`active`.

**B3 — Warm-up mascararia a sonda.** O alimentador externo não filtra o warm-up: em 60 d foram 3.779
`email.received` no `email_events` contra 513 no `outbound_events`. Se o cron 36 (`warmup_tick`, que segue rodando 78
vezes por dia útil sem enviar) voltar a mandar, as respostas do warm-up entram como "resposta" e escondem a parada
real. Isso some com o A1 (`messages_received` não tem warm-up, porque o `email-inbound` desvia antes). É mais um motivo
para a Karime decidir o cron 36 (K4).

**B4 — Código morto e réguas antigas (já anotado pelo executor; só confirmo):**

- o ramo `webhook_silent` do motivo, que ainda lê o `warmup_log` para `email_inbound`;
- o `ob_alert_digest` aceita a fonte `warmup` vazia;
- as asserções de md5 das suítes 3.0 e 4.0 caem por construção;
- o runner antigo da 5.0 está obsoleto.

Marcar as duas suítes como "md5 esperado desatualizado desde a 6.0" no cabeçalho, para ninguém ler isso como
regressão.

## Respostas aos pontos do orquestrador

1. **Publicado = arquivo:**
   - as migrações, os corpos e o espelho batem;
   - prova reversa do detector com os trechos tirados do **git**, não da migração: `4274e8ef`;
   - provas reversas da fonte `email`, do motivo e do limite: `08bcde6d`, `7a857716` e `1cd86005`.
2. **A sonda pega a falha certa?** Não (A1, A2):
   - "webhook do Resend parar": o `resend-webhook` não é lido;
   - parada do alimentador externo: pega, mas não se ela começar de sexta à tarde a segunda de manhã;
   - `email-inbound` quebrar: não vê.

   Sobre o resto:
   - `created_at` é a chegada **no nosso banco** (`default now()`), não o evento; o atraso do 08/10 foi nosso
     (alimentador), não do Resend;
   - a retenção só prende a chave para sempre se o cano for desligado ou o e-mail acabar (B2);
   - o 🟢 exige prova (`email.received` depois de `opened_at`), e a 20 prova o filtro;
   - feriado e campanha com pouco envio: M1;
   - horário de verão nos EUA: sem efeito, porque a faixa e os dias são em UTC;
   - chegada atrasada: conta como silêncio, como desejado, mas hoje é atraso do alimentador, não do recebimento.
3. **Cobertura:**
   - o ramo 9 (falha de envio do warm-up) ficou sem substituto, como o PRD aceitou; a parada de envio de e-mail segue
     coberta pelo `campaign_stale` (tipo e-mail) e pelo `batch_stuck`;
   - o ramo 6 (o `email-inbound`) **ficou descoberto** (A1);
   - nenhum código cita as chaves removidas; três docs ainda citam (B1).
4. **Suíte e mutantes:**
   - as asserções 30 e 17 têm os problemas do M2;
   - os mutantes estão certos e auditáveis (`query_logs`);
   - o `mutantes_vivo.py` testa o corpo vivo: lê o `prosrc` publicado, muta por `replace` com o trecho 1 vez, roda a
     suíte numa subtransação e tem M0.
5. **K1:** está coerente com "uma janela + 1 h":
   - a janela do LinkedIn é a do mercado `us` (9–19 = 10 h), por isso o limite é 11 h; a janela da campanha (9–18)
     não entra no canal LinkedIn desde a 05b;
   - no e-mail, uma campanha 9–18 fica com limite de 10 h;
   - a borda é inclusiva, presa pelas asserções 17, 30 e 65 e pelo M18.
6. **Reprodução:** refeita com a função publicada: a mesma abertura e a mesma curva. O diagnóstico dela é que estava
   errado (A1).
7. **Docs:**
   - os md5 no INDEX e no runbook batem;
   - a fonte da sonda e o 08/10 estão errados no runbook, na techspec e na tarefa (A1);
   - há docs desatualizados sobre a cobertura do inbound e o warm-up (B1).

## Decisões da Karime (separadas do que o executor faz sozinho)

- **K1 — Fonte das respostas da sonda (A1):**
  - (a) `messages_received`, o cano do stop-on-reply;
  - (b) `outbound_events`, o nosso `resend-webhook`;
  - (c) manter o `email_events`.

  Recomendo (a). É o que o aviso promete, e (b) não vê o `email-inbound`.
- **K2 — Mínimo de envios (M1):** subir de 400 para 1.000–1.200 em 48 h? Recomendo que sim: não muda nada no histórico
  e corta o falso positivo de volume baixo.
- **K3 — O alimentador externo do `email_events`** (`axios`, fora do Supabase): de quem é e se fica. A fonte `email` da
  3.0 inteira depende dele. Se fica, ganha a chave `email_events_parado` (A1.2). Se sai, a fonte `email` precisa migrar
  para `outbound_events` antes.
- **K4 — Cron 36 `warmup_tick`:** desligar? Ele não envia desde 28/09 e, se voltar, mascara a sonda enquanto ela ler o
  `email_events` (B3).
- **K5 — Limiar de horas (12–16 h × 24 h):** a tarefa já deixou isso com a Karime. Na fonte do A1, o histórico
  também tem folga: o maior intervalo em dia útil foi de 17,1 h, sempre de madrugada, fora da faixa.

## O que o executor corrige sozinho

- A2: envios contados por `email_outbox`/`ob_activities`, com mutante e fixture.
- A1.3 e B1: diagnóstico do 08/10 e fonte corrigidos na tarefa, techspec, runbook, cabeçalhos e nos docs da
  arquitetura e do n8n.
- M2: a asserção 30 com o texto inteiro e o `opened_at` da fixture; a irmã da 17; as fixtures do A1.
- B2: fechamento manual anotado no runbook.
- B4: cabeçalhos das suítes 3.0 e 4.0.
- Depois de K1/K2: uma migração âncora-aborta sobre `e322ef28`/`9da026db`/`c0489bf4`, com prova reversa e reprodução
  de 60 d na fonte nova (esperado: 0 aberturas).

## ✅ Destaques Positivos

- **A remoção dos ramos é refazível por terceiros.** As peças 6 e 9 do git são byte a byte as da migração, e a troca
  reversa sobre o corpo vivo fecha em `4274e8ef` sem usar nada da migração.
- A guarda da migração cobre os pontos certos: md5 de partida de 4 funções, cron agendado 1 vez, peça a peça, aborto se
  sobrar `warmup_log`, desagendar **antes** de limpar a fonte (B5 da 2.0) e aborto se a limpeza avisaria.
- A janela de envios defasada (`[−72 h, −24 h)`) é uma boa ideia: sem ela, o próprio silêncio derrubaria o volume (M6).
  O A2 é o que sobra dela.
- A retenção resolve o "fechou porque a faixa acabou" sem estado novo, lendo o mesmo estado da histerese.
- Os limites ficam num lugar só, imutável, com `search_path=""`.
- Os mutantes estão bem escolhidos. A rodada que caiu (literal de array) foi registrada, e não escondida.
- O rollback reagenda o cron com o segredo lido do Vault e foi testado num bloco desfeito.
- A K1 entrou numa migração mínima, com prova reversa e checagem de `limite(9) = 10` dentro dela.
- LGPD: só contagens e horários no aviso. A asserção 04 confere que não há `@` no detalhe.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (CLAUDE.md: patch âncora-aborta, espelho byte a byte, sem `catch` calado, só Vault) | ✅ |
| TypeScript/Node.js | — (sem edge nova) |
| Postgres (search_path fixo, grants mínimos, volatilidade, sem DROP) | ✅ |
| Logging / observabilidade | ❌ A1 (o aviso aponta o cano errado), A2 (morte sem aviso) |
| Regra de negócio (RF-25, RF-26, RF-31) | ⚠️ RF-31 ✅; RF-25 ⚠️ (M1); RF-26 ❌ (a sonda do inbound não foi substituída) |
| Testes | ⚠️ 44/44 e 65/65 nos bytes do arquivo, mutantes certos; M2 |

## Recomendações

1. Levar a K1, a K2 e a K3 à Karime. Depois, uma migração com A1 e A2, e suíte e reprodução refeitas na fonte nova.
2. Corrigir já os docs que dizem que o inbound está coberto e o diagnóstico do 08/10 (A1.3, B1). Quem ler hoje acha
   que o ponto único do `email-inbound` tem sonda.
3. Na observação até 13/11, acompanhar também o cano certo: a consulta 2 do `6_task.md` com `messages_received` no
   lugar de `email_events`.
4. Identificar o cliente externo que grava o `email_events` (K3) antes de qualquer desligamento do n8n.

## Veredito

**MUDANÇAS SOLICITADAS na sonda; APROVADO o resto.**

A aposentadoria do warm-up está certa e provada: os ramos 6 e 9 saíram, os 17 restantes ficaram byte a byte, o cron
37 foi desligado e o estado foi limpo. A K1 está certa e coerente com a decisão.

A sonda está no ar e não faz mal, mas vigia um alimentador externo, não o recebimento. Na única vez em que teria
aberto, os nossos canos estavam em dia. A quebra que o ramo 6 pegava (o `email-inbound`) ficou sem sonda, e a morte do
alimentador num fim de semana passa sem aviso. **A1 e A2 entram antes de a 6.0 ser marcada como feita.** A observação
até 13/11 pode seguir em paralelo.
