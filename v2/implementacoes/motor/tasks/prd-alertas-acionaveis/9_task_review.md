# Review: Task 9.0 - Endereço da exceção `entrega_recente` só no 2º bounce (decisão K4)

**Revisor**: AI Code Reviewer
**Data**: 2026-11-09
**Arquivo da task**: 9_task.md (regra publicada às 20:20:36 UTC, `alertas_09_endereco_2o_bounce` `20261109202036`;
10 supressões tiradas às 20:24:17 UTC, `alertas_09b_tirar_supressao_1_bounce` `20261109202417`; observação até 20/11)
**Status**: APROVADO COM RESSALVAS. Nenhum furo crítico ou alto. A regra faz o que a K4 decidiu, a saída das 10
supressões está certa e provada por id, contagem e md5. Três médios: o rollback não desfaz o que a regra decidiu
enquanto esteve no ar (ME1); o estado "aguardando o 2º bounce" não deixa rastro legível, e a observação não tem como
medi-lo com as consultas dadas (ME2); e o procedimento LGPD da tabela de lote nova não é executável como está escrito
(ME3).

Escala: **MA** alto · **ME** médio · **MI** baixo.

## Resumo

A regra está certa nos pontos que importam, e conferi cada um no corpo vivo (`8a16d920…`) e nos dados:

- **Quem conta:** envios distintos (`coalesce(provider_message_id, event_id)`) com bounce `invalido_dominio` do
  **próprio endereço**, normalizado por `ob_email_endereco` (minúsculas, primeiro endereço de "Nome <x@y>"). É a mesma
  normalização que grava `ob_suppression.value` e que o `ob_is_suppressed` compara com `lower()`. A suíte prende isso:
  o 2º bounce de a2 vem como `Fulano <ZZT-A09-2@K4-…>` e soma com o 1º, minúsculo.
- **A janela:** `[ts − 30 dias, ts]`, inclusiva, até o próprio evento (`(ts, id) <= (r.ts, r.event_id)`). As duas
  bordas estão presas (a4 com exatamente 30 dias conta; a5 com 30 dias e 1 ms não conta).
- **O 1º bounce atrás do cursor:** a releitura vai de `min(ts da rodada) − 30 dias` até `v_ate`. Todo evento `r` da
  rodada tem `r.ts − 30 d ≥ min − 30 d`, então nenhum 1º bounce dentro da janela fica de fora. O M11 morre.
- **Que `ts`:** é `email_events.created_at`, a hora de **gravação** (`default now()`; nenhuma das RPCs de ingestão o
  grava). Medi o atraso do alimentador: 19 de 1.215 bounces em 60 dias chegaram com mais de 1 h, no máximo 20 h. A
  ordem de chegada não muda a decisão, porque o evento gravado depois sempre enxerga o de antes. O 2º a chegar é que
  suprime, seja qual for a hora real dos dois. Com 30 dias de janela, 20 h de atraso não pesam.
- **Duplicata:** hoje 0 bounce sem `provider_message_id` e 0 `provider_message_id` repetido (5.191 bounces). O
  fallback para o id do evento não morde.
- **Medida da janela refeita:** 271 endereços, 107 com 2º envio, intervalo ≤ 7 d em 78, ≤ 14 d em 94, ≤ 30 d em 106,
  máximo 68 d, 699 eventos = 699 envios. Bate com a tarefa número a número.
- **Custo:** na rodada com bounce de domínio morto, a releitura chama `ob_email_higiene_eventos_v2` sobre 30 dias
  (696 eventos, 0,58 s a frio). A leitura de 90 dias da A1 custa 1,19 s. Ensaio de 3,2 dias: **2,17 s a frio** e
  **0,38 s a quente** (a tarefa diz 0,35–0,39 s, a quente). O cron 127 roda como `postgres`, sem `statement_timeout`,
  e as rodadas desde 20:30 levaram 0,07–0,10 s. Nenhuma delas teve bounce `invalido_dominio`, então o ramo novo
  **ainda não rodou em produção** (MI2).

