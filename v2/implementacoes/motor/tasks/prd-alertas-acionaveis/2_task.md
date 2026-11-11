# Tarefa 2.0: Reconcile v2 e edge v18 — escalada, fechamento com motivo, disparo único e resumo diário

**Status:** concluída — 06/11/2026

## Visão geral

Mudar **como** os alertas abrem e fecham, sem mudar ainda **quais** alertas existem. Ao fim desta tarefa:

- todo fechamento diz "🟢 Resolvido" ou "⚪ Encerrado", com o motivo;
- a piora de amarelo para vermelho gera mensagem;
- o pipeline anota o status visto de cada campanha (é o relógio da 5.0);
- a faixa de disparo único aceita outros prefixos além do engajamento (é a base da 4.0);
- sai o resumo diário dos alertas abertos há mais de 3 dias.

Cobre RF-21, RF-22, RF-23, RF-24, RF-28, RF-29 e RF-30, e a parte de infraestrutura de RF-08 e RF-19.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` → regra de linguagem com o usuário (textos das mensagens).
- `supabase-postgres-best-practices`.
- Agente `.claude/agents/task-reviewer.md`.
</skills>

<requirements>
- **Sem `DROP`:**
  - `ob_alert_reconcile_v2(p_source)` é uma função nova;
  - wrappers novos `ob_alert_reconcile_engine_v2()` e `ob_alert_reconcile_email()`, este último devolvendo
    conjunto vazio até a 3.0, ambos com `statement_timeout=30s`;
  - `ob_alert_reconcile`, `ob_engine_alert_reconcile` e a edge v17 ficam intactos, para o rollback.
- **Transições:**
  - `open` e `recover` como hoje;
  - `escalate` quando a severidade de uma chave aberta sobe (`warn` → `error`), devolvendo `severity_antes`;
  - descer de severidade atualiza o estado sem mensagem.
- **Fechamento:** `ob_alert_motivo(alert_key, source, opened_at)` calcula a classe e o motivo **antes** de
  remover o estado, pela tabela de classes da techspec. Os motivos de famílias que só nascem na 3.0 e na 6.0
  entram nas respectivas tarefas.
- **Status visto:** a tabela `ob_campaign_status_visto` é mantida a cada rodada da fonte `engine` e semeada com
  `coalesce(updated_at, created_at)`.
- **Fontes aposentadas:** `ob_bounce_watch` e `warmup` passam a ter conjunto vazio com `notify=false`. É o
  caminho da limpeza do estado legado sem `DELETE` no `execute_sql`. A chamada que limpa fica para a 3.0 (vigia)
  e a 6.0 (warm-up).
- **Disparo único:** `ob_alert_oneshot_claim()` e `_unclaim()` para os prefixos `eng_lifecycle:` e
  `spam_complaint:`, com índice parcial próprio. As funções antigas de claim continuam funcionando.
- **Resumo diário:** `ob_alert_digest(p_dias)` lista os abertos há mais de `p_dias`, das fontes do reconcile
  (`engine`, `email`, `warmup`; o vigia antigo fica fora até a 3.0, review M1), mais a idade da última rodada boa
  por fonte.
- **Edge v18:**
  - chama as duas RPCs em sequência e isoladas;
  - embeds: 🟡 Atenção, 🔴 Ação, 🔴 Piorou, 🟢 Resolvido — motivo, ⚪ Encerrado — motivo;
  - modo `digest`, com um embed só, descrição de até 4.096 caracteres, cortada com "+N";
  - desfaz `open` e `escalate` recusados pelo Discord;
  - confere `error` de toda chamada supabase-js;
  - responde o status por fonte.
- **Cron `ob_alert_digest`:** `5 12 * * 1-5`, que é 9h05 de Brasília (BRT, sem horário de verão). Era `0 12`; foi
  para o minuto 5 na review (B4), para ler o estado já reconciliado pela rodada das 12:00 do cron 38 e não postar
  no mesmo segundo que ela.
- A mudança de comportamento visível no canal se limita ao **formato** (ícone, palavra, motivo) e ao resumo. Os
  mesmos alertas de hoje continuam abrindo e fechando.
</requirements>

## Subtarefas

- [x] 2.1 Ler os corpos vivos (`ob_alert_reconcile` `7f28879…`, `ob_eng_lifecycle_claim`/`_unclaim`) e a edge v17
  publicada (`get_edge_function`). Registrar os md5. — `prosrc` de 06/11 04:1x UTC: `ob_alert_reconcile`
  `7f28879822c1bfa3c32e3df50937fe1e`, `ob_engine_alert_reconcile` `d6d6b5157f5deebe2eeceac2fd78ba23`
  (`statement_timeout=30s`), `ob_engine_alerts` `e3d4dba64da9901519fe4bf9e8af90ee`, `ob_eng_lifecycle_claim`
  `d66a2d7f2c98f8c4997e7c22bcb760d6`, `_unclaim` `6902ea49cc9f5294c40df64230601c20`, `_notifiable`
  `a8f378fa1cfd5b878a9db62a417673bc`. A migração confere os seis antes de aplicar e cinco de novo no fim. Edge v17
  baixada pela CLI (`functions download`): md5 `90f1e08d43e0ec9874f40d1b5872db88`, 10.627 bytes, igual ao
  `fase2/ob-engine-alert.index.ts` sem o CRLF. Cópia exata em `motor/edge-functions/ob-engine-alert/index.v17.ts`.
- [x] 2.2 `ob_campaign_status_visto` + semeadura. — 55 linhas semeadas com `coalesce(updated_at, created_at)` (a
  migração confere que cobre todas as campanhas). Mantida por `ob_campaign_status_visto_atualizar()`, que o
  `ob_alert_reconcile_v2('engine')` chama **antes** do detector. Sem FK (poria gatilho de integridade em
  `ob_campaigns`); campanha removida sai na rodada seguinte.
- [x] 2.3 `ob_alert_motivo` com as famílias que já existem (campanha, remetente, cold call, demais). — mais as fontes
  aposentadas (`ob_bounce_watch`, `warmup`) e o erro interno (vira ⚪ com o SQLSTATE, nunca 🟢, e não derruba a
  rodada). Tabela completa no runbook. Prova no ar, sem fechar nada: o `campaign_stale` da Talent Pool US (email),
  aberto desde 04/11, fecharia hoje como "Sem envio pendente: … só aguarda um prazo ou o fim da cadência" — o falso
  positivo que o `contexto-e-decisoes.md` descreve.
- [x] 2.4 `ob_alert_reconcile_v2` + wrappers + `statement_timeout`. — `ob_alert_reconcile_v2(source)` escolhe o
  conjunto e chama `ob_alert_reconcile_v2_aplicar(source, atual jsonb)`, que faz o diff (trava consultiva por fonte,
  `ON CONFLICT` nas aberturas, `DELETE … RETURNING` nos fechamentos). Wrappers `ob_alert_reconcile_engine_v2()` e
  `ob_alert_reconcile_email()` com `search_path=public` e `statement_timeout=30s` (P03 da suíte).
- [x] 2.5 `ob_alert_oneshot_claim`/`_unclaim` + índice parcial. — `ob_alert_log_pending_oneshot_v2_idx` (`ts`) com os
  dois prefixos no predicado. A claim antiga continua funcionando (O08).
- [x] 2.6 `ob_alert_digest`. — devolve também uma linha por fonte (`tipo='fonte'`) com a idade da última rodada boa
  (`ob_alert_fonte_rodada`, gravada pelo reconcile v2 só quando a transação commita).
- [x] 2.7 Edge v18: implementar, testes do harness e deploy pelo MCP. Espelhar em
  `motor/edge-functions/ob-engine-alert/index.ts`. — harness `index.unit.test.mjs` 50/50 e `index.mutantes.mjs`
  17/17 mortos. Publicada pelo MCP às 04:46 UTC (v18, `verify_jwt=false`); baixada de volta pela CLI: md5
  `49607951622df59bbccd7adf559cb009` (17.611 bytes), `diff` vazio contra o espelho.
- [x] 2.8 Ensaio: chamar `ob_alert_reconcile_v2('engine')` dentro de transação que aborta e conferir que as
  transições batem com as do reconcile atual no mesmo instante (zero transição esperada). — 04:39:48 UTC, uma
  transação `repeatable read` (mesmo snapshot), cada reconcile numa subtransação desfeita: v1 `[]`, v2 `[]`, estado
  resultante idêntico (`campaign_stale:47930768…` error e `cold_call_enrich:pendente_48h` warn), 1.244 ms × 1.236 ms.
- [x] 2.9 Virar a edge para a v18, agendar o cron do resumo e observar 4 rodadas (status por fonte, 200, sem
  transição espúria). — v18 no ar desde 04:46 (com o teste de rollback entre 05:02 e 05:17), cron 80 criado às 05:17,
  rodadas de 05:30, 05:45, 06:00 e 06:15 com 200, as duas fontes `ok` e zero transição. Ver "Observação".
- [x] 2.10 Atualizar `fase2/ALERTAS-MOTOR-RUNBOOK.md` (formato novo, resumo, rollback para a v17). — nota de 06/11,
  "Como funciona (v18)", tabela do formato, classes de fechamento, resumo diário, consultas de saúde por fonte,
  "Rollback para a v17" e as peças novas.
- [x] 2.11 Ajustes da review (`2_task_review.md`, aprovada com ajustes; detalhe por achado em "Ajustes aplicados"
  no fim dela). — M1 no ar às 06:43:33 UTC (`alertas_02c_resumo_sem_vigia`); A1, M2, M3, B3, B4 e B8 às 06:50:03
  (`alertas_02d_review_ajustes`); B1 e B2 na suíte; B5, B6 e B7 em documentação; edge com o desfazer pelo banco na
  plataforma 21 (07:22). md5 dos `prosrc` alterados: `ob_alert_digest` `d4773d05d7f3ffcc0d825d4a0d4c3247`,
  `ob_alert_motivo` `b0b1276f9eb8560ea942a8890f45ae74`, `ob_alert_reconcile_v2_aplicar`
  `f6338b6f90ef4a38833a7875bbc07899`, `ob_alert_oneshot_claim` `f86af2ae772bc7d1ec98b78195b50199` e o novo
  `ob_alert_desfazer` `f40e0689eb2063b1aec59c55f0a00db8`; os outros sete seguem com o md5 de 04:28.

## Detalhes de implementação

Ver `techspec.md` → "Visão dos componentes" (linhas do reconcile v2, wrappers, `ob_alert_motivo`, disparo único,
`ob_alert_digest`, edge v18), "Modelos de dados → Classes de fechamento", "Pontos de integração → Discord" e
"Principais decisões" (funções `_v2` em vez de `DROP`).

## Critérios de sucesso

- [x] 100% das transições `recover` publicadas trazem classe e motivo. — no banco: R29 (todo `recover` devolvido tem
  `motivo_classe` ∈ {resolvido, encerrado} e motivo não vazio) e R13 (o log também); mutante A3 (sem motivo) morre
  por R12/R13/R29. Na edge: C07 (sem classe ⇒ ⚪ "Motivo não informado.", nunca 🟢) e C08. Ainda sem fechamento real
  no canal (ver pendências).
- [x] Uma escalada `warn` → `error` gera exatamente uma mensagem, e a descida não gera nenhuma. — R05 (1 `escalate`
  com `severity_antes='warn'`), R08 (continuar em error não repete), R09 (descida: 0 transições, estado atualizado,
  log `deescalate`), R10 (subir de novo até o nível já avisado = estado atualizado, log `reescalate`, **sem**
  mensagem) e Y01 (oscilação `warn → error → warn → error` = exatamente 1 "🔴 Piorou"), com a régua em
  `ob_alert_state.nivel_avisado` (review A1); mutantes A1, A6, A7, A9, Y1 e Y2.
- [x] Discord recusando (simulado no harness): a abertura e a escalada voltam e saem no ciclo seguinte, e nada é
  duplicado. — C09, C10 (só o 2º lote é desfeito) e C11 (banco falso com diff de verdade: ciclo 1 recusado → estado
  volta; ciclo 2 posta uma abertura e uma escalada; ciclo 3 não posta nada). Desde a review (B3) quem desfaz é o
  banco, `ob_alert_desfazer`: Y02 (a escalada volta com severity, **title** e nível avisado de antes, e o log fica
  marcado em `discord_recusou_em`), Y03–Y05 (sai de novo uma vez; abertura removida; fechamento recusado marcado),
  Y06/Y07 (linha ausente volta em `falhas`; lista nula = 22023); edge C15, C16 e C16b; mutantes U2–U5 e M2, M5, M18
  da edge.
- [x] Resumo vazio não posta. Resumo com mais de 4.096 caracteres corta com "+N". — E01; E03 (60 itens: descrição
  ≤ 4.096, termina em "+N alertas não listados", listados + cortados = 60) e E04 (exatamente 1 cortado, no singular).
  Prévia com as linhas reais de hoje (fetch falso, nada enviado): 10 alertas, 1.396 caracteres, sem corte.
- [x] Erro numa fonte não impede a outra, e a resposta da edge diz qual falhou. — C13 (engine em timeout: a email
  roda, posta e a resposta traz `fontes.engine.error`, 500) e C14; mutante M4 morre.
- [x] Rollback testado: reimplantar a v17 volta ao comportamento de hoje sem perder estado. — 05:02–05:17 UTC (ver
  "Observação"): rodada das 05:15 na v17 com 200 e a resposta antiga; estado idêntico antes e depois (md5
  `07980618…`); a v18 voltou às 05:17 sem transição espúria.

## Desvios da techspec

- `ob_alert_digest` devolve duas colunas a mais (`tipo`, `idade_texto`): as linhas `tipo='fonte'` são a "idade da
  última rodada boa por fonte", e o texto da idade sai do banco, como os motivos.
- O resumo lista só as fontes do reconcile (`engine`, `email`, `warmup`). O vigia antigo (`ob_bounce_watch`) fica
  fora: o estado dele é um cooldown que nunca é removido. O filtro de 25 h da 1ª versão deixava passar o vigia "visto
  há 1 h" com a idade da vida inteira (review M1; corrigido em `alertas_02c_resumo_sem_vigia`, 06/11 06:43 UTC).
- **Tabela de classes de fechamento mudou na review (M2 e M3), decisão do orquestrador de 06/11.** Na techspec,
  "demais" fechava 🟢 "condição normalizada". Agora fecha ⚪ "A condição deixou de aparecer, sem prova de solução.",
  e 🟢 exige prova positiva lida no banco depois de `opened_at`: `webhook_silent:*` (evento novo), `li_account_down`
  (conta ativa e envio real; conta inativa → ⚪ "A conta foi desativada."), `eng_error` e `li_engage_error` (uma ação
  com sucesso) e `cold_call_enrich:pendente_48h` (os pedidos da janela saíram de `pending`; se ainda há pendente, ⚪
  "sem prova de solução"). Motivo da mudança: o alerta some do detector também quando a condição deixa de ser medida
  (conta desligada, campanha sem fila, janela fechada), e isso postava 🟢 sem nada resolvido. E o `paused_sender`
  passou a ser dito, com quantas pessoas esperam, antes de "a fila terminou"/"a cadência terminou" (M2: o caso real
  `sender_stuck:linkedin:qvfwS1wQ…` diria "ninguém depende dele" com 205 pessoas paradas). A techspec e o runbook
  foram atualizados. A review pedia o "sim" da Karime para mudar a tabela da techspec; o orquestrador decidiu.
- **Histerese (review A1):** `ob_alert_state.nivel_avisado` guarda o maior nível já avisado desde a abertura. A
  escalada só posta "🔴 Piorou" acima dele; a subida de volta a um nível já avisado fica no log como
  `transition='reescalate'`, sem mensagem (além do `deescalate` da descida).
- **Desfazer no banco (review B3):** a edge não apaga nem atualiza mais o estado direto. Manda o que o Discord
  recusou para `ob_alert_desfazer(p_recusadas jsonb)`, que devolve `severity`, `title` e `nivel_avisado` de antes (de
  `ob_alert_log.antes`) e marca `ob_alert_log.discord_recusou_em` também no fechamento recusado. Objetos novos:
  `ob_alert_desfazer`, `ob_alert_state.nivel_avisado`, `ob_alert_log.antes` e `ob_alert_log.discord_recusou_em`.
- **Disparo único (review B8):** idade máxima por prefixo: `eng_lifecycle:` 24 h (o `p_max_age`, herdado),
  `spam_complaint:` 7 dias fixos, para um Discord fora por mais de um dia não sumir com uma reclamação.
- Objetos não previstos: tabela `ob_alert_fonte_rodada` (última rodada boa por fonte), colunas `severity_antes`,
  `motivo_classe` e `motivo` em `ob_alert_log` (auditoria dos 100% de fechamentos com motivo), réguas
  `ob_alert_severidade_nivel`/`ob_alert_idade_texto` e o `ob_alert_reconcile_v2_aplicar` (o diff separado da escolha
  do conjunto, que é o que deixa a suíte testar abrir/escalar/fechar sem mexer no detector).
- A descida de nível fica no log como `transition='deescalate'` (sem mensagem).
- O conjunto do detector é normalizado (chave repetida → nível mais alto; severidade/título vazios → `warn`/chave;
  `notify` nulo → true). No v1 qualquer um desses derrubava a rodada; com os dados de hoje não muda nada (ensaio).
- Edge: corpo que não é objeto JSON e modo desconhecido passam a dar **400** (a v17 rodava o cron). Erro de RPC na
  rodada do cron (inclusive da claim) e desfazer que falhou dão 500; a v17 dava 502 para erro da claim.
- O cron do resumo entrou por migração (`alertas_02b_cron_resumo`), espelhada como trecho 2 do mesmo `.sql`. Os
  ajustes da review entraram por mais duas (`alertas_02c_resumo_sem_vigia` e `alertas_02d_review_ajustes`),
  trechos 3 e 4, ambas patches âncora-aborta sobre o corpo vivo, sem `DROP`.

## Pendências

- **Primeira mensagem real no formato novo:** nenhuma transição aconteceu durante a observação. As próximas previstas:
  o resumo das **12:05 UTC de hoje** (cron 80; com os dados das 06:43, 1 alerta, o `cold_call_enrich:pendente_48h`,
  mais as 2 linhas de fonte) e o fechamento de `cold_call_enrich:pendente_48h` quando o pedido de 30/10 13:17 passar
  de 7 dias (~13:30 UTC), que deve sair **⚪ Encerrado — "Encerrado sem solução: …"**. Conferir no canal e em
  `ob_alert_log.motivo`.
- **Histerese do detector (requisito de entrada da 3.0):** a A1 resolveu a repetição da mensagem (uma oscilação
  `warn → error → warn → error` dá um "Piorou"). A banda de histerese do próprio detector, para o nível não oscilar
  em volta do limiar, fica para a 3.0, que traz os limites de atenção e ação do bounce.
- Fonte `email`: o `ob_alert_reconcile_v2` tem a linha marcada `[fonte email]` para a 3.0 trocar pelo detector.
- **Limpeza do estado do vigia e do warm-up — a ordem importa (review B5):** na mesma migração, **primeiro**
  `select cron.unschedule(51);` (vigia, 3.0) ou `cron.unschedule(37)` (warm-up, 6.0), **depois**
  `select * from ob_alert_reconcile_v2('ob_bounce_watch')` (ou `('warmup')`), que fecha tudo com `notify=false`. Na
  ordem contrária, o vigia usa `last_seen_at` como trava de repetição e reposta todas as campanhas acima de 2% no
  minuto seguinte. Está no runbook (*Aposentar o vigia antigo*).
- **Texto do detalhe do cold call (review B7, fora do escopo da 2.0):** o detalhe vem de
  `ob_cold_call_enrich_alerts` e cita webhook e "consulta de acompanhamento 011", contra a regra de UX do PRD; o
  resumo diário passa a repeti-lo todo dia. Fica para a tarefa que reescrever os textos do detector.
- **`desde` semeado do status visto (review B6, nota para a 5.0):** foi semeado com `coalesce(updated_at, created_at)`,
  e nenhum gatilho mantém `ob_campaigns.updated_at`. Para campanha que mudou de status pouco antes de 06/11 04:28, o
  `desde` pode ser anterior ao real; a 5.0 deve tratá-lo como limite inferior. Nota no runbook. A melhoria opcional
  (`greatest(...)` na mudança de status) não foi feita: muda a função que a rodada viva chama, sem ganho para o que
  já está registrado.
- Rollback depois da 5.0: a v17 não atualiza `ob_campaign_status_visto`; está no runbook.
- **Rodada das 07:15 com 500 (deadlock), causada pelo teste:** a rodada de mutantes da suíte (iniciada ~07:10,
  chegou ao banco ~07:14:30) cruzou a rodada das 07:15 do cron 38. A suíte grava a linha `engine` de
  `ob_alert_fonte_rodada` (seção G) antes de chamar `ob_campaign_status_visto_atualizar()` (seção V); a rodada faz o
  contrário (status visto primeiro, rodada boa no fim). Às 07:15:05 o Postgres derrubou a rodada (`deadlock
  detected` na fonte `engine`); a `email` e o disparo único seguiram `ok` (o isolamento das fontes funcionou). A transação da rodada voltou inteira e a seguinte reavalia; nada se perdeu. Regra para a 3.0 em
  diante: suíte e mutantes deste pacote só entre rodadas, terminando antes de :00/:15/:30/:45.

## Testes da tarefa

- [x] Testes unitários:
  - `ob_alert_motivo`, uma asserção por linha da tabela de classes; — 46 asserções (M01–M16 campanha, S01–S09
    remetente, C01–C04 cold call, D01–D05 demais e aposentadas, W01–W04, L01–L04 e E01–E04 das famílias que só
    fecham 🟢 com prova), dentro da suíte de integração abaixo. Dependem de dado real lido sem tocar: S06/S07 (o
    remetente de e-mail não tem fixture, porque inserir em `email_senders` dispara `warmup_sync_pool`, que regrava as
    caixas reais do warm-up), C01 (o esperado é calculado pelos dois recortes dos pedidos reais pendentes; C02–C04
    usam fixtures, review B2) e W01/W03/E01/E03 (o último evento real, lido).
  - harness da edge (`engajamento/ob-engine-alert.unit.test.mjs` estendido ou cópia em `motor/`), cobrindo
    escalada, fechamento 🟢/⚪, resumo, falha isolada, desfazer de escalada e disparo único com dois prefixos. —
    cópia em `motor/edge-functions/ob-engine-alert/index.unit.test.mjs`, rodando o `index.ts` da v18: **51/51**
    depois da review (eram 50; o desfazer passou a ser a RPC `ob_alert_desfazer`, e entrou o C16b). O da
    `engajamento/` segue testando a v17, que é o rollback. `index.mutantes.mjs`: **18/18** mutantes mortos, M0 51/51.
- [x] Testes de integração: suíte `motor/alertas_02_reconcile_v2.test.sql`, com abrir, escalar, descer e fechar
  por cada motivo; status visto mudando; fonte aposentada fechando sem `notify`; e claim e unclaim idempotentes. —
  **101/101** sobre os bytes do arquivo (md5 `50c1bc2aa7e29ffc0315760eec116dee`, 48.939 bytes, LF — o `execute` do
  texto guardado numa variável, com o md5 dela devolvido junto do placar), ~2,1 s, zero resíduo (tudo termina em
  `raise`). A 1ª rodada (04:36, md5 `ac3eb3e3…`) já dava 101/101; o mutante G3 mostrou que a ordem da G02 também era a
  alfabética, e a fixture mudou para as duas ordens diferirem. Mutantes `alertas_02_reconcile_v2.mutantes.sql`
  (montados pelo `.py`): **35/35** mortos, cada um pela asserção esperada além da P01; M0 = a suíte sem mutação,
  101/101 (log do Postgres, 06/11 04:57:02 UTC, `vivos=0`; o cliente do MCP desistiu de esperar, o banco terminou).
  **Depois da review:** **127/127** sobre os bytes do arquivo (md5 `935ed682006a8d1576b6cac21801fbc1`, 65.412 bytes,
  LF) e **54/54** mutantes mortos (`vivos=0`, M0 127/127; log do Postgres às 07:37:59 UTC). A rodada anterior
  (07:16:42, suíte `ecda6443…`) deixou o O3 vivo: a O09 usava a reclamação de spam, que desde a B8 tem 7 dias fixos;
  passou a usar uma linha do ciclo de vida de 1 h.
- [~] Testes E2E: `{test:true}` e uma rodada real observada no canal com o formato novo. — `{test:true}` às 04:46:48
  (200, Discord 204) e as rodadas reais da v18 com 200 (tabela abaixo). **Nenhuma delas teve transição**, então
  ainda não saiu mensagem real no formato novo. Previstas: o **resumo das 12:05 UTC de hoje** (cron 80) e o
  fechamento ⚪ "Encerrado sem solução" de `cold_call_enrich:pendente_48h` na rodada das **~13:30 UTC**. Prévia do
  resumo com as linhas reais, sem enviar, conferida (06:43:51: 1 alerta + 2 linhas de fonte, nenhum item do vigia).

## Observação em produção (06/11/2026, UTC)

A numeração da plataforma é sequencial: **18** = v18, **19** = a v17 de volta (teste de rollback), **20** = v18 de novo.
Cada publicação foi baixada pela CLI e comparada por md5 com o arquivo.

| Hora | O quê | Resultado |
|---|---|---|
| 04:28 | migração `alertas_02_reconcile_v2` (`20261106042832`) | `statements[1]` md5 `e21f34fa…` = trecho 1 do espelho; 11 `prosrc` = espelho |
| 04:39 | ensaio v1 × v2 no mesmo snapshot | 0 × 0 transições, estado igual |
| 04:45 | rodada do cron 38, ainda na v17 | 200, 0 transições |
| 04:46 | publicação da v18 (plataforma 18) | md5 `49607951…` = espelho |
| 04:46:48 | `{test:true}` (uma vez) | 200, `posted:true`, Discord 204 |
| 05:00 | 1ª rodada da v18 | 200; `fontes.engine.ok` e `fontes.email.ok`; 0 transições; rodada boa engine 05:00:01 e email 05:00:03; status visto atualizado; RPC engine 1.993 ms, email 6 ms, claim 2 ms |
| 05:02 | rollback: a v17 de volta (plataforma 19) | md5 `90f1e08d…` = `index.v17.ts`; estado antes: md5 `07980618…`, 14 linhas |
| 05:15 | rodada na v17 | 200, resposta no formato da v17 (`lifecycle`), 0 transições; estado **igual** (`07980618…`, 14); `ob_alert_fonte_rodada` parada em 05:00, como esperado |
| 05:17 | v18 de novo (plataforma 20) | md5 `49607951…` = espelho |
| 05:17 | migração `alertas_02b_cron_resumo` (`20261106051732`) | cron **jobid 80** `ob_alert_digest`, `0 12 * * 1-5`, `postgres`, segredo lido do Vault na hora; `statements[1]` md5 `9b631397…` = trecho 2 do espelho |
| 05:30 | rodada 1 depois da volta | 200, as duas fontes `ok`, 0 transições; edge 11,9 s (engine ~10 s no pico) |
| 05:45 | rodada 2 | 200, as duas fontes `ok`, 0 transições; edge 16,8 s |
| 06:00 | rodada 3 | 200, as duas fontes `ok`, 0 transições; o pg_net só despachou às 06:00:42 (seis chamadas de cron na fila das 06:00, drenadas em dois lotes) e gravou a resposta quando o lote terminou; edge 5,9 s |
| 06:15 | rodada 4 | 200, as duas fontes `ok`, 0 transições |

| 06:43:33 | migração `alertas_02c_resumo_sem_vigia` (`20261106064333`, review M1) | `ob_alert_digest` `6fd98711…` → `d4773d05…`; às 06:43:51 `ob_alert_digest(3)` = 1 alerta + 2 linhas de fonte, **0 itens `bounce_watch:*`**; trecho 3 do espelho = `statements` (`ecddb85a…`) |
| 06:50:03 | migração `alertas_02d_review_ajustes` (`20261106065003`) | `nivel_avisado`, `antes`, `discord_recusou_em`, `ob_alert_desfazer` e os patches de `ob_alert_motivo`, `_aplicar` e da claim; cron 80 → `5 12 * * 1-5`, ativo, comando igual (`696ff94d…`); trecho 4 = `statements` (`e905a885…`) |
| 06:50:27 | ensaio v1 × v2 depois do patch (mesmo snapshot) | 0 × 0 transições, estado igual |
| 07:00 | rodada (plataforma 20) | 200, as duas fontes `ok`, 0 transições |
| 07:15 | rodada (plataforma 20) | **500**: `deadlock detected` na fonte `engine`, causado pela rodada de mutantes que cruzou o minuto (ver "Pendências"); `email` e disparo único `ok`; nada perdido |
| 07:22 | publicação da v18 ajustada (plataforma 21) | md5 `a58df8a7…` = espelho (baixada pela CLI) |
| 07:28 | estado antes das rodadas da plataforma 21 | 14 linhas, md5 `c67b202a…` (fórmula com `nivel_avisado`) |
| 07:30 | rodada 1 da plataforma 21 | 200, as duas fontes `ok`, 0 transições, disparo único `ok`; estado `c67b202a…` (14), 0 linhas `engine`/`email` no log |
| 07:45 | rodada 2 da plataforma 21 | 200, as duas fontes `ok`, 0 transições, disparo único `ok`; estado `c67b202a…` (14), 0 linhas `engine`/`email` no log |

Nas seis rodadas da manhã (2 antes, 4 depois da volta da v18): nenhuma linha `engine`/`email` em `ob_alert_log` desde
a migração e o estado com o mesmo md5 do começo (`07980618…`): **zero transição espúria**. Tempo da edge na v17 no
mesmo horário: 9,2 s (04:45) e 10,6 s (05:15); o detector domina, e a v18 fica na mesma faixa. Depois dos ajustes da
review, as rodadas da plataforma 21 seguem sem transição e sem mudança de estado (`c67b202a…`).

## Arquivos relevantes

- `fase2/ob_alert_reconcile_unified.sql`, `engajamento/012_ob_eng_alerts.sql`,
  `engajamento/ob-engine-alert.unit.test.mjs`, `fase2/ob_engine_alert_reconcile_statement_timeout.sql`
- novos: `motor/alertas_02_reconcile_v2.sql`, `.test.sql`, `motor/edge-functions/ob-engine-alert/index.ts`
- `fase2/ALERTAS-MOTOR-RUNBOOK.md`
- criados nesta tarefa:
  - `motor/alertas_02_reconcile_v2.sql` (espelho das 4 migrações, md5 `466acf39…`), `.test.sql` (127, `935ed682…`),
    `.mutantes.sql` (`66fe7288…`) + `.mutantes.py` (54), `.patches.py` (gera os patches âncora-aborta e confere os
    corpos);
  - `motor/edge-functions/ob-engine-alert/index.ts` (v18 publicada, plataforma 21, `a58df8a7…`), `index.v17.ts`
    (rollback, `90f1e08d…`), `index.unit.test.mjs` (51), `index.mutantes.mjs` (18).
- alterados: `fase2/ALERTAS-MOTOR-RUNBOOK.md`, `techspec.md` (tabela de classes, review M3), `tasks.md`,
  `v2/implementacoes/INDEX.md`, este arquivo.
