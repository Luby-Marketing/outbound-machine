# Contexto e decisões — alertas acionáveis

Revisão de 05/11/2026 sobre o banco `pbvjsixlqnuzcnqahbxu`, só leitura, mais as decisões da Karime no mesmo dia.
Partiu de uma revisão externa (`revisao-alertas-motor-outbound.md`, fora do repo). Aqui fica o que foi
conferido, o que estava errado nela e o que ela não viu.

## Já feito em 05/11 (fora deste pacote)

| O quê | Como | Prova |
|---|---|---|
| Detector parava por tempo | `alter function ob_engine_alert_reconcile() set statement_timeout='30s'` (`fase2/ob_engine_alert_reconcile_statement_timeout.sql`) | rodadas de 22:00, 22:15 e 22:30 UTC com 200; `pg_stat_statements` registrou chamadas de 10,0 s e 10,6 s concluídas (antes, máximo 7.991 ms) |
| Fila do Daniel | campanha `84d37f54…` arquivada; 1.335 matrículas `expired` com `error_reason='removido_manual_2026-11-05 (era active\|waiting): …'` | `sender_stuck:linkedin:PbiKL…` recuperou às 22:15 |
| Auto Lenders | 2 matrículas `expired`, mesmo padrão de motivo | `campaign_stale:1ab2e8c0…` e `sender_stuck:email:marine…` recuperaram às 22:15 |
| Cron 67 `ob_reativar_sem_porte_segunda` | `cron.unschedule` | rodaria de novo em 05/10/2027 e reativaria a Sem Porte |

## Decisões de 05/11

| Tema | Decisão |
|---|---|
| Bounce da conta (Resend) | avisar em 3% (amarelo) e 3,5% (vermelho), janela de 7 dias; não pausar nada |
| O que conta como bounce | **inválido** (hard + domínio morto) separado de **bloqueio** do destinatário |
| Limites por campanha | inválido 2%/3%, bloqueio 1%/2%, 7 dias, mínimo de 200 envios na janela |
| Trava automática | **só avisar, nunca pausar** — as 4 travas saem |
| Domínio morto | suprimir o **domínio inteiro na 1ª ocorrência** (com as exceções do RF-13) |
| Canal | o vigia e o motor postam no **mesmo canal**; centralizar no pipeline do motor |
| Resumo diário | 9h de Brasília, dias úteis, alertas abertos há mais de 3 dias |
| Extras | supressão de domínio morto, resumo diário, sonda de respostas de e-mail, aviso de reclamação de spam |
| Campanhas de 7 dias | **ficam como estão** — o alerta é que tem de saber que o motor não envia no fim de semana |

## Diagnóstico (números de 05/11)

**Volume no canal, 30 dias:** cerca de 630 mensagens (≈21/dia): `bounce_watch` 417, `campaign_stale` 133,
`campaign_starved` 74, `cold_call_enrich` 5, `sender_stuck` 2.

**Detector do motor:** edge `ob-engine-alert` com 500 (`canceling statement due to statement timeout`). Falhas
por dia: 08/10 21% · 15/10 50% · 22/10 87% · 29/10 55% · 02/11 69% · 05/11 87%. O detector leva 1,6 s com o
banco calmo e ~8 s no horário do cron. Por ramo, com o banco calmo, os mais caros são `sender_stuck` (513 ms), o
ramo 19 de cold call (358 ms), `li_account_down` (227 ms) e `eng_account_down` (219 ms).

**Bounce da conta (eventos do Resend em `email_events`), por semana:** 07/09 2,64% · 14/09 1,63% · 21/09 1,63% ·
28/09 2,81% · 05/10 2,63% · 12/10 1,82% · **19/10 4,03%** · 26/10 3,17% · 02/11 2,58%. Limite do Resend: 4% da
conta, com risco de pausa de envio (docs do Resend, *account quotas and limits*).

**Tipos de bounce, 30 dias** (`payload.data.bounce.diagnosticCode`):

| Categoria | Qtde | Exemplos de diagnóstico |
|---|---|---|
| endereço inexistente (Permanent) | 188 | `5.1.1 does not exist`, `RecipientNotFound`, `Access denied` |
| domínio morto ou inalcançável (Transient) | 315 | `Message expired… 840 minutes` + `Unable to lookup DNS` / `Failed to establish connection` / `cannot connect` |
| bloqueio do destinatário (Transient) | 175 | Mimecast *Blocked Senders*, *policy that prohibited*, `TRANSPORT.RULES.RejectMessage`, `5.7.x`, `ContentRejected` |
| caixa cheia | 3 | `MailboxFull` |
| outros | 34 | sem diagnóstico, *hop count exceeded* |

