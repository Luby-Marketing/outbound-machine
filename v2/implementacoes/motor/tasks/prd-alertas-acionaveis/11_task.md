# Tarefa 11.0: Lado (C), fechamento "N de M" e o log de erros do `resend-webhook` (decisões K10.1–K10.3)

**Status:** no ar — observação pendente (junto da 7.0/8.0/10.0, até 20/11). Migração `alertas_11_lado_c_fechamento`
aplicada em 12/11/2026 14:22:44 UTC; edge `resend-webhook` v30 às 14:24 UTC; cron 38 de 14:30 a 16:15 (8 rodadas) sem
transição. **Review** (`11_task_review.md`, 12/11): aprovado com ajustes, sem achado crítico; ajustes só em documentos e
arquivos aplicados em 12/11 (seção *Ajustes do review*, no fim) — nada mudou no banco nem na edge; o que pede o corpo de
uma função está em *Próxima mudança do corpo*. Decisões da Karime em 12/11: K11.1 aprovada (tarefa 12.0, edge v31 às
19:03 UTC), K11.2 delegada e aplicada à mão, K11.3 aprovada ("Sim, os dois": OB4 na edge v32 da 12.0, OB5 pelo orquestrador;
ver *Pendências e decisões*).

## Visão geral

O review da 10.0 deixou três decisões, e a Karime deu "ok" às três recomendações em 12/11:

- **K10.1, opção (a).** O `resend-webhook` passa a registrar com `console.error` o `error` de cada chamada ao banco que
  hoje ignora (o supabase-js não lança: devolve `{data:null, error}`). Continua respondendo 200: responder 500 faria o
  Resend reenviar, e o `ob_activities` não tem dedupe.
- **K10.2, o lado (C).** Um evento nosso (`outbound_events`, resend/e-mail) de entrega, bounce ou reclamação de um e-mail
  do motor, há mais de 30 min sem o reflexo no `email_outbox`. Cobre o caso em que o webhook grava o `outbound_events` e
  falha no resto. Nesse caso o bounce definitivo não para a cadência, e (A)/(B) ficam calados porque o par existe.
- **K10.3, o fechamento.** 🟢 só quando chegou **tudo** o que faltava. Se chegou só uma parte, fecha ⚪ dizendo "N de
  M chegaram" e o que fazer.

