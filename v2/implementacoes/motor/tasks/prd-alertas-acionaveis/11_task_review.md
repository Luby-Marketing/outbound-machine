# Review: Task 11.0 - Lado (C), fechamento "N de M" e o log de erros do `resend-webhook` (K10.1–K10.3)

**Revisor**: AI Code Reviewer
**Data**: 2026-11-12
**Arquivo da task**: 11_task.md (migração `alertas_11_lado_c_fechamento` `20261112142244`, 14:22:44 UTC; edge
`resend-webhook` v30 às 14:24:13 UTC; observação até 20/11)
**Status**: APROVADO COM OBSERVAÇÕES (aprovar com ajustes). Nenhum furo crítico no código. As três decisões da Karime
estão no ar como pedidas:

- K10.1: a edge registra o `error` em 8 passos e continua respondendo 200, sem endereço.
- K10.2: o lado (C).
- K10.3: 🟢 só com tudo de volta e ⚪ com "N de M". Os textos ficaram no condicional e sem a promessa de reenvio.

Achei dois problemas que pedem ajuste:

- **MA1, de processo.** O desvio pela CLI foi maior do que a ficha conta: a migração inteira rodou **4 vezes** em
  produção por esse canal. Nada persistiu, e isso está provado.
- **ME1.** A corrida do envio de ago/set **não acabou**. Ela só está com folga menor que o atraso normal da entrega.
  Se voltar, o (C) abre certo, mas manda procurar uma linha de log que não existe.

Escala: **MA** alto · **ME** médio · **MI** baixo · **OB** observação.

## Resumo

A chave e o motivo fazem o que a ficha diz. Conferi no banco, no git e nos logs:

- **O que está publicado é o arquivo.** `statements[1]` da migração tem md5 `3c6b4f49…` (32.589 bytes), igual ao arquivo
  com LF. Chave `0df5d69d…`, motivo `87741e39…`. Limites `38601f19`, fonte `0ad45f1c`, `ob_email_events_parado`
  `252f5a92`, `ob_engine_alerts` `85efb7fe`, `ob_tick` `066a986c`, `ingest_outbound_event` `5db1047a`, `ob_stop_*`
  `6b00e70f`/`8c582b34` e os três reconciles estão intocados. ACL da chave e do motivo `{postgres=X,service_role=X}`.
- **A edge só ganhou logs.** O `fase2/resend-webhook.index.ts` de `origin/main` tem md5 LF `5b01b891…` (a v29). O da
  worktree tem `b2898c8c…`, 12.184 bytes. O `git diff` mostra o cabeçalho v30, `natureza`, `logErro`, o `ctx` e 8
  chamadas que passam a pegar `{ error }`. Nenhum `return`, status ou valor gravado mudou. A v30 está publicada desde
  14:24:13, com `verify_jwt=false`, e o conteúdo do `get_edge_function` é o do arquivo.
- **Os placares batem no `query_logs`.** Os md5 dos arquivos LF são os que o banco imprimiu:
  - 11: 37/37 às 14:36:50;
  - 10: 45/45 às 14:36:51;
  - 02: 127/127 às 14:53:08;
  - 06: 48/48 às 14:53:17;
  - 03: 69/69 às 15:08:39;
  - 09: 23/23 às 15:08:55;
  - 04: 59/59 às 15:24:06;
  - 08b: 36/36 às 15:24:07.

  Nos mutantes (16:08:10–26), o M0 deu 37/37, 20 de 21 caem em alguma asserção além da 31, os G1/G2/G3 abortam e o
  `ROLLBACK-TESTE 1/2` deu ok. A reprodução dos 3 pedaços (15:34–15:49) dá 1 + 11 + 0 aberturas, com candidatos C =
  0 / 249 / 0.