A 09b tirou as 10 certas e deixou as 2 certas. Recalculei a contagem por endereço sobre todo o `email_events`:
acante.ai 2 envios (31/10 e 03/11), flushingbank.com 2 (20/10 e 22/10), as 10 restantes 1 cada. O md5 do lote é
`bc73aed82eccac42b92c145a320d2120`. Nenhum valor do lote voltou a `ob_suppression`. A ACL é
`{postgres=arwdDxtm/postgres,service_role=ar/postgres}`, com RLS ligada e 0 políticas. O teste do rollback das 20:31
(`query_logs`) mostra as 10 linhas de volta com `to_jsonb(s) = linha`, nas duas rodadas.

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Corpos vivos | `md5(prosrc)` + leitura do corpo | limites `3e66b532`, decisão `d4efedc1`, rotina `8a16d920`, cargas `14722782`/`94458aa8`; eventos_v2 `8da6fbf1`, exceção `4d8c726e`/`16416f15` (intactas) |
| Normalização | corpo de `ob_email_endereco` e `ob_is_suppressed` | `lower` + 1º endereço do campo; `ob_is_suppressed` compara com `LOWER(p_value)` |
| `ts` e atraso | default de `email_events.created_at`; RPCs `ingest_email_event_*`; `created_at − payload.created_at` dos bounces de 60 dias | `now()`; nenhuma RPC grava `created_at`; 19/1.215 com mais de 1 h, máx. 20 h |
| Duplicatas | `email_events` bounced | 0 sem `provider_message_id`, 0 repetido |
| Janela (medida da tarefa) | por endereço desde 15/05 | 271 / 107 / 78 / 94 / 106 / 68 d / 699 = 699: bate |
| 10 que saíram × 2 que ficaram | contagem e datas por endereço, saída só com domínio e prefixo do id | 10 × 1 envio; acante.ai e flushingbank.com × 2 em 3 e 2 dias |
| Entregas ao próprio endereço | `email_events` delivered por endereço (saída por domínio) | flushingbank.com: 1, em 23/10 15:12, depois dos dois bounces; o endereço de `cd1885a3` (mt.gov, a matrícula viva): 6 entregas, a última em **29/09** |
| 2º bounce como sinal (contexto da K4) | todos os domínios, desde 21/05 | dos **110** endereços que receberam novo envio depois do 1º bounce, **107** voltaram a dar bounce e 3 receberam. Dos 107 com 2 bounces, 1 recebeu depois (flushingbank.com) |
| Matrículas dos 12 | `ob_leads` × `ob_enrollments` × `ob_campaigns` | 1 viva: `6b328383` (mt.gov, `bf7ff8f9` ativa) `waiting`, 10/11 12:00 UTC; o resto `completed`; nenhum `hard_bounced`/`do_not_contact`/`unsubscribed` |
| Lote e ACL | `ob_email_supressao_desfeita`, `pg_class.relacl`, `pg_policies` | 10 linhas, md5 `bc73aed8…`, 0 de volta em `ob_suppression`; ACL e RLS como na tarefa |
| Crons | `cron.job_run_details` do 127 desde 18:10 | todos `succeeded`, 0,04–0,26 s; `ultimo_resultado` com a chave nova; nenhum `invalido_dominio` desde 20:20 |
| Placar e mutantes | `query_logs` (`%PLACAR%`, `%MUTANTE alertas_09%`, `%ROLLBACK 9.0%`) | suíte 23/23 às 20:08:15 (mig `13f3e947`, sui `a05ec506`) e **23/23 do arquivo depois de publicar às 21:04:58** (rodada do orquestrador, `sui md5=a05ec506`, 29.333 B); 16 mutantes + 3 de guarda conforme a tabela da tarefa; rollback 2× às 20:31:41; suíte 04 editada: sem placar no `query_logs` até 21:12 |
| Custo | `clock_timestamp()` em volta de `eventos_v2` (30 e 90 d) e de um ensaio de 3,2 dias, rodado 2× | 0,58 s / 1,19 s; ensaio 2,17 s a frio, 0,38 s a quente |
| Docs × banco | INDEX, `tasks.md`, techspec, runbook, contrato item 13, `qa_report` §7.5, cabeçalho da 04 | md5 e números batem; achados em ME2, MI4 e MI7 |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `motor/alertas_09_endereco_2o_bounce.sql` (`13f3e947…` = `statements[1]`) | ✅ OK | MI2 (custo), MI4 (limite conhecido) |
| `motor/alertas_09b_tirar_supressao_1_bounce.sql` (`d453af88…` = `statements[1]`) | ✅ OK | ME3 (LGPD da tabela), MI7 (comentário) |
| `motor/alertas_09_endereco_2o_bounce.test.sql` (`a05ec506…`) | ✅ OK | MI1 |
| `motor/alertas_09_endereco_2o_bounce.mutantes.py` (`85bc2a57…`) | ✅ OK (placar no `query_logs`) | MI3 |
| `motor/alertas_09_endereco_2o_bounce.reproducao.sql` (`804e601f…`) | ✅ OK (lida; resultado no `query_logs` das 20:04:36) | 0 |
| `motor/alertas_09_rollback.sql` (`b90b98ce…`) | ⚠️ Problemas | ME1 |
| `motor/alertas_09_rollback.teste.sql` (`129536f8…`) | ✅ OK | ME1 (não cobre o que aguardou) |
| `motor/alertas_04_higiene_email.test.sql` (`a1375645…`) | ✅ OK (lida; **não rodada do arquivo** até o fim deste review) | MI5 |
| `motor/tasks/prd-alertas-acionaveis/9_task.md` | ⚠️ Problemas | ME2, MI3 |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` (higiene e "Tirados em lote") | ⚠️ Problemas | ME1, ME2, ME3, MI4 |
| `INDEX.md`, `tasks.md`, `techspec.md`, `qa_report.md` §7.5, contrato item 13, cabeçalho de `alertas_04_higiene_email.sql` | ✅ OK | 0 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. A regra só deixa de suprimir na exceção `entrega_recente`, e nada mais muda: a
supressão do domínio inteiro e as outras quatro exceções seguem iguais, como provam a reprodução evento a evento e os
11 md5 intocados. Nenhum endereço aparece em arquivo, retorno ou log.

### 🟠 Problemas Altos

Nenhum.

### 🟡 Problemas Médios

**ME1 — O rollback não desfaz as decisões que a regra tomou enquanto esteve no ar.** `motor/alertas_09_rollback.sql`
(cabeçalho: "desfaz a tarefa 9.0") e o runbook ("voltam com `motor/alertas_09_rollback.sql`").

O rollback recoloca as 10 linhas e devolve os 3 corpos, e isso está provado. Mas o endereço que der o 1º bounce
`entrega_recente` entre 20:20:36 e o rollback fica como `aguardar_2o_bounce`, e o cursor passa por ele. Com o corpo
antigo de volta, ninguém relê esse evento:

- **a regra antiga o suprimiria; depois do rollback ele não fica suprimido;**
- o 2º bounce dele, se vier, o suprime pela regra antiga, que suprime no 1º;
- se não vier, ele fica sem supressão para sempre.

Hoje são 0, porque não houve bounce `invalido_dominio` desde 20:20. O número cresce com o tempo, e o rollback não
avisa. O teste do rollback não cobre esse caso: ele mede o lote e os corpos, não as rodadas que aconteceram no meio.

Correção barata: a releitura é idempotente. A I01 da 09 e a I02 da 04 provam isso. Domínio e endereço já suprimidos
viram "já", e uma reclamação já registrada é pulada pela `alert_key`. Então o rollback pode ganhar um passo final:
voltar o cursor para o instante da publicação e deixar a próxima rodada do cron refazer as decisões com o corpo antigo.

```sql
-- 4) as decisões tomadas pela 9.0 (aguardar_2o_bounce) voltam a ser tomadas pela regra antiga
update ob_email_higiene_cursor
   set ultimo_created_at = least(ultimo_created_at, '2026-11-09 20:20:36+00'), ultimo_id = '00000000-0000-0000-0000-000000000000'
 where nome = 'principal';