O vigia (`ob_bounce_watch`) e as travas somam tudo. `ob_stop_on_bounce` só suprime `hard`: 107 endereços deram
bounce em 2 ou mais campanhas, 106 deles só com soft. Há também 2.177 `email.delivery_delayed` em 30 dias (8,6%
dos envios) e 143 `email.suppressed` no total.

**Por campanha, 7 dias:** ICP B 3,98% no total, mas só 0,37% hard; na nova classificação, inválido 2,6% e
bloqueio 1,2%. Sem Porte 2,89% no total, 0,36% hard; inválido ≈2,1% e bloqueio 0,7%.

**Travas:** pausaram 8 vezes (Wagner Signals NSM 5×, Talent Pool US email 3×) e **nenhuma chegou ao Discord**: só
gravam em `ob_alert_log`, e nada posta essa linha. As crons 48 e 52 vigiam campanhas pausadas; a 49 vigia uma
campanha sem matrícula viva desde 20/10. Três fórmulas de taxa diferentes: `ob_campaign_metrics` (guard),
`email_outbox` desde uma data (guard_since) e `email_outbox` por remetente (watch).

**Calendário:** `ob_tick_email` (`*/2 * * * 1-5`) e `ob_tick_linkedin` (`1-59/2 * * * 1-5`) rodam em UTC. Sábado
e domingo em `active_days` não têm efeito. Segunda 00h UTC é domingo 19h–20h em Nova York: a Sem Porte (janela
7–22) mandou 418 e-mails no domingo entre 19h e 22h (NY) em 3 semanas.

**`campaign_stale` (condição 8):** 44 de 65 aberturas no sábado; 39 das 44 recuperações de segunda vieram de envio
novo. Abriu para a Talent Pool US (email) com os 195 leads esperando o passo `end`. **Não usar `overdue_15m > 0`
como guarda** (proposta da revisão externa): no caso de laço de reagendamento (Auto Lenders, sem evento desde
25/08), a fila nunca fica vencida, e essa condição era a única cobertura (limitação M3 do runbook).

**`campaign_starved` (condição 14):** nas campanhas de 7 dias abre sábado e domingo às 10h BRT e "recupera" às
19h (fim da janela de NY) ou às 23h (Sem Porte). Na Partner Network abria às 10:00, quando a janela abria, e
recuperava às 10:15. Reativar a TP email em 15/10 abriu `starved` e `stale` no mesmo minuto.

**`sender_stuck` (condição 5):** `ob_sender_health.inactive_with_queue` conta matrículas de qualquer campanha,
inclusive pausada. As 1.335 do Daniel eram todas de campanha pausada.

**`cold_call_enrich:pendente_48h`:** pedidos entre 48 h e 7 dias. Quando o pedido passa de 7 dias, a condição
some e posta "Recuperado" sem o telefone ter chegado.

**Warm-up:** último envio em 28/09. `webhook_silent:email_inbound` e `resend_down` não têm mais o que medir; o
cron `warmup_health_alert` (37) roda 5×/dia útil à toa. Respostas reais (`email.received`): 241 em 30 dias,
≈11 por dia útil, ≈1% dos envios.

**Reclamações:** 2 `email.complained` (última em 20/08). `ob_stop_on_complaint` já suprime quem reclama.

**Severidade:** o detector usa `error`/`warn`, o vigia `warning` (embed vermelho), a trava `critical`. A edge
pinta de vermelho só `error`; o resto sai amarelo.

## Referências externas

- Resend, limites da conta: bounce abaixo de 4%, com pausa possível acima —
  <https://www.resend.com/docs/knowledge-base/account-quotas-and-limits.md>
- Guias de cold e-mail: hard bounce abaixo de ~2%; DNS failure é soft, com tratamento como inválido após
  repetição — <https://debounce.io/blog/hard-bounces-versus-soft-bounces>,
  <https://firstsales.io/blog/cold-email-bounce-rate>
- Google/Yahoo: o limite publicado é de reclamação de spam (0,3%, alvo 0,1%), não de bounce —
  <https://help.close.com/docs/requirements-for-bulk-email-senders>
