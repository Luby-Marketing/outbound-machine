# Review: Task 7.0 - Reprodução, observação de 2 semanas e fechamento

**Revisor**: AI Code Reviewer
**Data**: 2026-11-06
**Arquivo da task**: 7_task.md (fechamento em 06/11 ~23 h UTC, sem mudança em produção; observação de 07/11 a 20/11 pendente)
**Status**: APROVADO COM OBSERVAÇÕES — corrigir M1 e M2 (as réguas) **antes de 09/11**, quando a observação começa a contar

## Resumo

A 7.0 fecha o pacote sem tocar em produção, e isso confere. Nenhuma migração depois de `20261106215732`. Os md5 vivos e os
crons são os declarados. A edge segue na versão de plataforma 22 de 12:13:35 UTC.

**A reprodução da fonte `email` está exata.** Refiz a simulação com o corpo do arquivo, em 6 pedaços de 30/09 a 06/11 00:00,
carregando o estado entre eles:

- deu **22 mensagens** de 07/10 a 06/11 (conta 3, inválido 8, bloqueio 11), por família, abertura e fechamento iguais ao
  `qa_report.md`;
- a única mensagem de fim de semana é a do sábado 24/10.

A conta do total também bate: 22 + 54..68 + 5 + 22 = 103..117, ou 4,68..5,32 por dia útil (22 dias úteis conferidos).
A parte de campanha parada está rotulada como aproximada e reaproveita a 5.0: as 27–34 aberturas são as 1,23–1,55 por dia
útil com "+1 h". **A meta não atingida está dita sem maquiagem** no `qa_report.md`, no `INDEX.md` e na `7_task.md`, com
causa e propostas (P1–P4) sem nenhuma aplicada.

As suítes rodaram do arquivo. Na 2ª rodada, 02 (`9c0883ba…`) deu **127/127** às 23:20:52 e 03 (`80ca0197…`) deu
**69/69 no modo pós** às 23:25:47. Os md5 do `query_logs` batem com o meu `md5sum` LF dos arquivos.

Os problemas estão nas réguas e numa perda de cobertura:

- **M2** marcaria como "suspeito" todo 🟢 legítimo de bounce;
- **M1** não soma o resumo diário, que a meta e a reprodução contam;
- **a suíte 02** deixou dois motivos do `ob_alert_motivo` sem asserção de texto em nenhuma suíte.

