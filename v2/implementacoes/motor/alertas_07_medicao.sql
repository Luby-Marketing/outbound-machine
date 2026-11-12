-- =============================================================================
-- alertas_07 · CONSULTAS DE MEDIÇÃO (só leitura) — tarefa 7.0 de prd-alertas-acionaveis
--
-- As cinco réguas dos objetivos do PRD para a observação de 2 semanas: **09/11 a 20/11/2026** (duas semanas úteis
-- inteiras, segunda a sexta; janela [2026-11-09 00:00, 2026-11-21 00:00) UTC). O fim de semana 07–08/11 fica fora de
-- propósito: ele é a observação da 5.0 (calendário), e começar numa segunda deixa o divisor da M1 igual a 10 dias úteis.
-- Cada consulta é independente e começa por um CTE `p` com a janela [ini, fim) em UTC: troque as duas datas para medir
-- outro período (o divisor conta só os dias úteis já começados). Dia útil = segunda a sexta em UTC (os dias em que os
-- ticks rodam, `1-5` no cron). Nenhum dado de lead sai: chaves, famílias, contagens e domínios.
-- Cópia no runbook (`fase2/ALERTAS-MOTOR-RUNBOOK.md`, *Medição dos objetivos*).
-- =============================================================================

-- M1 · Mensagens no canal por dia (meta: média ≤ 4 por dia útil, CONTANDO o resumo diário, como a reprodução da 7.0).
--   = transições postadas das fontes do reconcile (open / escalate / recover; desde a edge v19, 06/11 12:13 UTC,
--     `posted_at` é o registro positivo do que o Discord aceitou)
--   + disparo único postado (reclamação de spam e ciclo de vida do engajamento)
--   + 1 resumo diário por dia útil em que ele tinha o que listar às 12:05 UTC: algum alerta notificável das fontes
--     engine/email aberto há mais de 3 dias (a mesma reconstrução da M3). O resumo não grava linha no ob_alert_log; a
--     prova de que postou é a resposta da edge às 12:05 (`posted:true`, só 6 h no pg_net; ver M3). Ele também posta,
--     sem alerta, quando uma fonte passa de 1 h sem rodada boa: isso aparece na M5 e conta à mão.
--   Devolve as duas médias: com o resumo (a régua da meta) e sem ele (a proposta P3 do qa_report, decisão da Karime).
with p as (select timestamptz '2026-11-09 00:00Z' as ini, timestamptz '2026-11-21 00:00Z' as fim),
ab as (
  select l.alert_key, l.ts as aberto,
         (select min(r.ts) from ob_alert_log r
           where r.alert_key = l.alert_key and r.source = l.source and r.transition = 'recover' and r.ts > l.ts) as fechado
    from ob_alert_log l
   where l.transition = 'open' and l.source in ('engine', 'email') and l.discord_recusou_em is null
     and split_part(l.alert_key, ':', 1) not in ('send_error', 'email_bounce')
), d as (
  select g::date as dia, g + interval '12 hours 5 minutes' as t
    from p, generate_series(p.ini, p.fim - interval '1 day', interval '1 day') g
   where extract(isodow from g) between 1 and 5 and g <= now()
), m as (
  select (l.ts at time zone 'UTC')::date as dia, split_part(l.alert_key, ':', 1) as familia, l.transition
    from ob_alert_log l, p
   where l.ts >= p.ini and l.ts < p.fim
     and l.posted_at is not null
     and ((l.source in ('engine', 'email') and l.transition in ('open', 'escalate', 'recover'))
          or (l.transition = 'fired' and split_part(l.alert_key, ':', 1) in ('spam_complaint', 'eng_lifecycle')))
  union all
  select d.dia, 'resumo_diario', 'digest'
    from d
   where d.t <= now()
     and exists (select 1 from ab where ab.aberto < d.t - interval '3 days' and coalesce(ab.fechado, 'infinity') > d.t)
)
select dia, extract(isodow from dia) between 1 and 5 as dia_util, familia, transition, count(*) as mensagens
  from m group by 1, 2, 3, 4 order by 1, 3, 4;
