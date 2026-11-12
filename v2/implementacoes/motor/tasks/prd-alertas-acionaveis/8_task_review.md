# Review: Task 8.0 - Aviso "email_events parado" (o alimentador externo da fonte `email`)

**Revisor**: AI Code Reviewer
**Data**: 2026-11-09
**Arquivo da task**: 8_task.md (publicada às 13:50:41 UTC, migração `alertas_08_email_events_parado` `20261109135041`;
observação de 09/11 a 20/11 pendente)
**Status**: APROVADO COM RESSALVAS. Nenhum furo crítico ou alto. Quatro médios: dois deles (ME1 e ME4) são docs que
levariam alguém a fazer ou dizer a coisa errada, e o ME1 também é a decisão de desenho que a Karime precisa ver.

Escala: **MA** alto · **ME** médio · **MI** baixo.

## Resumo

A chave faz o que a K3 decidiu, e eu refiz a reprodução por conta própria:

- `ob_email_events_parado(t, false)` em 08/10: não abre às 10:45 nem às 11:00, abre às **11:15** ("há 7 h 38 min…
  105 evento(s)"), continua às 19:30 e some às 19:45;
- 24/07 18:15 e 21:45 e 19/08 08:15 não abrem (são os falsos de N baixo);
- reprodução minha, de **04/06** a agora (15.228 pontos, mais longa que a do executor): **1 abertura**, 08/10 11:15 →
  19:45, 🟢.

O reconcile não tem histerese de tempo (abre e fecha na rodada), então a simulação de estado da reprodução é a mesma
coisa que o cron faz. O custo está longe dos 8 s do `authenticator`: a varredura por tipo usa o índice
`(event_type, created_at desc)`, há 9 tipos e a fonte `email` inteira rodou em 101 ms.

O texto do aviso não traz endereço. A ação é executável pela Karime, que é a dona do sistema. Os envios do motor de
fato não dependem do `email_events`: o `resend-webhook` atualiza `email_outbox` e chama `ob_stop_on_bounce` pelo nosso
cano.

Os problemas estão em volta da chave, não no código dela:

- **ME1 — a regra mede o silêncio total do `email_events`, não os eventos que faltam nele.** Os dois canos têm a mesma
  chave por evento, e em 60 dias **nenhum** evento do nosso cano ficou sem par no `email_events`. Com isso, um
  anti-join daria o mesmo 08/10 mais cedo e pegaria as **duas outras falhas reais** do alimentador, que a tarefa não
  cita: 16/10 (46 min parado, 176 eventos) e 29/10 (atrasos de até 45 min com o resto fluindo). Também elimina o falso
  positivo que a regra atual tem quando o atrasado é o **nosso** webhook, que foi exatamente o caso de 24/07: até
  **8 h 27 min** atrasado, e não "10 a 40 min".
- **ME2** — o "Fechar à mão" do runbook não fecha: com o alimentador aposentado, a chave reabre na rodada seguinte com
  envio.
- **ME3** — a consulta de conferência da observação compara todos os tipos do nosso cano com só o `email.sent` do
  alimentador. Ela dá "parada" em **39 horas** de 60 dias com o alimentador vivo.
- **ME4** — o contrato do motor manda a skill dizer à usuária que os números de bounce do status ficam atrasados.
  Não ficam: o status lê `email_outbox`, gravado pelo nosso webhook.

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Corpos vivos | `md5(prosrc)` | `ob_email_events_parado` `5fa3d882`, `_limites` `eab72f0c`, fonte `email` `561c2823`, motivo `87067e8b`; `ingest_email_event_v1` `bd609b86`, `ingest_outbound_event` `5db1047a` (não tocadas) |
| Quem grava o `email_events` | `pg_proc` com `insert into email_events`; gatilhos; `edge_logs` 08–15 h | só `ingest_email_event_v1` (e o legado SendGrid, sem uso). 617 chamadas, todas `axios/1.13.5`. Nenhuma edge nossa cita `email_events`. Gatilho `email_events_apply_v2_after_insert` → `apply_email_event_v2` (ver MI5) |
| Tipos e providers | `email_events` e `outbound_events` (resend), 120 dias | só `provider='resend'` no `email_events`, 9 tipos. `opened` 45.435 × 45.435, `bounced` 1.953 × 1.953, `clicked` 3.876 × 3.876. `created_at` tem `default now()` nas duas tabelas, e nenhuma das RPCs o grava |
| **Pares por evento, 03/06 → hoje** | `outbound_events` (resend/e-mail) `left join email_events on dedupe_key = 'resend:'‖provider_event_id`, por mês | **0 sem par em 229.736 eventos.** O nosso atrasou > 60 min só em julho (3 eventos; máx. **8 h 27 min**, 24/07). O alimentador atrasou > 60 min só em outubro: 2.638 eventos, máx. 20 h 05 min |
| Falhas do alimentador em outubro | atrasados > 10 min por dia; contagem por 10 min | **08/10** 2.799 · **16/10 (sexta)** 138: `email_events` vazio de **15:58:06 a 16:44:44** com 176 eventos no nosso cano, 19 atrasados > 60 min (máx. 3 h 01) e 2 `bounced` · **29/10** 31: atraso de até 45 min com o `email_events` recebendo o resto |
| 08/10 hora a hora | contagem por hora dos dois canos | nosso cano 1–8/h de 01 h a 10 h e 333 às 11 h. O alimentador zerado de 03 h a 18 h e de volta às 19 h. **A abertura às 11:15 é 15 min depois do início do envio**, não 7 h depois da parada |
| A função em pontos escolhidos | `ob_email_events_parado(t, false)` | conforme o Resumo |
| Reprodução própria | `do` que termina em `raise`, 04/06 00:00 → 09/11, com retenção e `ob_alert_motivo` | `1 aberturas em 15228 pontos \| abre 08/10 11:15 fecha 08/10 19:45 resolvido` |
| Anti-join simulado (ME1) | pontos de 15 min com ≥ N eventos do nosso cano sem par no `email_events` em `[t−90, t−30 min)`, 03/06 → hoje | **N=3:** 08/10 (desde **07:30**), 16/10 e 29/10, mais nada. **N=10:** 08/10 (desde 11:45) e 16/10. **N=1:** os mesmos mais 24/07, em que o alimentador atrasou 14 min |
| Consulta da observação (ME3) | horas com nosso cano ≥ 10 e `email.sent` = 0 × todos os tipos = 0, 60 dias | 47 horas com `sent` = 0. Em **39** o alimentador gravou outros tipos (não era parada); 8 são as do 08/10 |
| Status da campanha (ME4) | `status-campanha-outbound/SKILL.md` §2; `fase2/resend-webhook.index.ts` | os bounces vêm de `email_outbox.status` e `ob_enrollments`, que o nosso webhook grava (linhas 124–169). Nada lê o `email_events` |
| Reconcile | corpo de `ob_alert_reconcile_v2_aplicar` (`f6338b6f`) | abre na 1ª rodada em que a chave aparece e fecha na 1ª em que some, com o motivo calculado antes do `delete`. A mudança de detalhe atualiza o estado sem mensagem |
| Rollback | leitura do arquivo (`b1b1cb2a…`) | volta os dois corpos pela troca inversa e renomeia as funções novas. Não rodei (ver *Não verifiquei*) |
| Resíduo meu | — | só leitura e dois `do` que terminam em `raise`, sem escrita |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `motor/alertas_08_email_events_parado.sql` (`65902317…`) | ✅ OK | ME1 (desenho), MI2, MI3 |
| `motor/alertas_08_email_events_parado.test.sql` (`fae61031…`) | ✅ OK | 1 baixa (dentro de ME1) |
| `motor/alertas_08_email_events_parado.reproducao.sql` (`b6428a26…`) | ✅ OK (refeita, bate) | 0 |
| `motor/alertas_08_email_events_parado.mutantes.py` | ✅ OK (placar conferido pelo orquestrador) | 0 |
| `motor/alertas_08_rollback.sql` (`b1b1cb2a…`) | ✅ OK | MI4 |
| `motor/tasks/prd-alertas-acionaveis/8_task.md` | ⚠️ Problemas | ME1 (dados), ME3, MI1 |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` (seção nova e bloco do topo) | ⚠️ Problemas | ME2, ME3, MI1, MI7 |
| `contrato-motor.md` (item 13) | ⚠️ Problemas | ME4 |
| `CLAUDE.md` (raiz, bullet *Health alerts*) | ✅ OK | MI2 (o "an hour" fixo) |
| `INDEX.md`, `tasks.md`, `qa_report.md` | ✅ OK | MI6 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. A chave só avisa e não mexe em campanha. O texto está dentro da LGPD. O custo está
na casa dos milissegundos, e a edge não mudou.

### 🟠 Problemas Altos

Nenhum.

### 🟡 Problemas Médios

**ME1 — A regra vigia o silêncio total do `email_events`. Comparar evento a evento custa o mesmo e pega o que ela
deixa passar.** Arquivo `alertas_08_email_events_parado.sql`, seção 1. É decisão da Karime, porque a K3 fixou a regra.

Os dois canos recebem o mesmo evento do Resend com a mesma chave: `email_events.dedupe_key = 'resend:' ‖
outbound_events.provider_event_id`, pelo índice único `uq_email_events_dedupe_key`. Em 229.736 eventos desde 03/06,
**nenhum** ficou sem par. A regra publicada ignora isso e olha só "o `email_events` gravou alguma coisa na hora?". Isso
tem três consequências:

1. **Falso positivo apontando o sistema errado.** O que abriu em 24/07 com N baixo foi o **nosso** webhook atrasado,
   não o alimentador:
   - o `sent` das 21:43:29 já estava no `email_events` desde 13:16:28 (8 h 27 min antes);
   - o `opened` das 18:01 estava lá desde 16:19.

   É o padrão de retentativa do Svix depois de o `resend-webhook` falhar (5 min, 30 min, 2 h, 5 h, 10 h). O
   `on conflict (dedupe_key) do nothing` do `ingest_outbound_event` só deixa entrar tarde o que falhou da primeira vez.

   Cenário concreto: o `resend-webhook` dá 5xx de sexta às 16 h às 17 h (deploy quebrado, Svix recusando), com ~300
   eventos. Os retries de +10 h caem no sábado às 02–03 h, quando o alimentador grava 0–3 eventos por hora. São ≥ 10
   eventos no nosso cano e nada no `email_events`: abre 🟡 "O sistema externo… não grava nada", e a Karime vai
   conferir o sistema dela, que está bom. Fecha 🟢 "O alimentador voltou" no primeiro `opened` do sábado, de novo
   falso. N = 10 só torna o caso menos provável. Não o impede.

2. **Falhas reais que não abrem.** As duas abaixo são do alimentador e ficam fora da regra:
   - **16/10 (sexta)**: o `email_events` ficou vazio de 15:58:06 a 16:44:44, com 176 eventos no nosso cano, 19 deles
     entregues com até 3 h de atraso, 2 `bounced`. Não abre por construção (46 min < 60);
   - **29/10**: o alimentador seguiu gravando, mas 31 eventos chegaram com até 45 min de atraso. Uma parada
     **parcial**, em que alguns eventos se perdem enquanto outros continuam (um tipo desligado no webhook do Resend
     dele, uma RPC que erra em parte dos payloads), nunca abre, porque "qualquer evento" fecha.

   A parada parcial cega justamente o que a chave quer proteger. Se só o `email.bounced` some, os avisos de bounce e a
   higiene ficam cegos com a chave fechada.

3. **O N custa caro em atraso.** O preço do N = 10 publicado (9,7 h de atraso médio, 61 h de máximo) vem de ter de
   separar "pouco volume" de "parada". Com a comparação por evento, essa separação já vem feita:
   - **N = 3 eventos sem par há mais de 30 min**, em `[t − 90 min, t − 30 min)`: **08/10 abriria às 07:30** (e não às
     11:15), mais 16/10 e 29/10, e mais nada desde 03/06;
   - com N = 10, só 08/10 (11:45) e 16/10.

   Custo: ~370 buscas por linha no índice único na hora mais cheia, a mesma ordem de grandeza da contagem que já é
   feita.

A suíte não tem o caso 1 (eventos no nosso cano que **já estão** no `email_events`). A asserção que o pegaria seria:
"10 eventos nossos com par no `email_events` criado 5 h antes, e o `email_events` vazio na hora: não abre". Hoje ela
falharia.

**Correção:** levar à Karime as opções (a) manter a regra e registrar o falso do caso 1 no runbook ou (b) trocar
para "≥ N eventos do nosso cano sem par há mais de M min", com N = 3 e M = 30 como ponto de partida e a
reprodução refeita. Nas duas opções, corrigir a 8.1 da tarefa e o runbook com os dados que ficaram de fora: o atraso
"medido em 7 dias" não vale para 60 dias (MI1), e 16/10 e 29/10 também foram falhas.

**ME2 — O "Fechar à mão" para o alimentador aposentado não fecha.** O problema está em `ALERTAS-MOTOR-RUNBOOK.md`,
seção nova, parágrafo *Fechar à mão*.

O procedimento manda chamar `ob_alert_reconcile_v2_aplicar('email', <conjunto sem a chave>)`. Isso apaga o estado, mas
na rodada seguinte `p_aberta` é falso e a condição de **abertura** continua valendo: o `email_events` segue vazio e o
nosso cano tem ≥ 10 eventos na hora em qualquer hora de envio. A chave reabre em ≤ 15 min e **posta 🟡 de novo**.

A seção da sonda de respostas, de onde o texto foi copiado, tem a ressalva "Só funciona se a condição de abertura não
valer mais". Aqui ela sumiu, e no caso descrito (alimentador aposentado) a condição vale sempre.

**Correção:** para a aposentadoria, rodar o `alertas_08_rollback.sql`, que tira a chave da fonte (o fechamento ⚪ sai
na rodada seguinte, como o próprio rollback avisa), em vez do reconcile manual. Também trocar a fonte dos avisos de
bounce e da higiene, como o texto já diz. Se quiser manter o reconcile manual, escrever a ressalva e o SQL concreto,
como na seção da sonda.

**ME3 — A consulta da observação marca "parada" com o alimentador vivo.** O problema está em `8_task.md`
(*Pendências*, consulta 2) e no runbook ("os dois canos na última hora").

A coluna `nosso_webhook` conta todos os tipos do nosso cano (`opened`, `delivered`, …). A coluna `alimentador_sent`
conta só `email.sent`. O comentário diz "o email_events não deveria ficar em 0 com o nosso cano em 10 ou mais". Em 60
dias, isso acontece em **47 horas**: em **39** delas o alimentador gravou outros tipos e não estava parado. Por
exemplo, à noite chegam só aberturas e entregas atrasadas.

A observação até 20/11 usa essa consulta para responder "se abrir, o alimentador parou de fato?". Ela mostra ~5 horas
por semana de "parada" que não existiu.

**Correção:** comparar os mesmos tipos nas duas colunas (sem filtro de tipo no `email_events`, ou `sent` × `sent`). O
melhor é a contagem de sem par do ME1, que responde a pergunta diretamente:

```sql
select date_trunc('hour', o.created_at) as hora, count(*) as nosso_webhook,
       count(*) filter (where e.id is null or e.created_at > o.created_at + interval '30 minutes') as faltou_no_alimentador
  from outbound_events o
  left join email_events e on e.dedupe_key = 'resend:' || o.provider_event_id
 where o.provider = 'resend' and o.channel = 'email' and o.created_at >= now() - interval '7 days'
 group by 1 order by 1;
```

**ME4 — O contrato manda a skill dizer à usuária uma coisa falsa.** O problema está em `contrato-motor.md`, item 13,
última frase do bullet novo: "com esse aviso aberto, os números de bounce do status ficam atrasados — diga isso, não
que a lista melhorou".

O `status-campanha-outbound` lê os bounces de `email_outbox.status` e `ob_enrollments` (SKILL.md §2), e quem grava
esses dois é o nosso `resend-webhook` (`fase2/resend-webhook.index.ts:124–169`, `ob_stop_on_bounce`). Nenhum número do
status vem do `email_events`. Com a chave aberta, a skill diria a uma usuária não técnica que o relatório dela está
atrasado quando ele está certo.

**Correção:** trocar por algo como "com esse aviso aberto, o relatório de status continua certo (ele não depende desse
sistema); o que fica cego são os **avisos** de bounce no canal e a supressão automática de domínio morto".

### 🟢 Problemas Minor

**MI1 — Números de atraso que não valem para os 60 dias.**

- `8_task.md` 8.1, o runbook e o cabeçalho da migração dizem "atraso medido em 7 dias: p50 0,5 s, p99,9 4,9 s, máximo
  9 s. Nenhum acima de 60 s", e o runbook escreve "os mesmos eventos do Resend no mesmo segundo". Em 60 dias o
  alimentador atrasou até 20 h (08/10), 3 h (16/10) e 45 min (29/10). O nosso cano atrasou até 8 h 27 min (24/07) e 1 min
  55 s (outubro e novembro).
- "24/07 … e 19/08 … o mesmo evento chegou aos dois canos com 10 a 40 min de diferença": em 24/07 a diferença foi de
  12 min a **8 h 27 min**, e quase sempre o atrasado foi o **nosso** webhook. Em 19/08 foram 36 min, do alimentador.

Correção: dizer que o atraso medido é de 7 dias e acrescentar o de 60 dias, com 16/10 e 29/10. Corrigir o "10 a 40 min"
e o sentido do atraso (o que alimenta o ME1).

**MI2 — "Na última hora" está fixo no texto, mas a janela vem dos limites.** O detalhe diz "na última hora" duas vezes,
e o `CLAUDE.md` e o contrato dizem "10+ eventos numa hora". A janela é `minutos_sem_evento`. O runbook diz que mudar é
"só trocar o corpo de `ob_email_events_parado_limites()`", mas trocar para 30 ou 120 min deixa o texto do aviso
errado. Correção: montar o trecho com `l.minutos_sem_evento` (por exemplo, "nos últimos 60 min"), ou registrar no
comentário dos limites que mudar a janela pede trocar o texto.

**MI3 — A retenção sem volume tranquiliza sempre.** Com a chave aberta e o nosso cano com 0 eventos, o texto diz
"(normal fora do horário de envio)", inclusive numa quarta às 15 h UTC. Nessa hora, os dois canos parados significam
que o Resend parou de mandar webhook ou que o nosso `resend-webhook` também morreu, e isso é pior, não normal.
Correção: pôr o parêntese só fora de dia útil 11–24 h UTC (a faixa em que a 8.1 mediu ≥ 10 em 92–100% dos pontos) e,
dentro dela, dizer "o nosso webhook do Resend também está sem eventos: conferir o Resend".

**MI4 — O rollback não pode ser repetido.**

- Ele renomeia as funções para `…_rollback_08`. Um segundo ciclo (aplicar, desfazer, reaplicar, desfazer) cai no
  `alter function … rename` porque o nome já existe. Falha segura, a transação volta, mas o procedimento não diz isso.
- A prova reversa do `_r08_patch` não confere que cada trecho aparece 1 vez, como o `_a08_patch` confere. A conferência
  final de md5 cobre o caso.

Correção: uma linha no cabeçalho ("2º rollback: renomear antes as `_rollback_08` antigas, por exemplo com sufixo de
data"). Opcional: a mesma contagem do patch.

**MI5 — O `email_events` alimenta mais uma coisa fora do motor.** O gatilho `email_events_apply_v2_after_insert` →
`apply_email_event_v2` grava `people.do_not_contact = true` e `email_status` no bounce e na reclamação. Quem lê isso é o
`ob_offer_email_eligible`, usado pelos carregadores de e-mail da Talent Pool (`ob_load_tp_email`,
`ob_load_tp_email_capped`; hoje sem cron, só manual). Com o alimentador parado, uma carga manual de e-mail da TP pode
pegar quem deu bounce no buraco, embora o `ob_suppression` gravado pelo `ob_stop_on_bounce` provavelmente o barre.

O aviso diz "Os envios … não dependem dele". Isso vale para o motor `ob_*`. Correção: uma linha no runbook, na lista
"quem lê o `email_events`". O texto do aviso pode ficar como está.

**MI6 — A reprodução da 7.0 mudou sem aviso.** O `alertas_07_reproducao_30d.sql` avalia a fonte `email` **publicada**,
na janela de 07/10 a 06/11. Refeito hoje, ele soma a abertura e o fechamento do 08/10 (2 mensagens com `notify`): a
fonte `email` passa de 22 para 24 mensagens (1,09 por dia útil) e o total sobe 2. O `qa_report.md` não diz que os
números da 7.0 são da fonte de antes da 8.0. Correção: uma linha no `qa_report` §2 ("números com a fonte `83fc5bdf`;
com a 8.0, +2 em 08/10, que é parada real").

**MI7 — O bloco do topo do runbook mostra os md5 de antes.** "Estado final em 06/11/2026" (linhas ~97–101) segue
dizendo fonte `email` `83fc5bdf…` e motivo `d7e585e9…`. O bloco logo abaixo diz que mudaram, e quem lê só o "estado
final" fica com o md5 velho. Correção: "(até 09/11; desde a 8.0, `561c2823…` / `87067e8b…`)".

## ✅ Destaques Positivos

- **A reprodução é refazível e bate.** Com a função publicada, de 04/06 a hoje, dá 1 abertura no 08/10 com o 🟢 certo.
  A simulação de estado da reprodução é a mesma coisa que o reconcile v2 faz, porque ele abre e fecha na rodada.
- **O `created_at` foi entendido certo.** Ele é a hora de gravação (`default now()`, nenhuma RPC o grava), e o backfill
  de 08/10 entrou com `created_at` da volta. Por isso a reprodução histórica enxerga o buraco.
- **As lições anteriores foram aplicadas:**
  - a asserção 25 ajusta `opened_at` para a fixture, que era o furo da 30 na 6.0;
  - a 14 cobre o tipo de evento novo na varredura por tipo;
  - o mutante M8 (só `email.sent`) cai em 7 asserções;
  - as bordas inclusiva e exclusiva das duas janelas estão presas (03, 07–10).
- **Custo pensado:** a varredura por tipo evita um índice novo numa tabela de 587 MB gravada por terceiros, e o
  executor explicou por que não usar `CONCURRENTLY` dentro da migração.
- **Os limites estão num lugar só**, `immutable`, com `search_path=''`. As funções novas só dão `EXECUTE` a
  `service_role`.
- **A conferência final pegou o G2** (a âncora que casa como substring). O desvio está registrado, não escondido.
- **Os limites conhecidos estão por escrito:** N = 10 é da Karime, a morte do nosso webhook não é coberta, e a
  aposentadoria do alimentador deixa a chave aberta para sempre.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões do repo (âncora-aborta, espelho = `statements[1]`, só leitura em produção, pt-BR) | ✅ |
| Postgres (`search_path` fixo, grants mínimos, volatilidade, sem `DROP`, sem índice novo) | ✅ |
| Regra de negócio (K3: abre, retém, fecha 🟢 com prova, qualquer dia e hora) | ✅ como decidida; ⚠️ desenho (ME1) |
| Observabilidade (o aviso aponta o culpado certo?) | ⚠️ ME1.1 (nosso webhook atrasado acusa o alimentador), MI3 |
| LGPD (texto sem endereço, sem identificador) | ✅ (asserção 06) |
| Docs e skill | ⚠️ ME2, ME3, ME4, MI1, MI7 |
| Testes | ✅ 38/38, mutantes certos; falta o caso do ME1.1 |

## Decisões da Karime (separadas do que o executor corrige sozinho)

- **K8.1 — Desenho da chave (ME1):**
  - (a) manter "60 min sem nada no `email_events` com ≥ N no nosso cano";
  - (b) trocar para "≥ N eventos do nosso cano sem par no `email_events` há mais de M min".

  Recomendo (b), com N = 3 e M = 30: 08/10 às 07:30 em vez de 11:15, 16/10 e 29/10 também avisam, e o webhook nosso
  atrasado deixa de acusar o sistema dela. Ela precisa dizer se 16/10 (46 min) e 29/10 (atraso parcial) são coisas
  sobre as quais quer ser avisada. Se não, M = 45–60.
- **K8.2 — O mínimo N**, se ficar a regra (a). Já está aberta na tarefa (10 × 5). Os dados do ME1 mudam a leitura: o
  falso de 24/07 foi o nosso webhook, e não um "atraso entre canos" simétrico.

## O que o executor corrige sozinho

- ME2: o *Fechar à mão* vira "rodar o rollback", ou ganha a ressalva e o SQL.
- ME3: a consulta da observação com os mesmos tipos ou com os sem par, em `8_task.md` e no runbook, antes de a
  observação usar a consulta.
- ME4: a frase do contrato (item 13).
- MI1, MI6, MI7: números e md5 nos docs.
- MI2 e MI3: o texto do aviso, numa migração âncora-aborta pequena (pode ir junto com a K8.1).
- MI4 e MI5: uma linha cada.

## Recomendações

1. **Antes de a observação contar:** corrigir a consulta 2 da `8_task.md` e do runbook (ME3). Sem isso, a régua da
   observação dá parada onde não houve.
2. Corrigir a frase do contrato (ME4). A skill lê o contrato a cada uso.
3. Levar a K8.1 à Karime com a tabela do ME1 (N × M × dias que abririam). Se for (b), fazer uma migração âncora-aborta
   sobre `5fa3d882` com suíte (incluindo o caso "nosso webhook atrasado não abre"), mutantes e a reprodução desde 03/06.
4. Trocar o *Fechar à mão* (ME2) e acertar os números de atraso (MI1).
5. Os baixos restantes: MI2, MI3, MI4, MI5, MI6, MI7.

## Veredito

**APROVADO COM RESSALVAS.** A chave está no ar, faz o que a K3 pediu e não faz mal: abre uma vez em cinco meses, no dia
certo, com o 🟢 certo. Ela custa milissegundos e o texto está dentro da LGPD. Não precisa sair do ar.

Correções exigidas:

- **ME3** e **ME4**, já. São uma régua e uma frase que levam a conclusões erradas.
- **ME2** antes de alguém precisar aposentar o alimentador.
- **ME1** depende da Karime. Os dados mostram que comparar evento a evento é estritamente melhor no histórico: mais
  cedo no 08/10, pega 16/10 e 29/10, e não acusa o sistema dela quando o atrasado é o nosso webhook. Mas a regra atual
  foi a que ela decidiu.

**Não verifiquei:**

- o rollback rodado (li o arquivo; o teste das 13:53 é do executor). Não rodei o script inteiro pelo `execute_sql`
  porque ele tem vários comandos fora de um `do`, e não tenho como garantir que o MCP os desfaça juntos;
- os mutantes rodados (o placar foi conferido pelo orquestrador);
- a simulação de atraso por N da 8.1 (1.296 instantes), que não refiz;
- o canal do Discord.

## Correções aplicadas (09/11, ~14:50–15:10 UTC)

Só arquivos do repo e testes em transação desfeita; **nenhuma migração nova**, nada em produção. ME1, MI2 e MI3 ficam
parados até a K8.1 da Karime.

| Achado | Correção | Prova |
|---|---|---|
| ME3 (consulta da observação) | `8_task.md` (*Pendências*, consulta 2) e runbook (*O alimentador parou de fato?*): compara evento a evento por `email_events.dedupe_key = 'resend:' ‖ provider_event_id` e conta, por hora, os eventos do nosso cano sem par ou com o par mais de 30 min depois (ignora os últimos 30 min). A consulta antiga (todos os tipos × só `email.sent`) saiu dos dois | rodada em 60 dias (10/09 → 09/11 13 h): marca só **08/10** (03–06 h e 08–19 h), **16/10** (15 h: 3 de 293; 16 h: 130 de 212) e **29/10** (13 h: 16 de 220), `sem_par` = 0 em todas. Das 47 horas da antiga, as 8 de 08/10 (11–18 h) são marcadas; **as 39 falsas, nenhuma** (em todas o `email_events` gravava outros tipos). Versão de 7 dias: 3,0 s (`explain analyze`), 0 horas marcadas |
| ME4 (contrato, item 13) | a frase "os números de bounce do status ficam atrasados" virou: o relatório de status **continua certo** (lê `email_outbox`/`ob_enrollments`, gravados pelo nosso webhook); o que fica cego são os **avisos** de bounce, a supressão de domínio morto e o aviso de reclamação | `contrato-motor.md` `47f8f9c2…` |
| ME2 (*Fechar à mão*) | runbook: virou *Aposentar o alimentador — não há "fechar à mão"*: explica que o reconcile manual apaga o estado mas a chave reabre e posta na rodada seguinte, e manda rodar `alertas_08_rollback.sql` (fecha ⚪ na rodada seguinte, com mensagem) e trocar a fonte dos avisos de bounce e da higiene. `8_task.md` *Desvios* 4 aponta para lá | — |
| MI1 (atraso entre canos) | medido em 60 dias, nos dois sentidos (126.119 pares, 0 sem par): `email_events` depois do nosso p50 0,6 s, máx. **20 h 06 min** (08/10), 3.243 acima de 60 s e 2.943 acima de 30 min, todos em 08/10, 16/10 (até 3 h 01 min; 157 > 1 min) e 29/10 (até 45 min); o nosso depois p50 0,07 s, máx. **1 min 56 s**, 3 acima de 60 s. 24/07 (fora da janela): o nosso até **8 h 27 min** no dia e o dela até **2 h 46 min**; nas janelas falsas, o nosso 12 min a 8 h 27 min depois em 4 de 5 eventos (102 min no `opened` das 18:01) e o dela 14 min no 5º; 19/08, o dela 36 min. Trocados o "7 dias … máximo 9 s / nenhum acima de 60 s", o "no mesmo segundo" e o "10 a 40 min" na `8_task.md` (8.1) e no runbook. O cabeçalho da migração e o comentário de `ob_email_events_parado_limites()` publicados ainda citam a medida de 7 dias: fica para a próxima migração da chave (K8.1) | `8_task.md` `e9d04d0d…`, runbook `48236fbb…` |
| MI4 (rollback repetível) | `alertas_08_rollback.sql`: renomeia para `…_rb08_<AAMMDDHHMMSSμs>` por `format('%I')` (≤ 54 caracteres), `create or replace` do patch temporário (roda 2× na mesma sessão) e a prova reversa conta cada trecho novo (1 vez) antes de desfazer, como o `_a08_patch` | arquivo **`b38587edae29b5e2a523ef1316480c43`** (8.281 B). Ciclo **rollback → reaplica a migração (`statements[1]` `65902317…`, lido do `schema_migrations`) → rollback** num `do` que termina em `raise`, às **15:04:28** (`query_logs`: `[ARQUIVO 8.0 rollback-2x alertas_08_rollback.sql md5=b38587ed… bytes=8281]` e `ROLLBACK 8.0 2x (desfeito)`): 1º → fonte `83fc5bdf`, motivo `d7e585e9`, 0 nomes de produção, 2 `_rb08_`; reaplica → `561c2823`/`87067e8b`, 2 de produção; 2º → `83fc5bdf`/`d7e585e9`, 0 de produção, **4** `_rb08_`; fonte `email` rodando nos três passos (2 chaves). Desfeito; o vivo seguiu `561c2823`/`87067e8b` |
| MI5 (gatilho fora do motor) | runbook, em "quem lê o `email_events`": `email_events_apply_v2_after_insert` → `apply_email_event_v2` grava `people.do_not_contact`/`email_status` no bounce e na reclamação; quem lê é o `ob_offer_email_eligible`, dos carregadores de e-mail da Talent Pool. ⚠️ Diferente do que o review disse ("hoje sem cron, só manual"): o `ob_load_tp_email_capped` roda pelo **cron 63** `ob_load_tp_email_daily` (`0 6 * * 1-5`, ativo; última rodada 09/11 06:00 `succeeded`). Registrado, sem mexer (campanha) | `cron.job` 63 e `cron.job_run_details` lidos às ~15:00 |
| MI6 (reprodução da 7.0) | `qa_report.md` §2: nota de que os números são da fonte `83fc5bdf` e que, com a 8.0, a reprodução soma +2 em 08/10 (fonte `email` 24, 1,09 por dia útil), sem reescrever os números | `qa_report.md` `d9852f03…` |
| MI7 (bloco "Estado final") | runbook: fonte `email` `83fc5bdf…` **até 09/11, desde a 8.0 `561c2823…`**; motivo `d7e585e9…` **até 09/11, desde a 8.0 `87067e8b…`**; a fonte passou a listar o alimentador do `email_events` | runbook `48236fbb…` |
| ME1, MI2, MI3 | **não aplicados** — dependem da K8.1 da Karime (desenho da chave e texto do aviso) | — |

md5 (LF) dos arquivos alterados nesta rodada: `alertas_08_rollback.sql` `b38587edae29b5e2a523ef1316480c43` ·
`8_task.md` `e9d04d0d25de5cc633ccbf5347dc526b` · `fase2/ALERTAS-MOTOR-RUNBOOK.md` `48236fbbe6d24a7b43fcd1386e0944d7` ·
`contrato-motor.md` `47f8f9c202a77f0a18ed4316be7ae62e` · `qa_report.md` `d9852f03afc5aed64c527f6714e60c11`.
A migração, a suíte (`fae61031…`), a reprodução (`b6428a26…`) e os mutantes não mudaram.

## Correções aplicadas — 8.0b (09/11, decisão K8.1 da Karime; publicada às 18:49:40 UTC)

Migração `alertas_08b_evento_sem_par` (`20261109184940`, `statements[1]` `860d1671c5a9abb40b34f9731529c05b` = arquivo).
Detalhes e números em `8_task.md`, seção 8.0b.

| Achado | Correção | Prova |
|---|---|---|
| ME1 (regra) | a chave compara evento a evento: 🟡 com **3+** eventos do nosso cano, das **últimas 24 h** e com **mais de 30 min**, sem o par no `email_events` pelo `dedupe_key` (índice único que já existia); retém enquanto restar 1; o nosso webhook atrasado não conta. Limites num lugar só: `ob_email_events_parado_limites()` `1df3d105…` (a da 8.0 renomeada `…_limites_v08`, fechada) | reprodução de **03/06 a 09/11 18:00** (15.337 pontos, `0bfb5a05…`, 18:06–18:09): **3 aberturas** — 08/10 05:30 → 09/10 07:30 (26 h), 16/10 16:30 → 19:15 (2,75 h), 29/10 14:00 → 14:30 (0,5 h) —, todas 🟢; nada em 24/07 (máx. 2 sem par) nem em 19/08; função conferida em 157 pontos, 0 diferenças. Suíte nova `d434de8c…` **36/36** antes (18:36:57) e depois (18:52:39); asserção 12 = o caso ME1.1 ("par criado 5 h antes: não abre"); mutante M9 (par anterior não vale) cai em 12–15 |
| ME1 (motivo) | 🟢 com a hora do primeiro par gravado depois da abertura para um evento que estava sem par nela; ⚪ se os sem par saírem da janela | asserções 21, 24, 25; mutante M10 cai em 24/25 |
| ME1 (custo) | nenhum índice novo (`uq_email_events_dedupe_key`) | pior caso a frio 1,63 s (6.485 candidatos, 04/09 12:00) e 1,51 s com o alimentador parado (08/10 19:00); 12 ms a quente hoje |
| MI2 (números fixos) | o texto lê `horas_busca` e `minutos_sem_par` dos limites ("nas últimas %s h", "depois de %s min", "das últimas %s h") | asserção 35 no corpo vivo; mutante M11 (números fixos) cai em 35 |
| MI3 ("normal fora do horário") | a frase saiu; o texto diz se a parada é total ("não grava nada desde …") ou parcial ("segue gravando outros eventos …") | asserções 03, 05, 11, 15; mutante M13 cai em 03/15 |
| MI1 (cabeçalho e comentário de 7 dias) | o cabeçalho da 8.0b traz a medida de 60 dias nos dois sentidos e diz que a de 7 dias só valia para 02–09/11; o comentário dos limites novos não cita atraso. O cabeçalho da `alertas_08` publicada não foi reescrito (migração aplicada) | `statements[1]` da 8.0b |
| ME2 (aposentadoria) | conferido contra a regra nova: com o alimentador desligado, os eventos seguem sem par e a chave não fecha; o runbook manda `alertas_08b_rollback.sql` e depois `alertas_08_rollback.sql` | rollback da 8.0b `f044fa51…` testado 2× numa transação desfeita às 18:24:35 (`ROLLBACK 8.0b 2x (desfeito)`) |
| Suítes vizinhas | motivo `2fd40e72…` preso na 02 P01, 03 P01 e 06 39; a 04 não mudou | do arquivo: 06 48/48 (18:54:27), 04 59/59 (19:07:22), 02 127/127 (19:22:22), 03 69/69 modo pós (19:36:51) |

A suíte da 8.0 (`alertas_08_email_events_parado.test.sql`, `fae61031…`) testa a regra antiga e cai por construção desde a 8.0b.