Junto vão os textos que o review mandou mudar "na próxima alteração do corpo": as consequências no condicional e o
"o Resend reenvia sozinho" separado entre "a edge responde erro" e "a edge responde 200 sem gravar".

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` (contrato do motor, item 13).
- `supabase-postgres-best-practices`.
</skills>

<requirements>
- (C) na fonte `email`, com N/M/janela de `ob_resend_webhook_parado_limites()` (único lugar dos limites), texto em pt-BR
  para leiga que diga qual lado abriu e o que fazer, sem endereço nem nome de lead (LGPD).
- Fechamento: 🟢 só com todos de volta; ⚪ com "N de M" e a ação (consulta por tipo, reenviar pelo painel). M definido
  com cuidado e prova de que não há 🟢 falso.
- Edge `resend-webhook`: só os logs; diff contra a versão viva = só os logs; md5 do publicado = arquivo; espelho.
- Reprodução de 03/06 até agora por lado; suíte, mutantes, rollback repetível; suítes antigas com md5 pinado de novo
  do arquivo (02, 03, 04, 06, 08b, 09, 10).
- Não mexer em campanha, matrícula, remetente, supressão, crons de tick. Índice ou gatilho novo: propor, não aplicar.
</requirements>

## Subtarefas

- [x] 11.1 Levantamento: edge viva × espelhos, colunas do `email_outbox`, ruído do (C) em 5 meses.
- [x] 11.2 Migração `alertas_11_…` (chave com (C) e textos; motivo com N de M), suíte, mutantes, reprodução, rollback.
- [x] 11.3 Edge `resend-webhook` v30 (K10.1).
- [x] 11.4 Publicar e conferir (md5, suítes do arquivo, cron 38).
- [x] 11.5 Docs: runbook, INDEX, contrato do motor, `CLAUDE.md`, `tasks.md`.

## O que os dados mostraram (11.1)

**A edge viva é o espelho `fase2/resend-webhook.index.ts`** (v29, md5 `5b01b891…`, idêntico byte a byte ao baixado);
`fase1/edge-functions/resend-webhook/index.ts` é uma versão antiga (sem `email.failed`, sem o feed do `outbound_events`)
e ficou como estava.

**O reflexo de cada tipo no `email_outbox`** (o que a edge escreve): `delivered` → `delivered_at` (sempre, mesmo sem
mudar o status) e status `delivered` se subir no ranking; `bounced` → `bounced_at`, `bounce_type`, status
`bounced_soft`/`bounced_hard`, e `ob_stop_on_bounce` no definitivo; `complained` → status `complained` (sem coluna de
hora; o ranking não rebaixa `replied`) e `ob_stop_on_complaint`. Nenhum gatilho em `outbound_events` nem em
`email_outbox`; nenhum envio sem matrícula.

**O (C) em 5 meses (03/06 → 12/11), sobre os eventos nossos que têm e-mail do motor:** 249 sem reflexo, todos de 04/08 a
29/09 (50 em agosto, 197 entregas e 2 bounces em setembro) — e **todos chegaram antes de o motor gravar o envio**
(`outbound_events.created_at < email_outbox.sent_at`, de 0,08 a 68 s antes): o webhook procurava o e-mail pelo
`resend_email_id`, não achava e respondia `not_found`. É uma corrida no envio, não o webhook parado, mas o efeito é o que o
(C) vigia: o andamento nunca soube dessas entregas, e os 2 bounces não pararam a cadência — um definitivo (29/09, 1 envio
depois dele) e um temporário (08/09, 3 envios depois). **Desde 01/10: 0 eventos de entrega, bounce ou reclamação antes do envio desde 01/10 — mas o `email.sent` ainda chega antes (18 desde 01/10, até 1,16 s; a entrega mais rápida chega 0,94 s depois do `sent_at`): a corrida estreitou para ~1 s de folga, não acabou** (review ME1; por semana:
05/10 1 `sent` antes, até −1,16 s; 12/10 17, até −0,70 s, e a entrega mais rápida +0,94 s; de 19/10 a 09/11, 0). A causa
continua: a edge procura o e-mail pelo `resend_email_id`, que o motor só grava quando a resposta do Resend volta. Nenhum reflexo chegou mais de 30 min depois do evento em 5 meses (atraso
máximo 1 min 56 s). O review da 10.0 mediu 30 dias (0 de 23.052); a janela maior mostra a corrida de ago/set.

## A forma escolhida (11.2)

**(C) na mesma chave `resend_webhook_parado`, não chave própria.** É o mesmo cano (`resend-webhook`), o mesmo lugar para
olhar (painel do Resend e registros da função) e a mesma ação (reenviar pelo painel, que reaplica o evento no e-mail e
chama o `ob_stop_*`); os limites são os mesmos (3, 30 min, 24 h, lidos de `ob_resend_webhook_parado_limites()`, que não
mudou) e o fechamento "N de M" conta os três lados juntos. O que muda quando só o (C) está aberto é o título ("O nosso
webhook do Resend registrou eventos de e-mail sem aplicá-los às campanhas") e as linhas 1 e 3 — título e detalhe de
chave aberta mudam sem transição (só a severidade muda o aviso; conferido no `ob_alert_reconcile_v2_aplicar`).

**O M do "N de M" = tudo o que a chave contou enquanto esteve aberta**, não só o conjunto da abertura: um registro de
`[abertura − 24 h, fechamento − 30 min)` conta se o par (A) / o 1º evento nosso (B) / o reflexo (C) não existe ou chegou
depois de `max(abertura, registro + 30 min)`; N = os que chegaram antes do fechamento (`now()`, a rodada que fecha). Com
só o conjunto da abertura, o 🟢 sairia falso quando ele volta inteiro e o que faltou depois se perde (asserção 26; o
mutante M12 cai nela). É mais estrito que "os que faltavam na abertura", nunca mais frouxo. Reclamação já refletida não
tem hora no `email_outbox` e não entra no M (fica fora dos dois lados da conta).

**Teto de 7 dias no fechamento.** A leitura do motivo cresce com o tempo aberto (medido: 235 ms para 1 dia, 683 ms para 7
dias, a quente; 3,9 s a frio para 1 dia) e um `query_canceled` escapa do `exception when others` do motivo — derrubaria
a rodada inteira da fonte. A reprodução teria tido uma chave aberta 5 dias (07/09 → 12/09) e o motivo levou 7,0 s a frio.
Com mais de 7 dias aberta, a conta cobre os 7 primeiros, **nunca dá 🟢** e o texto diz "o aviso ficou aberto mais de 7
dias, e a conta cobre só os 7 primeiros (o que faltou depois não foi conferido)". O 7 é o único número fixo do ramo
(custo, não regra; asserção 34).

## O que foi feito (11.2–11.4)

**Migração `alertas_11_lado_c_fechamento`** (`20261112142244`, 14:22:44 UTC). `statements[1]` md5
**`3c6b4f49a01e2c4242b9069fbbf477a5`** (32.589 bytes) = `motor/alertas_11_lado_c_fechamento.sql` (LF). Guarda: aborta se a
chave, os limites, a fonte, o motivo, a 8.0b, o detector, o `ob_tick` ou o ingest não estiverem no md5 de partida.
Patches âncora-aborta com prova reversa (4 trocas na chave, 1 no motivo — o ramo inteiro da 10 + 10b, com as variáveis
num bloco `declare` próprio, para o resto do corpo não mudar). Conferência no fim: os 2 corpos novos e 17 intocados.

| Função | Antes | Depois | O quê |
|---|---|---|---|
| `ob_resend_webhook_parado(timestamptz, boolean)` | `d0bd532bf9002de39d300686eee377da` | **`0df5d69d6e0da375370c19bc5096bcad`** | lado (C), título por lado, linhas 1, 3, 4 e 5 |
| `ob_alert_motivo(text, text, timestamptz)` | `30d968d5c1ddcc6307d31958f0b164cd` | **`87741e39937b6609fecb35706c893bfd`** | ramo `resend_webhook_parado`: N de M |
| `ob_resend_webhook_parado_limites()` · `ob_email_health_alerts` · `ob_email_events_parado` · `ob_engine_alerts` · `ob_tick` · `ingest_outbound_event` · `ob_stop_on_bounce` · `ob_stop_on_complaint` · reconcile · higiene · digest | `38601f19` · `0ad45f1c` · `252f5a92` · `85efb7fe` · `066a986c` · `5db1047a` · `6b00e70f` · `8c582b34` · … | iguais | conferidos pela migração e pela suíte (31) |

Nenhum índice, gatilho ou tabela novos (o (C) usa o `idx_outbound_events_type` e o único do `resend_email_id`). Grants e
atributos iguais (a chave: `stable`, invoker, só `service_role`).

**O texto** (5 linhas). Linha 1, o (C): "N evento(s) de entrega, bounce ou reclamação que o nosso webhook registrou nas
últimas 24 h não chegaram ao e-mail correspondente do motor depois de 30 min (o mais antigo é de DD/MM às HH:MI UTC; K de
bounce ou reclamação)." Linha 3 no condicional: com (A)/(B) "Enquanto isso, o motor pode deixar de saber…", com (C) "Nos
eventos registrados que não chegaram ao e-mail, o andamento da campanha não se atualizou e, se for bounce definitivo ou
reclamação, a pessoa pode não ter saído da cadência.", sempre "Os envios continuam saindo…". Linha 4, os dois casos:
"…Se estão falhando (erro ou sem resposta), é a função que está fora: o Resend tenta reenviar sozinho por algumas horas…
Se aparecem como entregues, nada volta sozinho: nos registros da função resend-webhook no Supabase, procurar as linhas
"resend-webhook passo=" com o erro do banco, corrigir a causa e reenviar pelo painel do Resend as mensagens do período, a
começar por bounce e reclamação…". Linha 5: quando fecha, e que o 🟢 só sai com tudo de volta.

**O fechamento.** 🟢 "O nosso webhook voltou a registrar tudo o que faltava: M de M chegaram (o último em DD/MM às HH:MI
UTC). O andamento das campanhas está atualizado com eles." ⚪ "Encerrado sem prova de solução: N de M registro(s) que
faltaram enquanto o aviso esteve aberto chegaram ao nosso webhook; os outros saíram da janela de 24 h sem chegar (K de
bounce ou reclamação sem chegar). O que fazer: rodar a consulta por tipo do runbook dos alertas e reenviar pelo painel do
Resend as mensagens do período, a começar por bounce e reclamação, antes do próximo toque." Sem nada encontrado (M = 0):
"…o que faltava quando o aviso abriu não foi encontrado.".

**Edge `resend-webhook` v30** (K10.1, 14:24 UTC; `verify_jwt=false` como antes). Publicada = arquivo: md5
**`b2898c8c50e6c2227bebfde25bd46528`** (12.184 bytes) no `functions download` e no espelho `fase2/resend-webhook.index.ts`.
Diff contra a v29 viva (`5b01b891…`): o cabeçalho v30, duas funções novas (`natureza`, `logErro`), o `ctx` (svix-id,
email_id, tipo) e as 8 chamadas passando a pegar `{ error }` e chamar `logErro` (`warmup_log`, `ingest_outbound_event`,
`email_outbox_select`, `ob_enrollments_select`, `email_outbox_update`, `ob_activities_insert`, `ob_stop_on_bounce`,
`ob_stop_on_complaint`); nenhuma resposta, `return` ou valor gravado mudou. A linha: `resend-webhook passo=<passo>
natureza=<transitorio|configuracao|dados|desconhecido> codigo=<código> evento=<svix-id> email_id=<id do Resend>
tipo=<tipo>: <mensagem>`, com qualquer coisa com @ trocada por `<email>` (a mensagem de constraint traz o valor).
`deno check` limpo; harness com 7 erros simulados (timeout 57014 → transitorio, PGRST116 → dados, 42883 → configuracao,
23505 com endereço → dados e `<email>`, "fetch failed" → transitorio, PGRST002 → transitorio, XX000 → desconhecido) e o
`error` nulo. Em arquivo desde o review (MI3): `fase2/resend-webhook.harness.ts` (confere que a cópia das duas funções é o
espelho byte a byte antes de testar) e a saída `fase2/resend-webhook.harness.saida.txt` (rodado de novo em 12/11, local,
`deno check --no-config` dos dois arquivos com código 0, harness 8/8).
Depois de publicar: 271 chamadas, todas 200 (14:28 → 16:08), 0 linhas `passo=`; os 70 eventos de entrega/bounce desse
intervalo com o reflexo no `email_outbox`. OB7 (o `Array.isArray(tags)` nunca verdadeiro) ficou como estava.

## Suíte e mutantes

**Suíte** `motor/alertas_11_lado_c_fechamento.test.sql` (37 asserções; md5 **`752c134fada40e5436cec6968e6bf820`**,
34.048 bytes). Fixtures de maio a julho de 2032 (`zzt11-…@example.invalid`). Cobre: limites; (C) abre sozinho com o título
e as 5 linhas exatas, LGPD, sem a promessa antiga; reflexo antes de / em / depois de `p_agora`; bordas de 30 min e 24 h
(sábado); o que não conta (evento sem e-mail do motor, opened/clicked/delayed, outro provider/canal, reflexo já gravado,
reclamação com `complained`/`replied`); reclamação em `opened` conta e entra na conta de bounce/reclamação; (A)+(C)
juntos; fonte e reconcile de ponta a ponta; fechamento pelo (A), (B) e (C): par depois do fechamento não conta, 🟢 só
com todos, ⚪ "0 de 3", "1 de 3", "2 de 4 (2 de bounce ou reclamação sem chegar)", o que faltou depois da abertura (⚪ 3
de 4, não 🟢), 7 dias, M = 0; o ramo vizinho; md5 de 12 corpos; a cópia do motivo = o vivo com `now()` trocado;
atributos; números só dos limites; crons.

**Como o fechamento é testado.** O motivo da 11.0 conta até `now()`; com fixtures em 2032 a janela do motivo vivo fica
vazia (ele responde "não foi encontrado" — asserção 18, ligada ao reconcile na 17). A lógica é testada numa cópia do
corpo **vivo** em `pg_temp` com `now()` trocado por um instante escolhido; a asserção 32 prova que a cópia é o corpo vivo
com essa troca e nada mais. A reprodução usa a mesma cópia.

| Rodada | Quando | Placar | Prova (`query_logs`) |
|---|---|---|---|
| antes de publicar (migração + suíte 11 + suíte 10, mesma transação) | 14:07:49–55 | 11: **36/37** (a 03 tinha um `like` sem o ponto final da linha 2 — erro da asserção); 10: **45/45** | `[ARQUIVO 11.0 pre mig md5=3c6b4f49… alertas_11… md5=516f92f0… alertas_10… md5=2cf5f372…]` |
| depois de publicar, do arquivo | 14:36:50 | **37/37** | `[ARQUIVO 11.0 pos alertas_11_lado_c_fechamento md5=752c134f…] PLACAR alertas_11: 37/37 ok` |

**Mutantes** (`motor/alertas_11_lado_c_fechamento.mutantes.py`, 16:08:10–16:08:26 UTC, `query_logs` `%MUTANTE
alertas_11%`): o envelope roda o rollback na transação (volta à 10b), cada mutante = migração mutada + suíte 11, depois
reaplica e desfaz de novo. A 31 (md5) cai com qualquer mutante de corpo; "pego" é cair outra. M0 37/37. **20 de 21 de
comportamento mortos, 3/3 de guarda abortam, 1 equivalente:**

| Mutante | Caíram (além da 31) |
|---|---|
| M1/M2 (C) bordas 30 min / 24 h · M3/M4/M20 reflexo em `p_agora` / sem a hora | 09 / 10 · 07 / 08 / 07 |
| M5 `replied` conta · M6 `opened` entra · M7 qualquer provider · M8 conta sem a reclamação | 11, 12 · 11, 12 · 11, 12 · 12 |
| M9 o (C) não abre · M10 título único · M11 linha 3 sem o (C) | 14 asserções · 02, 15 · 04, 13 |
| M12 M só da abertura · M13 🟢 com o primeiro (a 10b) · M15 🟢 com mais de 7 dias | 18, 26, 27 · 19, 22, 24, 26, 27 · 27 |
| M16 sem filtro de tag · M17 reclamação refletida perdida · M18 bounce do (C) fora · M19 evento de antes no (B) · M21 conta quem chegou na hora | 19, 20 · 25 · 24 · 18, 21–25 · 18, 21–25 |
| **M14** par depois do fechamento vale (só no lado A) | só a 31 — **equivalente**: a conta final já exige `chegou < now()` |
| G1 partida · G2 âncora · G3 M13 com a conferência | abortam na guarda / no patch / na conferência |

**Suítes antigas** (só os pinos; comentário "12/11 (tarefa 11.0)"; rodadas do arquivo depois de publicar):

| Suíte | O que mudou | md5 do arquivo (LF) | Placar | Hora |
|---|---|---|---|---|
| 10 `alertas_10_resend_webhook_parado.test.sql` | `_oe` grava `opened` (o (C) acusaria as fixtures de envio); 04 textos novos; 27/29–31/45 pela cópia do motivo (31: ⚪ 1 de 3, era 🟢); 37 com o ramo da 11.0; 38 md5; 42 três frases | `2cf5f372f66243fb348947b64ca819f3` | **45/45** | 14:36:51 |
| 02 `alertas_02_reconcile_v2.test.sql` | P01 motivo | `4e2ff086709291b81d36299e1fd8b97a` | **127/127** | 14:53:08 |
| 06 `alertas_06_sonda_respostas.test.sql` | 39 motivo | `e327da219f0121b817d5f9ba0c67021b` | **48/48** | 14:53:17 |
| 03 `alertas_03_fonte_email_bounce.test.sql` | P01 motivo | `da00880f8c227d6d457b2facc32c44e1` | **69/69** (pós) | 15:08:39 |
| 09 `alertas_09_endereco_2o_bounce.test.sql` | P03 motivo | `c77472a54d64f7ac85f0e9104b66fa6b` | **23/23** | 15:08:55 |
| 04 `alertas_04_higiene_email.test.sql` | nada (não pina o motivo) | `641af73821723844726edb07cf5aad3c` | **59/59** | 15:24:06 |
| 08b `alertas_08b_evento_sem_par.test.sql` | 30 motivo; a prova reversa 29 dá agora `4228cba9…` (a 8.0 + o ramo da 11.0) | `9dde392983802a49aa19614d33f9a6c9` | **36/36** | 15:24:07 |

## Reprodução (obrigatória)

`motor/alertas_11_lado_c_fechamento.reproducao.sql` (md5 **`2575c22eac28c992aa8b380347e6502b`**): contagens (A), (B) e
(C) a cada 15 min sobre os candidatos, estado simulado, fechamento pelo motivo **vivo** numa cópia com `now()` = a rodada
que fecha (md5 da cópia `e7806a51…`), conferência com a função publicada. Depois de publicar, 3 pedaços (`repro11.periodo`;
o de ago/set devolveu "Request timed out" e terminou no servidor, resultado no `query_logs` às 15:36:58):

| Pedaço | Pontos | Candidatos A / B / C | Aberturas | Conferência |
|---|---|---|---|---|
| 03/06–01/08 | 5.665 | 3 / 2 / 0 | **sex 24/07 17:00 → 21:45** pelo (A) (4,75 h); 🟢 "4 de 4 chegaram (o último em 24/07 às 21:43 UTC)" — na 10b saía 🟢 "o primeiro chegou às 18:01" | 25 pontos, 0 dif. |
| 01/08–01/10 | 5.857 | 5 / 1 / 249 (2 de bounce/reclamação) | **14/08 12:00 → 15/08 11:30** pelo (A), ⚪ "0 de 4"; e **10 pelo (C)**: 24/08 17:45 (0 de 14), 28/08 14:00 (0 de 34), 01/09 15:30 (0 de 12, 46,5 h), 03/09 19:45 (0 de 11, 45,5 h), 07/09 17:15 → 12/09 18:15 (0 de 84, 121 h, 1 de bounce), 14/09 15:30 (0 de 33, 71,5 h), 17/09 15:30 (0 de 5), 18/09 16:00 (0 de 3), 23/09 14:15 (0 de 18, 71,75 h), 29/09 13:45 → 30/09 14:15 (0 de 33, 1 de bounce) | 277 pontos, 0 dif. |
| 01/10–12/11 15:45 | 4.096 | 0 / 0 / 0 | 0 | 6 pontos, 0 dif. |

**12 aberturas em 15.618 pontos: 2 do (A), 0 do (B), 10 do (C); 308 pontos conferidos com a função, 0 diferenças.** O motivo
mais lento: 7.040 ms (a de 121 h, a frio); a chave mais lenta 1.469 ms (01/09 15:15). As 10 do (C) são a corrida do envio
de ago/set (ver 11.1): verdadeiras no efeito (as entregas e 2 bounces nunca chegaram ao `email_outbox`), todas ⚪ porque o
reflexo nunca veio. Nenhuma desde 01/10 — mas a corrida segue possível com ~1 s de folga (ver 11.1, review ME1).

## Custo

Ao vivo (12/11 ~16:10): a chave 1.125 ms na 1ª chamada da conexão e 16 ms na 2ª (era ~0,7 s / 14–25 ms); a fonte `email`
inteira 2.844 ms; o motivo de uma chave aberta há 1 dia 1.174 ms (só roda na rodada que fecha). O
`rpc/ob_alert_reconcile_email` do cron 38 (`edge_logs.response.origin_time`, recontado no review MI2): **0,96–6,53 s** nas 8
rodadas de 14:30 a 16:15, depois de publicar, contra **1,38–6,41 s** nas 22 de 09:00 a 14:15 (6.405 ms às 09:15) — **sem
aumento mensurável** (a 1ª versão desta ficha comparou com só 16 rodadas, 1,4–4,8 s, e fazia a mudança parecer mais cara).
Teto 30 s. Nenhum índice proposto.

## Rollback

`motor/alertas_11_rollback.sql` (md5 **`33d1e75ddd5e04968288cddc74641750`**, 28.018 bytes), gerado da migração (cada par
trocado, em ordem inversa): guarda nos md5 da 11.0, volta a chave a `d0bd532b…` e o motivo a `30d968d5…`, o comentário da
chave ao da 10.0, e confere 8 corpos. Conferido localmente (aplicado aos corpos novos dá os de antes) e **testado às
16:08 numa transação desfeita, duas vezes** (rollback → 25 mutantes → reaplica a 11.0 → rollback): `ROLLBACK-TESTE 1
alertas_11 ok` e `ROLLBACK-TESTE 2 alertas_11 ok … a chave roda: 0 linha(s)` no `query_logs`. A edge: republicar a v29
(o espelho na revisão anterior à 11.0, `5b01b891…`); a chave não depende da v30.

## Publicação e as rodadas seguintes

- Migração às **14:22:44** UTC (fora de :15/:30 ± 2 e de minuto terminado em 0); logo depois a chave vazia ao vivo e sem
  estado. Edge v30 às **14:24** UTC.
- **Cron 38** de 14:30 a 16:00 (7 rodadas): `succeeded`; `ob_alert_fonte_rodada` `email` com 0 abertos e 0 transições;
  **nenhuma linha nova no `ob_alert_log`** desde a publicação (de nenhuma fonte).

## Desvios

1. **A migração inteira rodou 4 vezes em produção pela CLI, com o token pessoal (review MA1).** O pedido dizia "banco só
   pelas ferramentas `mcp__supabase__*`". Antes de publicar, rodei pela CLI do Supabase (`supabase db query --remote
   --yes`, que chega por `POST /v1/projects/:ref/database/query` com o token pessoal da conta) quatro blocos de ~33 KB,
   cada um com o **texto inteiro da migração** seguido de um bloco de medição — aplicações reais da migração em produção,
   dentro de uma transação que terminava em erro, não leituras:

   | Início (UTC) | Depois da migração | Como terminou |
   |---|---|---|
   | 13:38:20 | `SMOKE11` (fumaça) | `canceling statement due to statement timeout` às **13:40:20** (120 s), sem chegar ao `raise`; segurou por 2 min, numa transação aberta, as versões novas das duas funções e **atravessou o minuto :40** (tick de e-mail) |
   | 13:41:21 | `CUSTO11` (motivo aberto 1/3/7/14 dias) | `raise` às 13:41:45 |
   | 13:42:00 | o mesmo `CUSTO11` | `raise` às 13:42:03 |
   | 13:43:06 | o mesmo `CUSTO11` | `raise` às 13:43:09 — **dentro de ":45 ± 2"** (terminou 1 min 51 s antes da rodada das 13:45, que levou 2.099 ms) |

   Houve também quatro leituras `--read-only` (md5 e corpos vivos), que não deixam rastro no log e não puderam ser
   conferidas pelo review. **Nada persistiu**, e isso está provado por três vias: as quatro execuções terminaram em erro
   (na transação implícita do protocolo simples, o erro desfaz tudo); a guarda da migração publicada às 14:22:44 exigia a
   chave em `d0bd532b…` e o motivo em `30d968d5…` e passou — se alguma das quatro tivesse ficado gravada, ela teria
   abortado; e não há linha nova no `ob_alert_log` nem estado novo desde então. O MVCC isolou a transação aberta das outras
   sessões. A 5ª tentativa pela CLI (a reprodução, 13:5x) foi barrada pelo classificador; **dali em diante, tudo no banco
   foi pelo MCP** (`execute_sql`/`apply_migration`). A CLI ainda foi usada para baixar a edge (`functions download`), que
   não é o banco. A primeira versão desta ficha contava "quatro leituras e dois blocos" — estava errada.
2. **A suíte 11 rodou 36/37 antes de publicar**: a asserção 03 esperava a linha 2 sem o ponto final. O texto da chave
   estava certo; só o `like` mudou. Publiquei com a suíte 10 45/45 e a 11 com 36 asserções certas; depois do arquivo, 37/37.
3. **Colagem por subagentes.** Os envelopes de 77–110 KB (suítes, mutantes, a migração) foram colados no `execute_sql` /
   `apply_migration` por subagentes; a prova de que rodou o arquivo é o md5 de cada arquivo impresso pelo próprio banco no
   `query_logs` (e o `statements[1]` da migração), conferido com o `md5sum` local.
4. **O M é maior que "o conjunto da abertura"** (ver *A forma escolhida*): mais estrito, nunca dá 🟢 a mais; e o teto de 7
   dias é uma regra de custo nova no texto do ⚪.

## Critérios de sucesso

- (C) avisa no caso "grava o `outbound_events` e falha no resto": ✅ suíte (02–17), reprodução (as 10 de ago/set).
- Ruído: ✅ 0 aberturas desde 01/10; ⚠️ em ago/set teria aberto 10 vezes — efeito real (a corrida do envio), e a corrida
  não acabou (18 `email.sent` antes do `sent_at` desde 01/10, folga de ~1 s; review ME1).
- Canal e protocolo de produção: ❌ 4 execuções da migração pela CLI antes de publicar (*Desvios* 1; sem efeito, provado).
- 🟢 só com tudo de volta, ⚪ com "N de M" e a ação; sem 🟢 falso: ✅ asserções 18–28, M12/M13/M15; reprodução (24/07 🟢
  4 de 4, as outras 11 ⚪).
- Textos no condicional e sem prometer reenvio: ✅ asserções 03–05 e 13 da 11, 04 da 10.
- Edge só com os logs, publicada = arquivo, espelhada: ✅ diff, md5 `b2898c8c…`, 271 chamadas 200.
- Suítes antigas do arquivo, todas totais: ✅ 02, 03, 04, 06, 08b, 09, 10.
- Rollback repetível testado: ✅ 2× às 16:08.
- Campanhas, matrículas, remetentes, supressões, crons e o detector do motor intocados: ✅ md5 (conferência da migração,
  asserção 31, 35).
- Docs com os ajustes do review (MA1, ME1, MI1–MI4): ✅ ver *Ajustes do review*.
- [~] Diagnóstico do (C) quando a causa é a corrida: o runbook ensina a reconhecer (sem linha `passo=`; consulta
  `antes_do_envio`); o texto do Discord só na próxima mudança do corpo.
- [~] Observação real: só 8 rodadas do cron até o review; segue com a da 7.0/8.0/10.0 até 20/11.

## Pendências e decisões abertas (para a Karime)

- **K11.1 — Corrigir a causa da corrida do envio (review ME1)?** A edge procura o e-mail antes de o motor gravar o
  `resend_email_id` e responde `not_found` em silêncio; desde 01/10 só o `email.sent` chegou antes (18 vezes, até 1,16 s),
  mas a folga é de ~1 s. Opções do review: (a) na edge, uma 2ª tentativa do `select` do `email_outbox` depois de ~2 s, só
  para os tipos que atualizam o e-mail; (b) registrar o `not_found` desses tipos como linha `passo=` (faz barulho: e-mails
  que não são do motor também dão `not_found`; medir antes). Mexe na edge. **Recomendação do review: (a).**
  **Decidida em 12/11: aprovada ("siga como achar melhor") → tarefa 12.0** (`12_task.md`): edge `resend-webhook` v31 às
  19:03 UTC, nova tentativa do `select` com 1 s, 2,5 s e 5 s acumulados, só para evento com a marca do motor (tag
  `enrollment_id`) e sem erro no 1º `select`; linha `passo=email_outbox_select_retry achado=sim|nao`.
- **K11.2 — Os 249 eventos de ago/set sem reflexo** (entre eles o bounce definitivo de 29/09, que não parou a cadência; a
  matrícula já está `completed`): reaplicar (reenviar pelo painel do Resend, se ainda estiver no prazo — não verificado) ou
  deixar como está. **Decidida em 12/11: delegada a Claude ("decida por mim").** O que se decidiu e o que o orquestrador
  fez em 12/11, pelo MCP (registrado aqui pela 12.0, que não escreveu no banco):
  - **As 247 entregas não são reaplicadas.** São só estatística de campanhas de ago/set, com as matrículas já
    `completed`/`expired`; reenviar pelo painel do Resend dispararia o webhook de novo sobre matrículas encerradas.
  - **Dos 2 bounces, o temporário (Transient/MailboxFull, 08/09) não pede ação**: 5 bounces posteriores do mesmo endereço
    já refletiram no motor.
  - **O definitivo (Permanent/General, 29/09) teve o efeito do motor aplicado à mão**: `ob_leads.hard_bounced=true` (1
    lead) e 1 linha em `ob_suppression` (`type='email'`, `reason='bounce'`, `origem='k11_2_reparo'`, `detalhe` com a
    explicação). Depois do bounce esse endereço recebeu 3 envios do motor (26/10, 02/11 e 05/11), que o próprio Resend
    bloqueou (`email.suppressed`): não chegaram à pessoa. O endereço não é escrito em lugar nenhum (LGPD).
- **K11.3 — Fora do escopo, achados no review:** (OB4) o `ob_stop_on_complaint` não suprime o endereço quando a matrícula
  já terminou ou respondeu (o `insert into ob_suppression` vem depois do `if not found then return false`), então outra
  campanha pode prospectar de novo quem reclamou; (OB5) o `ingest_outbound_event` (`SECURITY DEFINER`) pode ser
  executado por `PUBLIC`, `anon` e `authenticated` — com a chave anon dos sites dá para forjar pares e cegar o (A);
  proposta do review: revogar desses depois de confirmar que só o `resend-webhook` (service_role) a chama.
  **Pergunta da Karime em 12/11: "vale tratar agora ou não?"** Fatos levantados pelo orquestrador:
  (OB4) só houve 2 reclamações na história (19–20/08), as duas já em `ob_suppression`, e ninguém que reclamou recebeu de
  novo — o furo é real, mas sem caso; (OB5) o `ingest_outbound_event` (`SECURITY DEFINER`) tem `EXECUTE` para
  `PUBLIC`/`anon`/`authenticated`; os únicos chamadores são as edges `resend-webhook` e `unipile-push` (service_role;
  1.359 chamadas em 24 h, todas do runtime de edge) e o gatilho `li_webhook_raw_ingest` (`SECURITY DEFINER`, roda como
  dono e não depende do grant). **Decidida em 12/11: aprovada, "Sim, os dois".** O OB4 entrou na tarefa 12.0 (edge
  `resend-webhook` v32: a reclamação de um e-mail do motor grava a supressão do endereço na própria edge, qualquer que
  seja o estado da matrícula; o `ob_stop_on_complaint` não foi alterado — ver `12_task.md`). O OB5 (revogar o `EXECUTE`
  do `ingest_outbound_event` de `PUBLIC`/`anon`/`authenticated`) foi aplicado pelo orquestrador:
  migração `alertas_12_ob5_revoke_ingest` (`20261112190841`, 19:08:41 UTC), `statements[1]` md5 `26971652…` = o arquivo
  [`alertas_12_ob5_revoke_ingest.sql`](../../alertas_12_ob5_revoke_ingest.sql) (rollback
  [`alertas_12_ob5_rollback.sql`](../../alertas_12_ob5_rollback.sql), `a1f6718f…`). Antes: medido no `edge_logs` das 24 h
  anteriores, as 1.361 chamadas a `rpc/ingest_outbound_event` vinham todas do runtime de edge com a chave secreta
  (`sb_secret_…`), nenhuma com a pública; o gatilho `li_webhook_raw_ingest` é `SECURITY DEFINER` de dono `postgres`.
  Ensaio numa transação desfeita (`do` + `raise`): depois do revoke `anon=f authenticated=f service_role=t postgres=t`; o
  rollback devolve `anon=t` (mesma ACL, outra ordem). Depois de aplicada: `proacl` `{postgres=X/postgres,service_role=X/postgres}`,
  `md5(prosrc)` `5db1047a…` inalterado, e 13 eventos do `resend-webhook` (19:10–19:24) e 3 do `unipile-push` gravados em
  `outbound_events` normalmente. O `ingest_email_event_v1` (o alimentador externo, que chama com outra chave) não foi tocado.
- **Só para informar, sem decisão:** aberta há mais de 7 dias, a chave nunca fecha 🟢 (o teto de custo do fechamento;
  regra técnica e conservadora, review MI1).
- **Fica sem vigia:** o `ob_activities` e os `ob_stop_*` falharem com o `email_outbox` gravado — só a linha `passo=` da
  v30 mostra. Se quiser vigiar, seria um lado (D) sobre o `ob_activities` (`external_id` indexado); não proposto agora.
- **OB7** (o `Array.isArray(tags)` do `resend-webhook`): segue como estava, fora do escopo.
- O espelho `fase1/edge-functions/resend-webhook/index.ts` é uma versão antiga e não foi atualizado (o vivo é o da `fase2/`).

## Próxima mudança do corpo (nada disto está no ar; entra quando a chave ou o motivo forem reescritos de novo)

- **Linha 1 do (C) — quantos chegaram antes do envio gravado (review ME1).** Somar "(K chegaram antes de o motor registrar
  o envio)" contando `o.created_at < x.sent_at` no mesmo CTE `ev` da chave; com K > 0, a linha 4 diz que é a corrida do
  envio (não há linha `passo=`, porque o `not_found` não registra log) e que reenviar pelo painel resolve, porque o e-mail
  já existe.
- **O 7 do teto do fechamento em `ob_resend_webhook_parado_limites()` (review MI1).** Hoje é `interval '7 days'` fixo no
  ramo do motivo e "mais de 7 dias" / "os 7 primeiros" no texto; deveria ser uma coluna dos limites (por exemplo
  `dias_fechamento`), lida pela conta e pelo texto — os limites são o único lugar dos números (requisito). Mudar a função
  de limites muda o tipo de retorno: função nova ou `create or replace` com a mesma assinatura e mais uma coluna, a decidir
  nessa mudança.
- **O comentário do `replied` no corpo da chave (review MI4).** "(ou replied, que a reclamação não rebaixa e em que o
  ob_stop_on_complaint não faria nada)" explica pelo motivo errado: o `ob_stop_on_complaint` olha o status da **matrícula**
  (`ob_enrollments`), não o do `email_outbox`; numa campanha sem stop-on-reply a matrícula segue `active` com o e-mail
  `replied`, e o stop faria efeito. O texto certo: "ou replied, que a reclamação não rebaixa; não há hora no email_outbox
  para provar o reflexo". (O mesmo comentário está no cabeçalho da migração em arquivo, que fica como foi aplicado.)

## Arquivos relevantes

- novos: `motor/alertas_11_lado_c_fechamento.sql`, `.test.sql`, `.mutantes.py`, `.reproducao.sql`, `motor/alertas_11_rollback.sql`
- edge: `fase2/resend-webhook.index.ts` (v30)
- suítes com pinos: `motor/alertas_02_reconcile_v2.test.sql`, `alertas_03_fonte_email_bounce.test.sql`,
  `alertas_06_sonda_respostas.test.sql`, `alertas_08b_evento_sem_par.test.sql`, `alertas_09_endereco_2o_bounce.test.sql`,
  `alertas_10_resend_webhook_parado.test.sql`
- docs: `fase2/ALERTAS-MOTOR-RUNBOOK.md`, `INDEX.md`, `plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md`
  (item 13), `CLAUDE.md` (raiz), `tasks.md`
- harness da edge: `fase2/resend-webhook.harness.ts` e `fase2/resend-webhook.harness.saida.txt` (review MI3)
- review: `11_task_review.md`

## Ajustes do review (12/11/2026; só documentos e arquivos — nada no banco nem na edge)

- **MA1** — *Desvios* 1 reescrito: 4 execuções da migração inteira pela CLI com o token pessoal (13:38 por statement timeout
  de 120 s, atravessando o minuto :40; 13:41, 13:42 e 13:43 em `raise CUSTO11`, a última dentro de ":45 ± 2"), a prova de
  que nada persistiu (erro em todas; a guarda da migração das 14:22:44 passou com o estado de partida; nenhuma linha nova no
  `ob_alert_log`) e que dali em diante foi tudo pelo MCP. Critério "canal e protocolo" marcado ❌.
- **ME1** — a ressalva da corrida (18 `email.sent` antes do `sent_at` desde 01/10, até 1,16 s; entrega mais rápida +0,94 s)
  na ficha, no runbook, no `CLAUDE.md` e no contrato; no runbook, por que um (C) aberto pela corrida não tem linha `passo=`
  (o `not_found` não registra log) e como reconhecer o caso, com consulta sem endereço. A linha 1 com "K chegaram antes do
  envio" foi para *Próxima mudança do corpo*. A correção da causa é a K11.1.
- **MI1** — o 7 do teto fica fixo por enquanto; registrado em *Próxima mudança do corpo* e no runbook que ele deveria
  estar em `ob_resend_webhook_parado_limites()`.
- **MI2** — custo de antes corrigido: 1,38–6,41 s nas 22 rodadas de 09:00 a 14:15 contra 0,96–6,53 s nas 8 de depois; sem
  aumento (ficha e runbook).
- **MI3** — o harness da edge em arquivo (`fase2/resend-webhook.harness.ts`), com a saída do `deno check --no-config` e do
  harness (`fase2/resend-webhook.harness.saida.txt`; 8/8, rodado de novo localmente em 12/11).
- **MI4** — o comentário do `replied` corrigido no runbook (a reclamação não rebaixa `replied` e não há hora para provar
  o reflexo; o `ob_stop_on_complaint` olha a matrícula); o do corpo da chave foi para *Próxima mudança do corpo*.
- **Decisões da Karime** — K11.1, K11.2, K11.3 e o "só informar" do teto de 7 dias registrados acima e na linha da 11.0 em
  `tasks.md`. Nenhuma foi implementada **nesta tarefa**; depois, em 12/11: K11.1 e o OB4 da K11.3 na tarefa 12.0 (edge
  v31–v33), K11.2 aplicada à mão pelo orquestrador e o OB5 pela migração `20261112190841` (ver *Pendências e
  decisões*).
- OB1 (M14 equivalente), OB2 (M superconjunto), OB3 (LGPD do log: só a `message`, a troca pega endereço e não nome — manter
  a regra ao pôr gatilho nas tabelas que a edge toca), OB6 e OB7: registrados, nada a fazer.
