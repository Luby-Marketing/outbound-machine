# Resumo das tarefas de implementação de Alertas acionáveis

Motor `ob_*` — Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`).
Origem: [`prd.md`](./prd.md) · [`techspec.md`](./techspec.md) · [`contexto-e-decisoes.md`](./contexto-e-decisoes.md).
Lista aprovada pela Karime em 05/11/2026.

## Tarefas

- [x] 1.0 Classificação de bounce e base de eventos
- [x] 2.0 Reconcile v2 e edge v18: escalada, fechamento com motivo, disparo único genérico e resumo diário
- [x] 3.0 Fonte `email`: bounce da conta Resend e bounce por categoria; fim do vigia e das travas
- [x] 4.0 Higiene a cada 10 min: supressão de domínio morto e aviso de reclamação de spam — concluída em 06/11: carga da opção A (59 domínios inteiros, 60 endereços, 21 revisados) às 16:22:57 UTC e cron `ob_email_higiene` (jobid 127, `*/10`) no ar desde 16:24
- [ ] 5.0 Calendário de envio e regras de campanha parada — **no ar desde 06/11 19:17 UTC** (migração `alertas_05_calendario_campanha_parada`, detector `640a430e…`; suíte 46/46, mutantes 15/15) e ajustes do review às 20:19 UTC (`alertas_05b_review_ajustes`, detector `4274e8ef…`, ramos 8/14 por tipo de envio; suíte 64/64, mutantes 17/17; reprodução 1,27–1,86 aberturas por dia útil com "uma janela", 1,23–1,55 com "+1 h"); **K1 decidido pela Karime: "uma janela + 1 h", no ar às 20:56 UTC** (`alertas_05c_limite_janela_mais_1h`, `ob_motor_limite_sem_envio` `ee20aee4…`; suíte 65/65; meta ≤ 1 por dia útil não atingida, medição na 7.0); **observação do fim de semana 07–08/11 pendente** (consultas em `5_task.md`)
- [ ] 6.0 Sonda de respostas de e-mail e aposentadoria do warm-up — **no ar — observação pendente**: publicada em 06/11 21:08 UTC (migração `alertas_06_sonda_respostas`; detector `85efb7fe…`, sem os ramos 6 e 9; `email_respostas_mudas` na fonte `email`, 24 h × 400 envios; cron 37 desagendado; suíte 44/44, mutantes 10/10 + 2 de guarda); **ajustes do review às 21:57 UTC** (`alertas_06b_sonda_cano_proprio`: a sonda lê `messages_received` e `email_outbox`, não o `email_events` do alimentador externo; reprodução de 60 dias 0 aberturas; morte do cano 0/745 sem aviso; suíte 48/48, mutantes 3/3 + 1 de guarda); **observação de uma semana real até 13/11** (consultas em `6_task.md`)
- [ ] 7.0 Reprodução, observação de 2 semanas e fechamento — **no ar — observação de 2 semanas pendente** (09/11 a 20/11): fechamento em 06/11 sem mudança em produção — conferência final de md5, migrações, espelhos e crons; reprodução de 30 dias (fonte `email` exata 22 mensagens = 1,00 por dia útil; total com calendário aproximado e resumo 4,68–5,32 por dia útil, **meta ≤ 4 não atingida**, propostas P1–P4 para a Karime); consultas M1–M5 no runbook; suítes 1.0–6.0 rodadas de novo do arquivo; docs (runbook, INDEX, contrato do motor, `CLAUDE.md`). Ver [`qa_report.md`](./qa_report.md)
- [ ] 8.0 Aviso "email_events parado" (decisão K3 da Karime, 09/11) — **no ar desde 09/11 13:50:41 UTC** (migração `alertas_08_email_events_parado` `20261109135041`, `statements[1]` `65902317…` = arquivo; chave `email_events_parado` 🟡 na fonte `email`: 60 min sem evento no `email_events` com ≥ 10 no `outbound_events` resend/e-mail, qualquer dia e hora, retém até voltar; fonte `email` `561c2823…`, motivo `87067e8b…`; reprodução de 60 dias 1 abertura, 08/10 11:15 → 19:45; suíte 38/38 antes e depois, mutantes 14/14 + 3 de guarda; suítes 02/03/04/06 de novo do arquivo, todas totais); **8.0b no ar às 18:49:40 UTC** (decisão K8.1: regra "evento sem par" — 3+ eventos do nosso cano, das últimas 24 h, com mais de 30 min sem o par no `email_events`; migração `alertas_08b_evento_sem_par` `20261109184940`, `statements[1]` `860d1671…`; chave `252f5a92…`, limites `1df3d105…`, motivo `2fd40e72…`; reprodução de 03/06 a 09/11: 3 aberturas, 08/10, 16/10 e 29/10; suíte 36/36, mutantes 14/14 + 3 de guarda, rollback repetível testado); **observação pendente** com a da 7.0 (09/11 a 20/11). Ver [`8_task.md`](./8_task.md)
- [ ] 9.0 Endereço da exceção `entrega_recente` só no 2º bounce (decisão K4 da Karime, 09/11, opção b) — **no ar desde 09/11 20:20:36 UTC** (migração `alertas_09_endereco_2o_bounce` `20261109202036`, `statements[1]` `13f3e947…` = arquivo; `ob_email_endereco_limites` `3e66b532…` (2 envios, 30 dias), `ob_email_endereco_decisao` `d4efedc1…`, rotina `8a16d920…`, cargas `14722782…`/`94458aa8…`; o 1º bounce fica no `email_events` e a rotina o relê); **10 endereços tirados da supressão às 20:24:17 UTC** (`alertas_09b_tirar_supressao_1_bounce` `20261109202417`, `d453af88…`: das 12 da exceção, as de 1 bounce — mt.gov 6, bitsofstock, cerebrae, conceptcompany, tcrest — copiadas para `ob_email_supressao_desfeita` e tiradas; ficam acante.ai e flushingbank.com, 2 bounces em 30 dias); reprodução desde 06/11: 12 → 2 supressões, nada mais muda; suíte 23/23, mutantes 16/16 + 3 de guarda, suíte 04 atualizada (md5s e 7 asserções); do arquivo depois de publicar, 09 23/23 (21:04:58) e 04 59/59 (21:25:26); rollback repetível testado (2× numa transação desfeita) e, depois do review, com o passo que volta o cursor da higiene a 20:19:00 UTC e relê o que a 9.0 julgou no ar (ME1; testado às 21:35 com uma fixture que aguardava e volta suprimida); consulta de quem aguarda o 2º bounce no runbook (ME2) e procedimento LGPD do lote (ME3; prazo do lote: 20/11, K9.5 decidida em 11/11); crons 127 e 38 depois de publicar sem erro nem transição; decisões da Karime: K9.1 (10/11) o 3º e-mail ao mt.gov sai; K9.2–K9.5 (11/11) não rematricular, flushingbank.com suprimido, tcrest.com nada agora, lote apagado em 20/11 se a K4 ficar. Ver [`9_task.md`](./9_task.md)

## Dependências

- **1.0** é a base de 3.0 e 4.0: classificação e eventos com campanha.
- **2.0** precisa estar no ar antes de qualquer fonte nova postar (3.0, 4.0, 6.0) e antes da 5.0, que usa
  `ob_campaign_status_visto`, mantida pelo reconcile v2.
- **3.0** desliga o vigia e as travas **no mesmo passo** em que a fonte nova sobe, para nunca haver duas vozes
  sobre bounce nem um período sem nenhuma.
- **4.0** depende de 1.0 (categoria `invalido_dominio`) e de 2.0 (faixa de disparo único).
- **5.0** e **6.0** alteram o detector do motor (`ob_engine_alerts`). Rodam **uma depois da outra**, nunca juntas:
  o patch de cada uma lê o corpo vivo deixado pela anterior.
- **7.0** depende de todas.
- **8.0** (decisão K3 de 09/11) parte do estado da 06b: muda a fonte `email` e o motivo; não toca o detector do motor.
- **9.0** (decisão K4 de 09/11) parte do estado da 4.0 na higiene (rotina e cargas) e da 8.0b no resto; não toca a fonte `email`, o motivo nem o detector.

**Corte sugerido:** parar depois da **4.0**. Com ela termina a parte de bounce, que gera 417 das ~630 mensagens do
mês.

## Princípios que valem para todas as tarefas

- Tudo via **Supabase MCP** em `pbvjsixlqnuzcnqahbxu`; **ensaio sem gravar antes de mutar produção**.
- Função viva alterada: **patch âncora-aborta** (corpo vivo → md5 conferido → `replace()` só do trecho → `raise`
  se a âncora não bater). Mudou o tipo de retorno: **função nova `_v2`**, sem `DROP` (o `apply_migration` recusa).
  As antigas ficam intactas para o rollback.
- **Espelhar** cada função, migração e edge publicada em `v2/implementacoes/motor/` (SQL) e
  `v2/implementacoes/motor/edge-functions/ob-engine-alert/index.ts` (edge), para o snapshot não mentir.
- **Suítes** no padrão do repo: `do $suite$ … raise exception 'PLACAR …'`, em transação que aborta, com zero
  resíduo. Suíte com `DELETE` não roda pelo `execute_sql` do MCP (ver memória `execute-sql-mcp-recusa-delete`).
- **Mensagens:** pt-BR, sem jargão; nenhuma traz e-mail ou nome de lead; severidade com ícone e palavra (RF-29,
  UX do PRD).
- **Decisões de negócio** param a tarefa e voltam para a Karime: suprimir domínio de gente real (carga inicial
  da 4.0), parar ou reativar matrícula, ativar campanha.
- **Execução:** uma tarefa por vez, cada uma num subagente novo pelo `../../execute_task.md`, depois o
  `task-reviewer`, depois o ajuste dos achados e o andamento (critérios, `Status`, este arquivo, INDEX). Parar no
  corte combinado.