Nada disso mexe em produção. Mas as duas réguas decidem o veredito da observação de 2 semanas.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `motor/alertas_07_reproducao_30d.sql` (`5d6e0e7c…`) | ✅ OK (refeito, bate) | 1 baixa |
| `motor/alertas_07_medicao.sql` (`193afc76…`) | ⚠️ Problemas | 2 médias, 1 baixa |
| `motor/alertas_02_reconcile_v2.test.sql` (`9c0883ba…`) | ⚠️ Problemas | 1 média, 1 baixa |
| `motor/alertas_03_fonte_email_bounce.test.sql` (`80ca0197…`) | ✅ OK | 1 baixa |
| `motor/alertas_04_higiene_email.test.sql` (`06fbcb1c…`) | ✅ OK (só P01) | 0 |
| `motor/tasks/prd-alertas-acionaveis/qa_report.md` | ✅ OK | 1 baixa |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` | ✅ OK | 1 baixa |
| `INDEX.md` | ✅ OK | 1 baixa |
| `contrato-motor.md` (itens 13 e 14) | ✅ OK | 1 baixa |
| `CLAUDE.md` (raiz, bullets Email e Health alerts) | ✅ OK | 1 baixa (a mesma do contrato) |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. Nada mudou em produção:

- `list_migrations`: a última é `20261106215732`;
- as 20 desde `20261105220058`;
- crons 33/34/36/38/80/127 ativos, com os md5 de comando do `qa_report`; 37/48/49/51/52/62 ausentes;
- `ob-engine-alert` na versão 22, `updated_at` 06/11 12:13:35.887 UTC.

### 🟡 Problemas Major (gravidade média)

**MA1 — A régua M2 conta todo 🟢 de bounce como "suspeito".** O problema está em `alertas_07_medicao.sql`, M2, e no runbook,
*Medição dos objetivos*:

- O filtro é `l.motivo ~* '(janela|pausad|arquivad|encerrad|prazo|7 dias|menos de 200|cadência terminou|sem envio pendente)'`.
- O único 🟢 do bounce no `ob_alert_motivo` vivo (`d7e585e9`) é
  `format('A taxa voltou para %s%% em 7 dias (%s de %s envios), abaixo do limite de atenção de %s%%.', …)`.
  Ele contém "7 dias".
- Na observação, cada fechamento 🟢 de `resend_conta_bounce`, `bounce_invalido:*` ou `bounce_bloqueio:*` cai em
  `suspeitos`. A meta "0" falha sem haver falso Recuperado.
- O teste da 7.2 deu `suspeitos = 0` em 06/11 só porque nenhum bounce fechou 🟢 naquele dia: o único 🟢 foi o das 19:45.
- O "7 dias" estava lá pelo cold call, mas o motivo de 7 dias do cold call já é ⚪ ("Encerrado sem solução: o pedido de
  telefone passou de 7 dias…").

Correção:

- Tirar `7 dias` do padrão, ou trocar por `passou de 7 dias`.
- Acrescentar ao teste da régua um 🟢 de bounce real ou de fixture, que tem de dar `suspeitos = 0`.

**MA2 — A M1 não soma o resumo diário, mas a meta e a reprodução somam.** O problema está em `alertas_07_medicao.sql`, M1, na
2ª consulta ("total e média por dia útil"):

- A consulta conta só `ob_alert_log` com `posted_at`, e o resumo não grava linha no log.
- O cabeçalho da M1 e a tabela do runbook dizem "+ 1 resumo por dia útil em que a M3 tem alerta", mas a consulta não faz
  isso.
- A reprodução conta o resumo: 22 de 103–117. Quem rodar a M1 em 20/11 vai comparar um número **sem** o resumo com uma meta
  medida **com** ele. Na faixa da reprodução, isso é a diferença entre 3,68–4,32 ("dentro") e 4,68–5,32 ("fora").
- Não é maquiagem intencional, mas a régua puxa para o lado da meta atingida. A P3 (o resumo não conta) é decisão da
  Karime, não da régua.

Correção:

- Na 2ª consulta da M1, somar 1 por dia útil com resumo postado. Pelo log de hoje, isso é o dia útil em que a M3 deu
  `deviam_aparecer > 0`. Melhor: a chamada das 12:05 respondeu 200 com `posted:true`.
- Devolver as duas colunas, `por_dia_util` e `por_dia_util_sem_resumo`, como no `qa_report`.

**MA3 — A suíte 02 deixou dois motivos de campanha parada sem asserção de texto.** O problema está em
`alertas_02_reconcile_v2.test.sql`, M09 e M10, linhas ~221–254.

- A 1ª rodada mostra por que as asserções caíram. No placar de 22:50:48, M01, M02, M08, M09, M10 e M11 voltaram
  "Sem envio pendente…": as matrículas das fixturas têm `next_run_at = now() + interval '1 day'`, e a 05b pôs o portão
  `ob_motor_envios_pendentes(v_cid) = 0` antes da janela.
- A reescrita trocou o texto exato por `split_part(v_x, ' | ', 1) = 'encerrado'`.
- Para M01 e M11 isso ainda prova algo. `ob_motor_envio_parado_voltou` é avaliado primeiro, então voltar à regra antiga
  ("qualquer envio depois da abertura") as derruba. O 🟢 novo e o "envio antes da abertura" estão na 53, 56 e 57 da suíte
  05. Conferi: a fixture `c12` tem um convite de 8 dias atrás, anterior à abertura, e a 56 cairia se o
  `a.created_at > p_desde` sumisse.
- M09 e M10 eram as **únicas** asserções de dois ramos do `ob_alert_motivo`:
  - `'A janela de envio da campanha fechou, sem envio desde o aviso.'`;
  - `'Sem envio desde o aviso, mas a fila deixou de atender às condições do alerta.'`.
- `grep` nos `*.test.sql` e `*.mutantes.*`: zero ocorrências dos dois textos. Um mutante que troque um pelo outro, ou que
  feche 🟢 com janela fechada **depois** do portão de pendência, passa nas 6 suítes.

Correção:

- Nas fixturas `c_fora` e `c_dentro`, matrícula com o passo de e-mail vencendo (`next_run_at <= now()`), para
  `ob_motor_envios_pendentes > 0`.
- Voltar M09 e M10 ao texto exato.

### 🟢 Problemas Minor (gravidade baixa)

**MI1 — "Abre + fecha = 2 × aberturas" contradiz "2 seguiam abertas no fim".** Em `qa_report.md` §2 (fonte `engine`), as
54–68 mensagens são 2 × 27–34. Mas o mesmo parágrafo diz que 2 aberturas não fecharam na janela, o que dá 52–66 mais os
fechamentos de abertas antes de 06/10. A conclusão não muda (4,59–5,23 contra ≤ 4). Correção: escrever "até 54–68"
ou recontar os fechamentos na janela.

**MI2 — O arquivo da reprodução não reproduz o resultado sozinho.** Em `alertas_07_reproducao_30d.sql`:

- devolve as transições, mas não traz a agregação por família nem os cortes e o estado entre os 14 pedaços;
- para conferir os 22, tive de escrever o filtro (`tr in ('open','escalate','recover') and notify`) e passar o estado à mão.

Correção: acrescentar no fim, em comentário, a consulta de contagem e a lista de cortes, com o estado de entrada de cada
pedaço ou a instrução de encadear.

**MI3 — D13, C02 e C06 filtram a higiene por prefixo.** Em `alertas_03_fonte_email_bounce.test.sql:525/557/574`,
`alert_key not like 'email_higiene%'` tira do teste LGPD (D13) e da contagem (C02, C06) também `email_higiene_disparo` e
qualquer chave nova da higiene, não só o vigia `email_higiene_parada` que motivou o ajuste. Correção:
`alert_key <> 'email_higiene_parada'`. A causa (o vigia fala com `p_agora` no futuro) está bem registrada como proposta
em `qa_report.md` §9, sem aplicar.

**MI4 — O INDEX erra a contagem das migrações, e o "byte a byte" vale para 18 de 20.**

- O `INDEX.md` (bloco do fechamento) diz "as 20 migrações do pacote (`20261106031804`…`20261106215732`)". Nesse intervalo
  são **19**; as 20 começam em `20261105220058`, como o `qa_report` diz.
- O "`statements[1]` achado byte a byte" vale para 18 de 20:
  - a v1 da 1.0 (`7a2b4f90…`) não está em arquivo, e isso está registrado;
  - a de 05/11 (`5f304c9f…`, 1.115 bytes) tem o espelho `fase2/ob_engine_alert_reconcile_statement_timeout.sql` com
    cabeçalho diferente. Procurei o md5 em cada início de linha do arquivo em LF: 0 achados. O conteúdo SQL é o mesmo.

Correção: trocar o intervalo no INDEX e dizer "18 de 20 achados byte a byte (a v1 da 1.0 sem arquivo; a de 05/11 com o
cabeçalho do espelho diferente)".

**MI5 — O alimentador externo cega mais do que o bounce.** O `CLAUDE.md` diz "if it stops, the bounce alerts go blind" e o
runbook diz "a fonte email de bounce inteira depende dele". Mas a higiene também lê o `email_events`: o
`ob_email_higiene_eventos_v2` (`8da6fbf1…`) tem `from public.email_events e`. Se o alimentador parar:

- domínio morto novo deixa de ser suprimido;
- reclamação de spam deixa de avisar;
- e nada abre, porque o vigia `email_higiene_parada` só olha se a rotina rodou, não se chegou evento.

Correção: uma frase no `CLAUDE.md`, no contrato (item 13) e no runbook. A chave proposta `email_events_parado` (K3 da 6.0,
aberta) cobriria as duas coisas.

**MI6 — A janela padrão das consultas não é a da observação.** Em `alertas_07_medicao.sql`, as cinco consultas usam
`2026-11-09 → 2026-11-21`, enquanto `7_task.md`, `qa_report.md` e o runbook dizem 07/11 a 20/11. Correção: alinhar, ou
dizer no cabeçalho por que começa na segunda (o fim de semana entra no total da M1 e não no divisor).

**MI7 — O runbook não registra o resultado do fechamento.** O bloco "Estado final em 06/11/2026" de
`fase2/ALERTAS-MOTOR-RUNBOOK.md` aponta para o `qa_report`, mas não diz que a meta de volume ficou fora (4,68–5,32 por dia
útil na reprodução). O INDEX diz. Correção: uma linha no bloco.

**MI8 — Duas frases imprecisas no contrato.** No item 14 de `contrato-motor.md`:

- "nunca sábado, domingo ou madrugada UTC": a regra é a janela da própria campanha, no fuso dela, e os dias do tick. Uma
  campanha com janela 0–23 conta a madrugada.
- "🟢 só com prova (um envio…)": desde a 05b, é um envio **do tipo que estava parado**.

Correção: trocar as duas frases.

**MI9 — A M02 ficou sem poder de distinguir.** Em `alertas_02_reconcile_v2.test.sql`, "envio ANTES da abertura não conta"
passa com qualquer regra, porque a fixture não tem estado com o tipo parado. Correção: deixar registrado que a cobertura
real é a 56 da 05, ou dar à M02 um estado com o tipo e o envio antes.

## ✅ Destaques Positivos

- **A reprodução de `email` é exata e refazível.** Refeita do arquivo, deu exatamente o que o `qa_report` publica: famílias,
  "Piorou" de 08/10 e 21/10, fechamento de 12/10 da conta, a mensagem do sábado 24/10 e o aviso de 20/10 18:45 (~46 h antes
  dos 4%).
- **Total e meta ditos sem maquiagem.** O `qa_report` traz os dois totais, com e sem resumo, a causa e as propostas, e "Não
  mudei limite". A K1 aparece como decidida pela Karime. As 7 decisões abertas (sonda 400×1.000, horas, alimentador externo,
  cron 36, K4 da 4.0, região EUA, meta P1–P4) estão em aberto, sem nenhuma decidida pelo executor.
- **A 2ª rodada das suítes conferida por md5.** 02 deu 127/127 e 03 deu 69/69. A 1ª rodada (121/127 e 66/69) ficou
  registrada com o motivo de cada queda, sem esconder.
- **As causas das quedas estão certas:**
  - a 05b mudou o fechamento de campanha parada;
  - o vigia da higiene fala para `p_agora` futuro. Conferi no corpo vivo `c0c5cbec`: o retorno antecipado só existe para
    `p_agora < now() - 5 min`.
- **A conferência final bate com o banco:**
  - 13 md5 vivos conferidos por mim, iguais;
  - `statements[1]` de 05, 05b, 05c, 06 e 06b com o md5 LF dos arquivos;
  - limites `ob_email_bounce_limites` e `ob_email_respostas_limites` iguais ao contrato e ao INDEX.
- **M4 reproduz.** 0 envio para domínio suprimido em 445 envios desde 16:22:57 (403 até 22:40; o `qa_report` diz 402, o que
  é diferença de borda).
- **LGPD:** nenhum endereço ou nome de lead nos arquivos novos. O único `@` é o padrão `%@dominio.com` do runbook.
- **Limites das réguas assumidos por escrito:** as 6 h do `pg_net` na M3 e na M5 por fonte, e o 🟢 com texto certo e prova
  errada que a M2 não pega.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (SQL só leitura, sem dado de lead, pt-BR) | ✅ |
| Banco/Postgres (sem mudança em produção, md5 conferidos, suítes do arquivo) | ✅ |
| REST/HTTP (edge intocada; 200 ⇒ as duas fontes ok, conferido no espelho `index.ts:425`) | ✅ |
| Logging/observabilidade (réguas M1–M5) | ⚠️ M1 sem o resumo, M2 com falso positivo |
| React | n/a |
| Testes (suítes 1.0–6.0) | ⚠️ 2 motivos sem asserção (MA3) |

## Recomendações

1. **Antes de 09/11:** corrigir a M2 (tirar `7 dias`) e a M1 (somar o resumo, duas colunas). Copiar no runbook.
2. Fixtura com envio pendente em `c_fora` e `c_dentro` e o texto exato de volta em M09 e M10 (MA3). Rodar a 02 de novo do
   arquivo.
3. Acertar o intervalo das migrações no INDEX e o "18 de 20 byte a byte" (MI4).
4. Registrar que a higiene também depende do alimentador externo (MI5): `CLAUDE.md`, contrato e runbook.
5. Completar o arquivo da reprodução com a contagem e os cortes (MI2), e o "até" nas 54–68 (MI1).
6. Trocar o prefixo `email_higiene%` pela chave exata (MI3), alinhar a janela padrão (MI6), uma linha de resultado no
   runbook (MI7) e as duas frases do contrato (MI8).

## Veredito

**APROVADO COM OBSERVAÇÕES.** O fechamento é honesto e o estado declarado é o do banco. A parte que dá para refazer sem
custo, a fonte `email` dos 30 dias, bate número por número.

As três médias não pedem mudança em produção, mas duas delas são as réguas da observação. Se ficarem como estão, a M2 pode
reprovar o objetivo "nenhum falso Recuperado" por causa de um 🟢 de bounce legítimo, e a M1 pode dar a meta de volume por
atingida por não contar o resumo. Corrigir antes de segunda, 09/11.

**Não verifiquei:**

- as mensagens no canal do Discord (sem acesso);
- a edge byte a byte (só versão e `updated_at`; o download é pela CLI);
- a reprodução de calendário da 5.0, que reaproveitei sem refazer;
- M3 e M5 por fonte de 06/11 (o corpo da resposta já saiu do `pg_net`);
- o conteúdo do resumo das 12:05.

## Correções aplicadas (06/11, ~23:30–23:40 UTC)

Só arquivos do repo; nada em produção.

| Achado | Correção | Prova |
|---|---|---|
| MA1 (régua M2) | `alertas_07_medicao.sql`: padrão `passou de 7 dias` no lugar de `7 dias` | `alertas_07_medicao.teste.sql` (`491db0d9…`): TESTE M2 OK às 23:33; 🟢 de bounce real não sai suspeito; o padrão antigo o marcava |
| MA2 (régua M1) | M1 soma 1 resumo por dia útil com resumo postado; devolve média com e sem resumo | 06/11: 7 mensagens = 6 + 1 resumo |
| MA3 / MI9 (suíte 02) | `c_fora`/`c_dentro` com envio pendente; M09/M10 de volta ao texto exato; M01, M02, M11 com o aviso do tipo parado no estado, num sub-bloco desfeito; M02 volta a distinguir regra certa × errada | fumaça às 23:36 com os 5 textos; suíte `243f892c…` (127 asserções) — **127/127** às 23:39:17 (`query_logs`) |
| MI1 | "até 54–68", "até 103–117", "até 4,68–5,32" no `qa_report.md` | — |
| MI2 | cortes, encadeamento de estado e contagem no fim de `alertas_07_reproducao_30d.sql` (`9f4c9743…`) | — |
| MI3 | D13/C02/C06 da 03 filtram `<> 'email_higiene_parada'` | suíte `364364ed…` (69 asserções) — **69/69** modo pós às 23:50:58 (`query_logs`) |
| MI4 | INDEX e `qa_report` §1: intervalo das migrações certo; "byte a byte" 18 de 20, com o motivo | — |
| MI5 | higiene também depende do alimentador externo do `email_events`: `CLAUDE.md` raiz, contrato item 13, runbook | — |
| MI6 | observação 09/11–20/11 (`[2026-11-09, 2026-11-21)` UTC) igual em consultas, runbook, `qa_report`, `7_task.md`, `tasks.md`, INDEX | — |
| MI7 | runbook registra a meta de volume fora | — |
| MI8 | item 14 do contrato: janela da campanha nos dias que o motor envia; 🟢 só com envio do tipo parado | — |

md5 LF (06/11 23:37 UTC): `alertas_07_medicao.sql` `3aeead9a…`, runbook `a6065fbc…`, INDEX `e9c9f7b2…`, contrato `18774707…`, `CLAUDE.md` raiz `75f406ab…`, `7_task.md` `bf9cc505…`, `tasks.md` `c64587d4…`.