-- total e as duas médias por dia útil (os fins de semana entram no total e não no divisor)
with p as (select timestamptz '2026-11-09 00:00Z' as ini, timestamptz '2026-11-21 00:00Z' as fim),
ab as (
  select l.alert_key, l.ts as aberto,
         (select min(r.ts) from ob_alert_log r
           where r.alert_key = l.alert_key and r.source = l.source and r.transition = 'recover' and r.ts > l.ts) as fechado
    from ob_alert_log l
   where l.transition = 'open' and l.source in ('engine', 'email') and l.discord_recusou_em is null
     and split_part(l.alert_key, ':', 1) not in ('send_error', 'email_bounce')
), d as (
  select g + interval '12 hours 5 minutes' as t
    from p, generate_series(p.ini, p.fim - interval '1 day', interval '1 day') g
   where extract(isodow from g) between 1 and 5 and g <= now()
), x as (
  select (select count(*) from ob_alert_log l, p
           where l.ts >= p.ini and l.ts < p.fim and l.posted_at is not null
             and ((l.source in ('engine', 'email') and l.transition in ('open', 'escalate', 'recover'))
                  or (l.transition = 'fired' and split_part(l.alert_key, ':', 1) in ('spam_complaint', 'eng_lifecycle'))))
           as transicoes,
         (select count(*) from d
           where d.t <= now()
             and exists (select 1 from ab where ab.aberto < d.t - interval '3 days' and coalesce(ab.fechado, 'infinity') > d.t))
           as resumos,
         (select count(*) from d) as dias_uteis
)
select transicoes + resumos as mensagens, transicoes as mensagens_sem_resumo, resumos, dias_uteis,
       round((transicoes + resumos)::numeric / nullif(dias_uteis, 0), 2) as por_dia_util,
       round(transicoes::numeric / nullif(dias_uteis, 0), 2) as por_dia_util_sem_resumo
  from x;

-- M2 · Fechamentos com motivo (meta: 100%) e nenhum 🟢 que seja só janela, pausa, prazo ou fim de cadência.
--   `suspeitos` = 🟢 cujo texto fala de janela, pausa, arquivamento, encerramento, prazo ou envios insuficientes:
--   tem de dar 0 (esses casos são ⚪ por regra do ob_alert_motivo). Ler os 🟢 da janela um a um na 2ª consulta.
--   "passou de 7 dias" (o prazo vencido do cold call), nunca "7 dias" solto: o 🟢 legítimo de bounce diz "A taxa voltou
--   para X% em 7 dias …" e não pode cair aqui (review MA1 da 7.0; teste no qa_report, seção 4).
with p as (select timestamptz '2026-11-09 00:00Z' as ini, timestamptz '2026-11-21 00:00Z' as fim)
select count(*) as fechamentos,
       count(*) filter (where l.motivo_classe in ('resolvido', 'encerrado') and nullif(btrim(l.motivo), '') is not null) as com_motivo,
       round(100.0 * count(*) filter (where l.motivo_classe in ('resolvido', 'encerrado') and nullif(btrim(l.motivo), '') is not null)
             / nullif(count(*), 0), 1) as pct_com_motivo,
       count(*) filter (where l.motivo_classe = 'resolvido') as resolvidos,
       count(*) filter (where l.motivo_classe = 'resolvido'
                          and l.motivo ~* '(janela|pausad|arquivad|encerrad|prazo|passou de 7 dias|menos de 200|cadência terminou|sem envio pendente)') as suspeitos
  from ob_alert_log l, p
 where l.ts >= p.ini and l.ts < p.fim and l.transition = 'recover' and l.source in ('engine', 'email');
with p as (select timestamptz '2026-11-09 00:00Z' as ini, timestamptz '2026-11-21 00:00Z' as fim)
select l.ts, l.alert_key, l.motivo_classe, left(l.motivo, 200) as motivo
  from ob_alert_log l, p
 where l.ts >= p.ini and l.ts < p.fim and l.transition = 'recover' and l.source in ('engine', 'email')
 order by l.ts;