```

Com isso, mais uma frase no cabeçalho e no runbook. Se preferir não mexer no cursor, basta dizer no cabeçalho que o
rollback não refaz o que aguardou e dar a consulta do ME2 para listar esses casos.

**ME2 — O estado "aguardando o 2º bounce" não deixa rastro, e a observação não consegue medi-lo.** `9_task.md`
(*Pendências*, consultas da observação) e o runbook, linha ~504 ("O 1º sai na lista da rodada como
`aguardar_2o_bounce` e conta em `ultimo_resultado`").

- A `lista` só existe no retorno da função. O pg_cron guarda `"1 row"` em `return_message`, como o review da 4.0 já
  tinha visto (M3).
- `ultimo_resultado` grava `v_res - 'lista'`, só com o **contador** da última rodada, e ele é sobrescrito a cada
  10 min.
- A 1ª consulta da observação mostra só a última rodada. A 2ª mostra só as supressões novas.

A pergunta da observação é se os que aguardam recebem depois, ou se viram 2º bounce. Nenhuma das duas consultas
responde a ela, e nenhum lugar diz quem está aguardando agora. Daqui a uma semana, "aguardou e recebeu" será
indistinguível de "nunca passou pela regra".

Correção: pôr no runbook e na `9_task.md` uma consulta só de leitura que recalcula pelo `email_events`. Ela agrupa por
domínio e não mostra endereço. Rodei agora: mt.gov 6 aguardando (1 recebeu depois), bitsofstock.com 1,
conceptcompany.com 1 (cerebrae e tcrest têm o bounce fora dos 30 dias).

```sql
-- endereços com 1 bounce de domínio morto em 30 dias e sem supressão = aguardando o 2º (exceção entrega_recente)
with b as (
  select e.endereco, e.dominio, count(distinct coalesce(e.provider_message_id, e.event_id::text)) as n, max(e.ts) as ult
    from public.ob_email_higiene_eventos_v2(now() - interval '30 days', null, now() - interval '1 minute', 1000000) e
   where e.tipo = 'bounce' and e.categoria = 'invalido_dominio' and e.endereco is not null
   group by 1, 2)