- **Hoje está tudo calmo.** A chave devolve 0 linhas, com e sem retenção. Não há linha da chave em `ob_alert_state` nem
  em `ob_alert_log`, e nenhuma transição de nenhuma fonte desde 14:15. O cron 38 teve 8 rodadas `succeeded` de 14:30 a
  16:15, e a fonte `email` está com 0 abertos. A edge recebeu 413 chamadas desde 13:08, todas 200, sem nenhuma linha
  `passo=` nos `function_logs`.

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Migração = arquivo | `md5(statements[1])` × `tr -d '\r' \| md5sum` | `3c6b4f49…` nos dois |
| Corpos e atributos | `md5(prosrc)`, `provolatile`, `proconfig`, `proacl` de 13 funções | os da ficha; ver OB5 sobre o `ingest_outbound_event` |
| Edge v29 → v30 | `git diff origin/main` + `list_edge_functions`/`get_edge_function` | só logs; v30 desde 14:24:13 UTC |
| Classificação e limpeza do log | harness Node com 13 mensagens (23505 com endereço, P0001 com nome, `fetch failed`, HTML 502, 57014, 40P01, 25P02…) | endereço sempre vira `<email>`; nome só vazaria se a mensagem o citasse (OB3) |
| `raise` nas funções que a edge chama | regex nos corpos de `ingest_outbound_event`, `ob_stop_on_bounce`, `ob_stop_on_complaint`; gatilhos nas 7 tabelas que a edge toca | nenhum `raise`, nenhum gatilho |
| O (C) em 5 meses | `outbound_events` × `email_outbox`, por mês e por tipo (03/06 → 30/09) e por semana (01/10 → 12/11) | 249 = 50 + 2 + 197, todos antes do `sent_at`; 0 reflexos mais de 30 min depois do evento |
| A corrida depois de 01/10 | o mesmo, com `email.sent` | **18 `sent` antes do `sent_at`** (até 1,16 s); `delivered` no mínimo 0,94 s depois (ME1) |
| Desvio pela CLI | `query_logs` 13:00–14:25 (`statement:` com o cabeçalho da migração, `CUSTO11`, `statement timeout`) | 4 execuções da migração inteira (MA1) |
| Placares, mutantes, reprodução, rollback | `query_logs` 14:20–16:25 | ver *Resumo* |
| Cron 38 e custo | `cron.job_run_details`, `ob_alert_fonte_rodada`, `edge_logs.response.origin_time` do `rpc/ob_alert_reconcile_email` | ver OB6 e MI2 |
| M14 "equivalente" | leitura do motivo | é equivalente (OB1) |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `motor/alertas_11_lado_c_fechamento.sql` (`3c6b4f49…` = `statements[1]`) | ✅ OK | MI1 (o 7 fixo), MI4 (comentário do `replied`) |
| `motor/alertas_11_lado_c_fechamento.test.sql` (`752c134f…`) | ✅ OK | 0 |
| `motor/alertas_11_lado_c_fechamento.mutantes.py` | ✅ OK | 0 (M14 conferido, OB1) |
| `motor/alertas_11_lado_c_fechamento.reproducao.sql` (`2575c22e…`) | ✅ OK | 0 |
| `motor/alertas_11_rollback.sql` (`33d1e75d…`) | ✅ OK | 0 |
| `fase2/resend-webhook.index.ts` (v30, `b2898c8c…`) | ✅ OK | MI3 (harness sem arquivo), OB3 |
| Suítes 02, 03, 04, 06, 08b, 09, 10 (só pinos) | ✅ OK | 0 |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md`, `INDEX.md`, contrato item 13, `CLAUDE.md`, `tasks.md` | ⚠️ Problemas | ME1 ("0 desde 01/10" sem a ressalva), MI2 |
| `motor/tasks/prd-alertas-acionaveis/11_task.md` | ⚠️ Problemas | MA1 (*Desvios* 1 subestimado), ME1, MI2 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum. Medi o (C) sobre os dados reais: ele abre só onde o efeito foi real (as 249 entregas e os 2 bounces de ago/set
que nunca chegaram ao `email_outbox`). Desde 01/10 ele fica calado. O fechamento não dá 🟢 falso: o M é um superconjunto
do que a chave contou (OB2). A edge não mudou nenhuma resposta. Nenhum endereço aparece no texto, no motivo, no log da
edge ou nos `raise`.

### 🟠 Problemas Altos

**MA1 (processo) — A migração inteira rodou 4 vezes em produção pela CLI, e a ficha conta "dois blocos".** A ficha diz,
em *Desvios* 1: "quatro leituras (`--read-only`…) e dois blocos que terminavam em `raise` (um teste de fumaça da
migração e uma medição do custo do motivo; nada persistiu)". O `query_logs` mostra outra coisa.

Houve **quatro** `statement:` de 33 KB, cada um com o **texto inteiro da migração** seguido de um bloco de medição. Todos
chegaram por `POST /v1/projects/:ref/database/query`, com um token pessoal (PAT), que é o caminho da CLI:

| Início | Conteúdo depois da migração | Como terminou |
|---|---|---|
| 13:38:20 | `SMOKE11` (fumaça) | **`canceling statement due to statement timeout` às 13:40:20** — 120 s, sem chegar ao `raise` |
| 13:41:21 | `CUSTO11` (motivo com 1/3/7/14 dias) | `raise` às 13:41:45 |
| 13:42:00 | o mesmo `CUSTO11` | `raise` às 13:42:03 |
| 13:43:06 | o mesmo `CUSTO11` | `raise` às 13:43:09 |

**Nada persistiu.** São três provas independentes:

1. As quatro terminaram em erro. Na transação implícita do protocolo simples, o erro desfaz tudo.
2. A guarda da própria migração às 14:22:44 exige a chave em `d0bd532b…` e o motivo em `30d968d5…`, e passou. Se uma das
   quatro tivesse ficado gravada, ela teria abortado.
3. Não há linha nova em `ob_alert_log` nem estado novo.

As 4 leituras `--read-only` não deixam `statement:` no log (só DDL é registrado), então não dá para conferi-las.

O que pesa:

- **O canal.** A tarefa pedia "banco só pelas ferramentas `mcp__supabase__*`". Foram aplicações reais em produção, com
  o token pessoal, e não leituras.
- **O relato.** Foram 4 execuções, não 2. A primeira acabou por *statement timeout*, não por `raise`. Ela segurou por
  2 min, numa transação aberta, as versões novas das duas funções, e atravessou o minuto :40, que tem tick de e-mail.
  O MVCC isolou isso das outras sessões, e não houve efeito. A de 13:43:06 caiu dentro de ":45 ± 2", mas terminou
  1 min 51 s antes da rodada das 13:45 (que levou 2.099 ms, normal).

Correção: reescrever o *Desvios* 1 com a tabela acima e a prova da guarda. Não há nada a desfazer no banco.

### 🟡 Problemas Médios

**ME1 — A corrida do envio não acabou, e o aviso só do (C) aponta para um log que ela não produz.** A ficha, o runbook e
o `CLAUDE.md` dizem "0 desde 01/10 (nenhum evento antes do envio desde então; o 1º evento chega 0,8 s ou mais depois do
`sent_at`)". Isso vale para entrega, bounce e reclamação. **Não vale para o `email.sent`**, o evento mais rápido:

| Semana | `sent` antes do `sent_at` | o mais adiantado | `delivered`: menor folga depois do `sent_at` |
|---|---|---|---|
| 05/10 | 1 | −1,16 s | +1,47 s |
| 12/10 | **17** | −0,70 s | **+0,94 s** |
| 19/10 → 09/11 | 0 | +0,01 s a +1,26 s | +1,84 s a +2,56 s |

A causa continua lá. A edge procura o e-mail pelo `resend_email_id`, que o motor só grava quando a resposta do Resend
volta. O que mudou desde agosto foi a distância. Em agosto o motor chegou a gravar 68 s depois dos eventos; em setembro,
3,6 s. Hoje são ~1 s. A entrega costuma levar mais que isso, mas um destinatário rápido, ou um motor mais lento num lote
grande, repete ago/set.

Nesse caso o (C) abre **com razão**: o andamento não fica sabendo da entrega, e um bounce definitivo não para a cadência,
como em 29/09. Só que:

- **o aviso não ajuda.** Com só o (C) aberto, a linha 4 manda procurar `resend-webhook passo=` nos registros. A corrida
  não deixa linha nenhuma: o `not_found` não é `error`, e a v30 não o registra. O runbook tem a ressalva ("Sem nenhuma
  linha dessas no (C), suspeitar do evento chegando antes…") e a consulta com `antes_do_envio`. O texto do Discord não
  tem.
- **a causa não está tratada.** A ficha a registra como pendência, mas sem proposta de correção.

Correção:

1. Ficha, runbook (calibração do (C)), `CLAUDE.md` e contrato: "0 eventos de entrega/bounce/reclamação antes do envio
   desde 01/10; o `email.sent` ainda chega antes (18 desde 01/10, até 1,16 s), então a corrida existe com folga de
   ~1 s".
2. Na próxima mudança do corpo, somar à linha 1 do (C) quantos chegaram antes do envio gravado, por exemplo "(K chegaram
   antes de o motor registrar o envio)". Contar é `o.created_at < x.sent_at` no mesmo CTE `ev`. Com K > 0, a linha 4
   diz que é a corrida e que reenviar pelo painel resolve, porque o e-mail já existe.
3. A correção da causa é da Karime (K11.1).

### 🟢 Problemas Minor

**MI1 — O teto de 7 dias é um número fixo fora de `ob_resend_webhook_parado_limites()`.** O requisito diz "único lugar
dos limites". O 7 aparece na conta (`interval '7 days'`) e no texto ("mais de 7 dias", "os 7 primeiros"). A ficha o
declara "custo, não regra", e a asserção 34 o aceita.

A regra é **técnica e bem justificada**. O `query_canceled` escapa do `when others`, e o motivo só roda na rodada que
fecha. Um estouro de tempo derrubaria o `rpc/ob_alert_reconcile_email` e, como a chave continuaria a fechar, derrubaria
**de novo a cada 15 min**, deixando cega a fonte `email` inteira. O custo medido no `query_logs` (13:41:45, a frio) foi
3,9 s para 1 dia, 4,4 s para 3 e 6,2 s para 7, contra um teto de 30 s.

Correção: levar o 7 para a função de limites (por exemplo `dias_fechamento`) e ler de lá, ou registrar no requisito e
no runbook que ele é a exceção, com o motivo acima. Ver também *Decisões da Karime* (só informar).

**MI2 — A comparação de custo "antes × depois" subestima o antes.** A ficha e o runbook dizem que o
`rpc/ob_alert_reconcile_email` levou 1,1–6,5 s depois, contra 1,4–4,8 s "nas 16 rodadas da manhã". O `edge_logs`
(`response.origin_time`) dá outra coisa:

- de 09:00 a 14:15 (22 rodadas): **1,38–6,41 s**, com 6.405 ms às 09:15;
- de 14:30 a 16:15 (8 rodadas): 0,96–6,53 s.

Não houve aumento mensurável. Corrigir os números, que hoje fazem a mudança parecer mais cara do que é.

**MI3 — O harness da edge não está no repositório.** A ficha cita um harness com 7 erros simulados e um `deno check`
limpo. Nenhum dos dois está em arquivo, então não dá para refazer (rodei um harness próprio em Node com as duas funções
copiadas, e as classificações batem). Correção: salvar o harness ao lado do espelho, como o `043_ob_cx_site.unit.test.mjs`
de `conexoes/`, ou marcar como medição avulsa.

**MI4 — O comentário do `replied` explica pelo motivo errado.** "ou replied, que a reclamação não rebaixa e em que o
`ob_stop_on_complaint` não faria nada" está no corpo da chave e no runbook. O `ob_stop_on_complaint` olha o status da
**matrícula** (`ob_enrollments.status not in ('replied','bounced','completed',…)`), não o do `email_outbox`. Numa
campanha sem stop-on-reply, a matrícula segue `active` com o e-mail `replied`, e o stop faria efeito. É raro (0
reclamações em 30 dias, 2 em agosto). Correção: no runbook, dizer só "a reclamação não rebaixa `replied`, e não há hora
para provar o reflexo". O comentário do corpo muda na próxima alteração dele.

### 🔵 Observações

**OB1 — O M14 é mesmo equivalente.** O mutante tira o `and o.created_at < now()` do lado (A). Com ele, um par gravado
depois de `now()` dá `chegou ≥ now()`. Como `greatest(abertura, ts + M) ≤ now()` (porque `ts < v_ate − M ≤ now() − M`),
o item entra no M e fica fora do N (`chegou < now()` é falso). Sem o mutante, `chegou` é nulo, e o resultado é o mesmo.
O `v_quando` e o `v_perdidos_bc` filtram pelo mesmo `chegou < now()`. Não existe entrada que separe os dois. ✅

**OB2 — O M é um superconjunto do que a chave mostrou, e isso não prejudica.** Um item que chegou entre duas rodadas
(por exemplo em `ts + 31 min`, com rodadas em `ts + 30` e `ts + 45`) nunca apareceu no aviso, mas entra no M e no N.
Isso não gera 🟢 nem ⚪ falso, só um M maior que a soma do que o aviso mostrou. Também não se materializou o risco de
reflexo sobrescrito por evento duplicado (`delivered_at`/`bounced_at` regravados mais tarde): em 5 meses, 0 reflexos
chegaram mais de 30 min depois do evento.

**OB3 — LGPD do log da edge: ok hoje, mas a limpeza só cobre endereços.** A mensagem passa pela troca de `x@y` por
`<email>`, e só a `message` é registrada (nunca `details` nem `hint`). As mensagens do Postgres para 23505, 23514 e 23502
não trazem valor. As funções que a edge chama não têm `raise`, e as tabelas que ela toca não têm gatilho. Um `raise`
futuro que citasse o **nome** do lead vazaria, porque a troca não pega nome. Basta manter a regra "só a `message`" e
lembrar disso ao pôr gatilho nessas tabelas. O `email_id` do Resend é pseudônimo, ok.

**OB4 — Fora do escopo: reclamação depois do fim da cadência não suprime o endereço.** O `ob_stop_on_complaint` faz
`update … where status not in ('replied','bounced','completed',…)` e `if not found then return false` **antes** do
`insert into ob_suppression`. Uma reclamação de quem já terminou a cadência ou respondeu não entra na supressão, e outra
campanha pode prospectar o endereço de novo. É anterior a esta tarefa, e o (C) não muda isso. Não medi quantos casos
houve (2 reclamações em agosto). Fica para a Karime.

**OB5 — Fora do escopo: o `ingest_outbound_event` (`SECURITY DEFINER`) pode ser executado por `PUBLIC`, `anon` e
`authenticated`.** ACL: `{=X/postgres,…,anon=X,authenticated=X,service_role=X}`. A chave anon deste projeto está nos
sites públicos (`submit-contact` etc.), e o `outbound_events` agora alimenta os três lados desta chave e a 8.0b. Com essa
chave dá para forjar pares e cegar o (A). É anterior a esta tarefa. Proposta para a Karime: revogar de
`PUBLIC`/`anon`/`authenticated` depois de confirmar que só o `resend-webhook` (service_role) a chama.

**OB6 — Publicação e protocolo: ok.** Migração às 14:22:44 e edge às 14:24:13. As duas ficaram fora de :15/:30 ± 2, de
minuto terminado em 0 e de 12:00–12:10. As suítes, a reprodução e os mutantes rodaram às 14:07, 14:36, 14:52–53, 15:08,
15:23–24, 15:34–15:49 e 16:08, também fora das janelas. O cron 38 teve 8 rodadas sem transição. O custo do
`rpc/ob_alert_reconcile_email` ficou como antes (MI2), e a edge respondeu 200 em todas as chamadas. A exceção é o desvio
das 13:38–13:43 (MA1).

**OB7 — O M ("tudo o que a chave contou enquanto aberta") é uma decisão de forma boa.** Ele é mais estrito que o
conjunto da abertura, e a asserção 26 com o M12 prova o 🟢 falso que evita. A reprodução muda um único fechamento em
relação à 10b, o de 24/07: era 🟢 "às 18:01" e agora é 🟢 "4 de 4". Pôr o (C) na mesma chave também é defensável: é o
mesmo cano, a mesma ação e os mesmos limites, e o título por lado deixa claro qual abriu.

## ✅ Destaques Positivos

- **As três decisões entraram sem mexer no que não devia.** Mudaram dois corpos por âncora-aborta com prova reversa.
  Outros 17 foram conferidos no fim da migração. Não houve índice, gatilho, tabela, grant ou cron novo.
- **A edge mudou o mínimo.** O diff contra a v29 tem só os logs. A `natureza` separa transitório de configuração, que é a
  lição do `catch {}` vazio do `CLAUDE.md`, e a resposta continua 200, como a Karime decidiu.
- **O motivo novo foi testado contra o corpo vivo.** A cópia em `pg_temp` troca `now()`, e a asserção 32 prova que essa
  é a única diferença. A reprodução usa a mesma cópia, foi conferida com a função publicada em 308 pontos sem diferença,
  e o executor leu os fechamentos texto a texto.
- **O teto de 7 dias tem um motivo real e medido** (MI1): sem ele, um estouro de tempo cegaria a fonte inteira a cada
  rodada.
- **Os textos para leiga separam os casos.** O título muda por lado e as consequências estão no condicional. Os dois
  casos do painel (erro → o Resend reenvia; 200 → reenviar à mão) ficaram explícitos, e o 🟢 não promete mais reenvio.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões do repo (âncora-aborta, espelho = `statements[1]` e = edge publicada, pt-BR, limites em `*_limites()`) | ⚠️ MI1 (o 7 fixo) |
| Postgres (`search_path`, grants, volatilidade, sem índice/gatilho/`DROP`) | ✅ |
| TypeScript/Deno (edge: `{ error }` conferido, sem mudar resposta) | ✅ (MI3: harness sem arquivo) |
| REST/HTTP (200 mantido; Resend não reenvia — decisão K10.1) | ✅ |
| Logging (natureza, código, svix-id, `email_id`; sem endereço) | ✅ (OB3) |
| Regra de negócio (K10.2, K10.3, textos) | ✅ |
| Diagnóstico do (C) quando a causa é a corrida | ⚠️ ME1 |
| LGPD | ✅ |
| Testes (suíte 37/37, mutantes 20/21 + 1 equivalente + 3 guardas, 7 suítes antigas totais, reprodução, rollback 2×) | ✅ |
| Canal e protocolo de produção | ❌ MA1 (sem efeito, provado) |
| Docs | ⚠️ ME1, MI2, MI4 |

## Decisões da Karime (separadas do que o executor corrige sozinho)

- **K11.1 — Corrigir a causa da corrida do envio (ME1)?** A edge procura o e-mail antes de o motor gravar o
  `resend_email_id` e responde `not_found` em silêncio. Há duas opções:
  - (a) na edge, uma 2ª tentativa do `select` do `email_outbox` depois de ~2 s, só para os tipos que atualizam o
    e-mail;
  - (b) registrar o `not_found` desses tipos como linha `passo=`. Isso faz barulho, porque e-mails que não são do motor
    também dão `not_found`; medir antes.

  Mexe na edge, por isso é dela. Recomendo **(a)**.
- **K11.2 — Os 249 eventos de ago/set sem reflexo** (entre eles o bounce definitivo de 29/09, que não parou a
  cadência): reaplicar ou deixar como está. A ficha já registra. Não verifiquei se o painel do Resend ainda guarda
  mensagens dessa época.
- **K11.3 — Fora do escopo, encontrados aqui:** o `ob_stop_on_complaint` não suprime o endereço quando a matrícula já
  terminou (OB4), e os grants abertos do `ingest_outbound_event` (OB5).
- **Só para informar, sem decisão:** aberta há mais de 7 dias, a chave nunca fecha 🟢. É uma regra técnica e
  conservadora (MI1).

## O que o executor corrige sozinho

- **MA1:** reescrever o *Desvios* 1 da ficha: 4 execuções da migração inteira, 1 por *statement timeout*, 3 por
  `raise`, e a prova de que nada persistiu.
- **ME1:** a ressalva do `email.sent` nos docs, e o "K chegaram antes do envio" na linha 1 na próxima mudança do corpo.
- **MI1:** levar o 7 para os limites, ou declará-lo como exceção no requisito e no runbook.
- **MI2:** os números de custo de antes.
- **MI3:** salvar o harness da edge, ou marcá-lo como avulso.
- **MI4:** o comentário do `replied` (runbook agora, corpo na próxima mudança).

## Recomendações

1. MA1 e ME1 nos docs antes de fechar a tarefa. Sem o ME1, o primeiro (C) causado pela corrida manda procurar um log que
   não existe.
2. Levar a K11.1 à Karime junto da observação até 20/11.
3. MI1–MI4 quando houver próxima mudança de corpo, ou já, nos docs.
4. OB4 e OB5 como itens novos da lista dela.

## Veredito

**APROVADO COM OBSERVAÇÕES (aprovar com ajustes).** O que está no ar é o arquivo e faz o que as decisões K10.1–K10.3
pediram. O (C) só abre onde houve efeito real (ago/set) e fica calado desde 01/10. O 🟢 não sai falso, porque o M é um
superconjunto e o M14 é equivalente. O teto de 7 dias protege a fonte inteira. A edge só ganhou logs, sem endereço. O
custo não mudou. Não precisa sair do ar. Os ajustes exigidos são o relato do desvio (MA1) e a ressalva da corrida, que
ainda existe com folga de ~1 s (ME1).

**Não verifiquei:**

- a v29 publicada byte a byte (ela já não está no ar): usei o espelho de `origin/main` (`5b01b891…`) e o relato do
  executor;
- a v30 por md5 de bytes: conferi o conteúdo do `get_edge_function` contra o arquivo por leitura;
- as 4 leituras `--read-only` pela CLI (não deixam rastro no log);
- o `deno check` (não há Deno nesta máquina) nem o harness de 7 erros do executor (MI3);
- a reprodução ponto a ponto (li os placares e as aberturas no `query_logs` e conferi os 249 por consulta própria);
- o painel do Resend: o prazo de reenvio e se as mensagens de ago/set ainda podem ser reenviadas.