-- M3 · Alertas abertos há mais de 3 dias que deviam estar no resumo de cada dia útil (meta: 0 fora do resumo).
--   Reconstrói, para as 12:05 UTC de cada dia útil, os alertas notificáveis das fontes engine/email abertos há
--   mais de 3 dias (abertura no ob_alert_log até o fechamento seguinte da mesma chave). `deviam_aparecer` > 0 =
--   o resumo tinha de postar naquele dia. A prova de que postou e listou todos é a resposta da edge às 12:05
--   (`alertas`, `listados`, `cortados`, `posted`), que o pg_net guarda só 6 h: rodar a 2ª consulta entre 12:10 e
--   18:00 UTC do mesmo dia útil, e o status 200 pelo `query_logs` (`function_edge_logs`, 24 h). Fora do resumo =
--   `deviam_aparecer − listados` (ou todos, se a resposta não for 200 com `posted:true`).
--   Famílias que só registram (notify=false no detector: send_error, email_bounce) ficam de fora, como no resumo.
with p as (select timestamptz '2026-11-09 00:00Z' as ini, timestamptz '2026-11-21 00:00Z' as fim),
ab as (
  select l.alert_key, l.ts as aberto,
         (select min(r.ts) from ob_alert_log r
           where r.alert_key = l.alert_key and r.source = l.source and r.transition = 'recover' and r.ts > l.ts) as fechado
    from ob_alert_log l
   where l.transition = 'open' and l.source in ('engine', 'email') and l.discord_recusou_em is null
     and split_part(l.alert_key, ':', 1) not in ('send_error', 'email_bounce')
), d as (
  select g::date as dia, g + interval '12 hours 5 minutes' as t
    from p, generate_series(p.ini, p.fim - interval '1 day', interval '1 day') g
   where extract(isodow from g) between 1 and 5 and g + interval '12 hours 5 minutes' <= now()
)
select d.dia,
       count(ab.alert_key) filter (where ab.aberto < d.t - interval '3 days' and coalesce(ab.fechado, 'infinity') > d.t) as deviam_aparecer,
       string_agg(ab.alert_key, ' · ' order by ab.aberto)
         filter (where ab.aberto < d.t - interval '3 days' and coalesce(ab.fechado, 'infinity') > d.t) as chaves
  from d left join ab on true
 group by d.dia order by d.dia;
-- a resposta do resumo de hoje (só nas 6 h que o pg_net guarda)
select created, status_code, content::jsonb ->> 'alertas' as alertas, content::jsonb ->> 'listados' as listados,
       content::jsonb ->> 'cortados' as cortados, content::jsonb ->> 'posted' as postado
  from net._http_response where content like '%"mode":"digest"%' order by created desc limit 5;

-- M4 · Envios para domínio já suprimido como morto (meta: 0).
--   Envio real (email_outbox.sent_at) cujo domínio do destinatário tinha supressão de domínio ANTES do envio.
--   Devolve só contagens e o domínio (nunca o endereço).
with p as (select timestamptz '2026-11-09 00:00Z' as ini, timestamptz '2026-11-21 00:00Z' as fim)
select s.value as dominio, s.origem, s.created_at as suprimido_em, count(*) as envios_depois, max(o.sent_at) as ultimo_envio
  from email_outbox o
  join ob_suppression s on s.type = 'domain' and s.value = lower(split_part(o.lead_email, '@', 2)) and s.created_at < o.sent_at
  , p
 where o.sent_at >= p.ini and o.sent_at < p.fim
 group by 1, 2, 3 order by 4 desc;

-- M5 · Rodadas com sucesso por fonte (meta: ≥ 99%).
--   (a) Rodadas esperadas = execuções do cron 38 (`cron.job_run_details`, que marca `succeeded` só por enfileirar).
--   (b) Rodadas boas = respostas 200 da edge às chamadas do cron (a edge devolve 500 se a RPC de qualquer fonte falha,
--       então 200 ⇒ as duas fontes ok); pelo `query_logs`, uma janela de 24 h por vez:
--         select timestamp, log_attributes['response.status_code'] s from logs
--          where source = 'function_edge_logs' and log_attributes['request.pathname'] = '/functions/v1/ob-engine-alert'
--          order by timestamp;
--       contar só as dos minutos 00/15/30/45 (+ até 3 min de drenagem do pg_net); a das 12:05 é o resumo.
--   (c) Por fonte, nas últimas 6 h (o corpo da resposta):
with p as (select timestamptz '2026-11-09 00:00Z' as ini, timestamptz '2026-11-21 00:00Z' as fim)
select count(*) as rodadas_cron, count(*) filter (where r.status = 'succeeded') as enfileiradas
  from cron.job_run_details r, p
 where r.jobid = 38 and r.start_time >= p.ini and r.start_time < p.fim;
select count(*) as respostas,
       count(*) filter (where content::jsonb #>> '{fontes,engine,ok}' = 'true') as engine_ok,
       count(*) filter (where content::jsonb #>> '{fontes,email,ok}' = 'true') as email_ok
  from net._http_response where content like '%"fontes"%';