select b.dominio, count(*) as aguardando, max(b.ult) as ultimo_bounce,
       count(*) filter (where exists (select 1 from email_events x where x.event_type = 'email.delivered'
                                        and lower(btrim(x.email_to)) = b.endereco and x.created_at > b.ult)) as receberam_depois
  from b where b.n = 1 and not public.ob_is_suppressed(b.endereco, 'email')
 group by 1 order by 2 desc;
```

Se a Karime quiser o histórico, o que cabe na LGPD é guardar só os `event_id` aguardando, sem endereço. Isso é
mudança de corpo e fica para depois. Por ora, a consulta resolve.

**ME3 — O procedimento LGPD da tabela de lote não é executável como está escrito, e o rollback ressuscita o endereço.**
`alertas_09b_tirar_supressao_1_bounce.sql` (comentário da tabela) e runbook ("num pedido de exclusão do titular,
apagar a linha dele lá também").

- `service_role` só tem `select, insert`, e o `execute_sql` do MCP recusa qualquer bloco com `DELETE`. Sobra um único
  canal, o SQL Editor como `postgres`, e o runbook não o cita.
- Se a linha não for apagada antes de um rollback, o passo 1 do rollback recoloca o endereço em `ob_suppression`. O
  dado de alguém que pediu para ser esquecido volta a existir.
- A tabela não tem prazo. Ela guarda 10 endereços indefinidamente "para o rollback", e o rollback só faz sentido nas
  semanas da observação.

Correção, só em docs:

1. no runbook, dizer o canal: SQL Editor, `delete from ob_email_supressao_desfeita where linha ->> 'value' = '<e-mail>'`;
2. dizer também que isso vem **antes** de qualquer rollback;
3. registrar um prazo, por exemplo apagar o lote ao fim da observação (20/11), se a K4 ficar. O apagar é gesto da
   Karime, pelo mesmo canal.

### 🟢 Problemas Minor

**MI1 — Na suíte 09, o resumo da carga é testado com `>=`, e ele conta como "aguardando" quem já está suprimido.**
`alertas_09_endereco_2o_bounce.test.sql`, C01: `(… ->> 'enderecos_aguardando_2o_bounce')::int >= 7`.

- O esperado exato é 7: a1, a3, a3b, a5, a6, a10 e a15. **a15 é o manual, já suprimido.** Na rotina, quem já está
  suprimido cai em `endereco_ja_suprimido` antes da contagem. No resumo da carga, ele entra como "aguardando". O
  contador da carga, portanto, não quer dizer o mesmo que o da rotina.
- Com `>=`, um mutante que contasse qualquer endereço `so_endereco` como aguardando passaria na C01. O M2 (mínimo 3)
  já passa por ela, e só cai em C03/C04.
- O retorno da carga **real** (`v_c2`) não passa pela checagem de `@`. A C02 só olha o ensaio. O risco é baixo,
  porque o retorno real tem a mesma forma e mais o `gravado`.

Correção: na carga, excluir do resumo os endereços já em `ob_suppression`; na C01, `= 6`, ou `= 7` com comentário
sobre a15; e `position('@' in v_c2::text) = 0` na L01.

**MI2 — O ramo novo ainda não rodou em produção, e lê de novo o que a A1 já leu.** Nenhuma rodada do cron 127 desde
20:30 teve bounce `invalido_dominio` (20:50: 1 de outra categoria). O ramo novo só roda quando há um. A prova de
comportamento até aqui é o 23/23 antes de publicar, com o mesmo md5, e o ensaio que rodei (3 aguardando, 0
suprimidos, igual à reprodução). O custo cabe: 0,38 s a quente e 2,17 s a frio, sem `statement_timeout` no cron.

A releitura de 30 dias, porém, é um subconjunto da leitura de 90 dias da A1 sempre que a rodada é recente: as duas
chamam `eventos_v2` com a mesma função de região, linha a linha. Otimização opcional, para quando mexerem no corpo: ler
os bounces `invalido_dominio` uma vez, de `least(v_ate − 90 d, min − 30 d)`, e derivar dela `v_falhou_us` e
`v_bounces_end`. Na observação, conferir a 1ª rodada com `enderecos_aguardando_2o_bounce > 0`.

**MI3 — O runner de mutantes só funciona contra o estado de antes.** A guarda da migração exige `b556affc…`, e o vivo
agora é `8a16d920…`. Rodado hoje, todo mutante dá "SEM PLACAR". Para rodar de novo, o envelope precisa executar
`alertas_09_rollback.sql` na mesma transação antes de cada mutante. O teste do rollback mostra que isso funciona.
Registrar no docstring.

Detalhe da `9_task.md`: a 1ª rodada não parou no M12. O `query_logs` tem o `MUTANTES alertas_09 …` final às
20:15:23, com M0–G3. Só a resposta do MCP é que caiu.

**MI4 — Dois limites conhecidos não estão escritos.**

- **Bounces isolados a mais de 30 dias nunca suprimem.** O caso: endereço morto num domínio que segue recebendo,
  tocado por campanhas de um e-mail só, com mais de 30 dias entre elas. Ele dá um bounce por campanha, para sempre.
  cerebrae.com (bounce em 03/09) e tcrest.com (28/08) já estão nessa situação: um envio novo dá contagem 1 de novo.
  Pelos dados é raro (1 dos 107 pares passou de 30 dias, com 68). Numa cadência de vários e-mails, o 2º toque
  resolve.
- **A janela mede a hora de gravação.** Um backfill do alimentador (como o de 08/10) grava de uma vez eventos de horas
  diferentes e encurta o intervalo aparente. Só pode levar a suprimir antes, nunca depois.

Correção: uma linha cada no runbook, na seção da higiene.

**MI5 — A suíte 04 perdeu o caso positivo de `entrega_recente`.** As 7 asserções mudadas (C07, D01, D03, T01, T02,
T04, I02) continuam cobrindo a **classificação** da exceção. A D03 mostra `aguardar_2o_bounce:entrega_recente` para
`entrega-a04` (entrega antes) e para `depois-a04` (entrega depois). O que mudou: o caminho "entrega_recente →
suprime" agora só existe na 09. Daqui em diante, a 04 sozinha não basta para nenhuma mudança na higiene. Pôr isso no
cabeçalho da 04 ("rodar junto com a 09").

Não verifiquei se algum mutante da 04 sobrevive com as asserções novas: o runner dela também tem a guarda no md5
antigo. A 04 editada não tinha rodado do arquivo até o fim deste review. O orquestrador ia rodá-la às 21:03–21:15.

**MI6 — `tcrest.com` tem outro sinal que a higiene não lê.** São 5 bounces `bloqueio` (`ContentRejected`), de 10/08 a
11/09, e 4 entregas até 09/10. O endereço não está morto: o filtro de conteúdo dele recusa o nosso. A K4 não mudou
isso, e não há matrícula viva. Fica como pergunta (abaixo), não como correção.

**MI7 — Comentário da 09b: "4 domínios"; são 5** (mt.gov, bitsofstock.com, cerebrae.com, conceptcompany.com,
tcrest.com). O texto está em `statements[1]`, então o arquivo não deve mudar (o md5 é a prova). Basta não repetir o
erro em outro doc. Nenhum deles repete.

## ✅ Destaques Positivos

- **A regra está num lugar só e é pura.** `ob_email_endereco_limites()` e `ob_email_endereco_decisao` são
  `immutable`, com `search_path=''` e `EXECUTE` só para `service_role`. A rotina e as duas cargas chamam a mesma
  decisão.
- **A releitura resolve o problema difícil, o cursor que já passou, sem gravar endereço novo.** É a mesma escolha da
  A1. O desvio 1 deixa por escrito a dependência da retenção do `email_events`.
- **A suíte prende as bordas que importam:** inclusiva e exclusiva (a4/a5), envio repetido (a6), dois na mesma rodada
  (a7), 1º numa rodada e 2º na seguinte (a8), outra categoria (a10), outro endereço do domínio (a3b), normalização
  (a2) e as outras exceções no 1º (gmail/sosa). Todos os mutantes de comportamento caem em asserções de
  comportamento, além da P01.
- **A 09b é exemplar:**
  - guarda pela regra recalculada, com os arrays de ids exatos;
  - md5 do conteúdo antes;
  - cópia inteira antes do `DELETE`;
  - contagem nos dois passos e md5 da cópia depois.
- **O rollback foi provado duas vezes na mesma transação**, com `to_jsonb` igual linha a linha e a rotina antiga em
  ensaio. A troca dos nomes contorna a recusa de `DROP` sem deixar nome de produção ocupado.
- **Os efeitos em produção foram levantados antes, e nenhum foi decidido sozinho.** São a matrícula viva, as 5
  `completed`, o fato de a carga não ler `ob_suppression` e flushingbank.com.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões do repo (âncora-aborta com prova reversa, espelho = `statements[1]`, só leitura em produção, pt-BR) | ✅ |
| Postgres (`search_path` fixo, grants mínimos, volatilidade, RLS na tabela nova, sem `DROP`) | ✅ |
| Regra de negócio (K4: 2 envios distintos, 30 dias, só `entrega_recente`, só o endereço) | ✅ |
| Reversibilidade (rollback) | ⚠️ ME1 |
| Observabilidade (dá para ver quem aguarda?) | ⚠️ ME2 |
| LGPD (sem endereço no retorno, no log e no detalhe; tabela de lote) | ✅ no código; ⚠️ ME3 no procedimento |
| Testes | ✅ 23/23 antes e depois de publicar (21:04:58, do arquivo), mutantes certos; ⚠️ MI1, MI5; a 04 editada, do arquivo, pendente |
| Docs e skill | ✅ md5 e números batem; ⚠️ ME2, MI4 |

## Decisões da Karime (separadas do que o executor corrige sozinho)

- **K9.1 — A matrícula viva `6b328383…` (mt.gov, campanha `bf7ff8f9`), que manda o 3º e-mail em 10/11 a partir das
  12:00 UTC.** Recomendo **deixar sair**. É exatamente a aposta da K4:
  - no pior caso, sai um e-mail que volta como `Transient` cerca de 14 h depois, e a rodada seguinte suprime o
    endereço, porque é o 2º envio dele em 30 dias;
  - em mt.gov, 1 endereço recebeu depois do próprio bounce;
  - ressalva: este endereço é o mais fraco dos 10, com a última entrega em **29/09**. Se ela não quiser esse risco,
    pausa só essa matrícula antes das 12:00.
- **K9.2 — As 5 matrículas `completed` que tiveram o último e-mail pulado.** Recomendo **não rematricular**. A cadência
  acabou, e mandar de novo só o último toque, fora de contexto, vale pouco. Esses leads voltam a receber se entrarem
  numa campanha nova.
- **K9.3 — flushingbank.com** (2 bounces, em 20/10 e 22/10, e entrega em 23/10). É o único caso desse tipo em 107. As
  opções:
  - (a) manter, como a regra decidiu;
  - (b) a variante "entrega ao próprio endereço depois do último bounce zera a contagem";
  - (c) tirar só essa linha à mão, num lote próprio.

  Recomendo **(a)**: não há matrícula viva, e a variante adiciona uma leitura de entregas por endereço para soltar um
  caso. Contexto para a decisão: dos 110 endereços que receberam novo envio depois do 1º bounce `invalido_dominio`,
  107 voltaram a dar bounce. A K4 custa cerca de um bounce a mais por endereço morto e recupera cerca de 3%.
- **K9.4 — tcrest.com** (5 bounces `bloqueio` e nenhuma matrícula viva). Recomendo **nada agora**. Se ele for
  carregado de novo, uma supressão manual (`reason='manual'`) evita mais recusas de conteúdo.
- **K9.5 — Prazo do lote `k4_2026-11-09`** (ME3): apagar ao fim da observação, se a K4 ficar?

## O que o executor corrige sozinho

- ME1: o passo 4 do rollback (voltar o cursor) ou a frase no cabeçalho e no runbook, mais o caso no teste do
  rollback.
- ME2: a consulta de "quem aguarda" na `9_task.md` e no runbook, corrigindo a frase da linha ~504.
- ME3: o canal e a ordem do apagar LGPD no runbook.
- MI1: a C01 exata e a L01 com `v_c2`. O resumo da carga sem os já suprimidos fica para a próxima mudança de corpo.
- MI3, MI4, MI5: uma linha cada nos docs.

## Recomendações

1. **Antes de 10/11 12:00 UTC:** levar a K9.1 à Karime.
2. **Antes de a observação contar:** a consulta do ME2 no runbook. Sem ela, os números da observação dizem só o que
   aconteceu na última rodada.
3. ME1 e ME3 no rollback e no runbook. O rollback é o caminho de saída da observação, e precisa sair inteiro.
4. Registrar na `9_task.md` o 23/23 da 09 do arquivo (21:04:58) e rodar a 04 do arquivo.
5. Os baixos: MI1, MI3, MI4, MI5.

## Veredito

**APROVADO COM RESSALVAS.** A regra está no ar, certa nas bordas e na contagem, e encontra o 1º bounce que o cursor
já passou. A ordem de chegada do alimentador não muda a decisão. O custo cabe no cron. Saíram exatamente as 10
supressões certas, com cópia, md5 e um rollback provado duas vezes. Não precisa sair do ar.

Correções exigidas:

- **ME2** antes de a observação usar as consultas;
- **ME1** e **ME3** antes de alguém precisar rodar o rollback ou atender a um pedido de exclusão.

As K9.1–K9.5 são da Karime, e a K9.1 tem hora: 10/11 12:00 UTC.

**Não verifiquei:**

- a suíte 04 editada rodada do arquivo (está com o orquestrador; a 09 do arquivo deu 23/23 às 21:04:58, li no
  `query_logs`). Não rodei nenhuma suíte que estaciona o cursor;
- os mutantes da 04 contra as asserções novas;
- o efeito real da regra num bounce de produção, porque ainda não houve nenhum `invalido_dominio` desde 20:20.

## Correções aplicadas (09/11, ~21:25–22:25 UTC)

Só arquivos do repo e testes em transação desfeita (blocos que terminam em `raise exception`); **nenhuma migração nova**,
nenhuma função, tabela, cron, campanha, matrícula, remetente ou supressão mexida em produção. As duas migrações
publicadas (`13f3e947…`, `d453af88…`) não mudaram. Placares lidos no `query_logs` (`%ARQUIVO 9.0%`, `%ROLLBACK 9.0%`,
`%PLACAR%`, `%MUTANTES alertas_09%`).

| Achado | Correção | Prova |
|---|---|---|
| ME1 (rollback não refaz o que aguardou) | `alertas_09_rollback.sql`, passo 4: depois de devolver os corpos, o cursor da higiene (`principal`) volta para **09/11 20:19:00 UTC, id zero**, só se estiver adiante (par `created_at, id`). **Desvio do ponto sugerido (20:20:36):** a última rodada com o corpo antigo (cron 127 de 20:20:00.16) leu até `v_ate` = 20:19:00; a 1ª rodada nova (20:30) leu dali, então o que foi gravado entre 20:19:00 e 20:20:36 também foi julgado pela 9.0 (hoje 0 eventos ali). Cabeçalho (o passo, o porquê do ponto, a ordem LGPD) e runbook (*O rollback relê desde a publicação*). `alertas_09_rollback.teste.sql` refeito: fixture de 1º bounce `entrega_recente` + rodada **real** da 9.0 (aguarda), rollback 2×, rodada real seguinte com o corpo antigo, e uma 3ª execução com o cursor antes do ponto | **21:34:57–21:35:01** (`[ARQUIVO 9.0 rollback-teste … teste md5=f95fe28a… · rollback md5=d84d4a39…] ROLLBACK 9.0 md5=d84d4a39…`): 9.0 no ar → `aguardar_2o_bounce:entrega_recente:1`, não suprimida, cursor depois dela; rodadas 1 e 2 → corpos `b556affc`/`a8bffb70`/`e0106b0a`, 0 novas no nome, 2 `_rb09_` fechadas, lote 10/10, 12 `entrega_recente`, **cursor no ponto**, rodada real com o corpo antigo `de=2026-11-09T20:19:00`, fixture **`suprimir_endereco`** (1ª) e **`endereco_ja_suprimido`** (2ª), ensaio `ok` sem a chave nova; 3ª: cursor de 20:10 **intacto**. A 1ª tentativa (21:32:41) caiu fora de asserção (`42601`): o cabeçalho do teste citava o marcador do envelope e o `replace` o trocou no comentário — corrigido |
| ME2 (estado "aguardando" sem rastro) | runbook (higiene): a frase da linha ~504 virou o aviso de que a `lista` não fica (pg_cron = `"1 row"`, `ultimo_resultado` = contador da última rodada) e de que nenhuma consulta antiga mede isso; consulta nova *quem aguarda o 2º bounce* em **Consultar** (por domínio, sem endereço: aguardando, aguardando que receberam depois, viraram 2º bounce desde a 9.0, viraram e estão suprimidos, último bounce). A mesma consulta na `9_task.md` (*Observação*), com a ressalva sobre as duas antigas; a frase "O 1º bounce fica registrado…" corrigida. Contrato item 13: uma frase apontando para a consulta | rodada só leitura às **21:32 UTC**: mt.gov **6** aguardando (**1** recebeu depois), bitsofstock.com **1**, conceptcompany.com **1**; **0** viraram 2º bounce — igual ao review |
| ME3 (LGPD da tabela de lote) | runbook (*Tirados em lote*): canal = **SQL Editor** como `postgres` (o `service_role` só tem `select, insert`; o MCP recusa `DELETE`); o `delete … where lote = 'k4_2026-11-09' and lower(linha ->> 'value') = lower('<e-mail>')` com a conferência (10 → 9) e o efeito no teste do rollback (`9/10`); ordem = **antes de qualquer rollback** (e antes de apagar o lead); prazo = **pendente da Karime (K9.5)**, proposta 20/11. A mesma ordem no cabeçalho do rollback; K9.5 nas *Pendências* da `9_task.md`; INDEX | — (docs) |
| MI1 (C01 com `>=`, L01 sem a carga real) | suíte 09: C01 agora exata — e **o review errou o valor**: com `= 7` a C01 caiu (21:41, `15`), porque o resumo da carga é **global** (conta os endereços reais da janela: 8 hoje, mt.gov 6 + bitsofstock.com + conceptcompany.com). A C01 mede a **diferença** para uma base tirada antes das fixtures: `= 7` (a1, a3, a3b, a5, a6, a10 e a15, o manual já suprimido — comentário explica que a carga conta quem já está suprimido e a rotina não; a função publicada não mudou). L01 confere também `@` no retorno das **duas** cargas reais (`v_cr`). 23 asserções, `c_esperadas` igual | 1ª tentativa **21:41** (`22a8ffcb…`): 22/23, só C01 (`15`). Do arquivo, `3da2088d92f6c1e8723d4d7c83e5c5b5` (30.504 B): **23/23** às **21:52:30** |
| MI3 (runner só contra o estado de antes) | `alertas_09_endereco_2o_bounce.mutantes.py`: embute `alertas_09_rollback.sql` e o executa na mesma subtransação antes de cada migração mutante (o raise desfaz os dois); `--sem-rollback` para o modo antigo; docstring. `9_task.md`: errata — a 1ª rodada **não parou no M12**, terminou no servidor às **20:15:23** com M0–G3 (conferido no `query_logs`; a 2ª, às 20:18:51) | rodada **contra o publicado** às **22:22:36–22:22:44** (`MUTANTES alertas_09 · mig md5=13f3e947… · suite md5=3da2088d… · rollback md5=d84d4a39…`), parcial: **M0** nenhuma; **M2** C01, C03, C04, D01, D02, I01, P01, T02–T06, U01, U02 (a C01 agora pega o M2, efeito do MI1); **G1** aborta na guarda. Os outros 17 não rodaram de novo (mesmas trocas, mesma migração) |
| MI4 (limites não escritos) | runbook (higiene) e `9_task.md`: bounces isolados a mais de 30 dias nunca suprimem (cerebrae.com 03/09, tcrest.com 28/08; 1 dos 107 pares > 30 d); a janela mede `created_at` de gravação (backfill só adianta, nunca atrasa) | — |
| MI5 (04 sem o caso positivo) | cabeçalho da suíte 04: o caminho "entrega_recente → suprime no 2º" vive na 09; toda mudança na higiene roda as duas, do arquivo | 04 do arquivo antes (`a1375645…`): 59/59 às 21:25:26. Com o cabeçalho, `f420ad6535dfa248027f663c592be079` (62.260 B): **59/59** às **22:05:55** |
| MI6 (tcrest.com, `bloqueio`) | runbook e `9_task.md`: os 5 bounces `ContentRejected` que a higiene não lê, com a K9.4 | — |
| MI7 ("4 domínios" na 09b) | errata na `9_task.md` (são 5); o arquivo da 09b **não** mudou (tem de seguir = `statements[1]`) | `alertas_09b_tirar_supressao_1_bounce.sql` segue `d453af88a0ecd9141e754afa4f6a7bb9` |
| MI2 (ramo novo não rodou em produção; releitura repetida) | **não aplicado** — otimização de corpo, fica para a próxima mudança; na observação, conferir a 1ª rodada com `enderecos_aguardando_2o_bounce > 0` | — |
| K9.1–K9.5 | **não decididas aqui** — são da Karime. **K9.1 decidida em 10/11: "Pode sair"** (nada mudado no banco; o e-mail entrou na fila às 12:02 UTC). **Em 11/11, K9.2–K9.5 como recomendado:** não rematricular; flushingbank.com segue suprimido; tcrest.com nada agora; o lote sai em 20/11 se a K4 ficar | conferido às 12:47 UTC: `email_outbox` do passo 4 `queued`, como outros 24 do mesmo tick |

md5 (LF) dos arquivos alterados nesta rodada: `alertas_09_rollback.sql` `d84d4a399d68eeabb33ad8214d1d5b9f` (16.320 B) · `alertas_09_rollback.teste.sql` `f95fe28a86ac27941575bbf1bd829fd6` · `alertas_09_endereco_2o_bounce.test.sql` `3da2088d92f6c1e8723d4d7c83e5c5b5` (30.504 B) · `alertas_09_endereco_2o_bounce.mutantes.py` `03a69eae8753e701a9a32fc1b311613a` · `alertas_04_higiene_email.test.sql` `f420ad6535dfa248027f663c592be079` (62.260 B) · `9_task.md` `d248d4b842abd7fdba64a84d66eea985` · `tasks.md` `b9d277edd2fb7dbc7e766edf7afe04ba` · `fase2/ALERTAS-MOTOR-RUNBOOK.md` `e73636225d74dbb69bc73feb97d50a49` · `INDEX.md` `45070e0a42263b7c99c31441404772dc` · `contrato-motor.md` `4b100f778f9a917e07a8500a6c5909a7`. Sem mudança: `alertas_09_endereco_2o_bounce.sql` `13f3e947…`, `alertas_09b_tirar_supressao_1_bounce.sql` `d453af88…`, `.reproducao.sql` `804e601f…`.
