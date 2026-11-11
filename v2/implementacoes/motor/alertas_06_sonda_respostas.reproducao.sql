-- =============================================================================
-- alertas_06 · REPRODUÇÃO DE 60 DIAS da sonda de respostas (tarefa 6.1), só leitura
--
-- Grade horas sem resposta (12, 16, 18, 20, 24, 30) × envios mínimos nas 48 h anteriores (0 … 1.200), a cada 15 min
-- de now() − 60 dias até agora, com a faixa da techspec (dia útil UTC, 14h00–23h59 UTC). Episódio = a última
-- resposta antes do ponto (lr): todo ponto com o mesmo lr e silêncio ≥ H é o mesmo silêncio, então uma abertura por
-- episódio que tenha algum ponto na faixa e com volume (a retenção mantém aberto até a próxima resposta).
-- 1ª versão: "resposta" = email_events 'email.received' e envios = email_events 'email.sent'. Rodada em 06/11 20:4x
-- UTC: 1 abertura (lr = 07/10 16:41) para H de 12 a 24 com qualquer mínimo; 0 com H = 30. ⚠️ Review A1: essa abertura
-- NÃO era o recebimento — o email_events é de um alimentador externo (axios, rpc ingest_email_event_v1), que parou em
-- 08/10 com os nossos canos em dia. Desde a alertas_06b a sonda lê messages_received (canal e-mail, reply_at) e
-- email_outbox.sent_at: para reproduzir a versão viva, trocar a CTE rec por
--   select reply_at ts from messages_received, par where channel = 'email' and reply_at > par.ini - interval '5 days'
-- e a sb por email_outbox.sent_at. Com as fontes próprias: 0 aberturas para H 12/16/24 × 400/1.000/1.200 (6_task.md).
-- =============================================================================
with par as (select date_trunc('hour', now() - interval '60 days') ini, date_trunc('hour', now()) fim),
pts as (select t from par, generate_series(par.ini, par.fim, interval '15 min') t),
rec as (select created_at ts from email_events, par where event_type='email.received' and created_at > par.ini - interval '3 days'),
p as (select t, (select max(ts) from rec where ts < t) lr from pts),
g as (select gb from par, generate_series(par.ini - interval '5 days', par.fim, interval '15 min') gb),
sb as (select date_bin('15 min', created_at, '2000-01-01'::timestamptz) b, count(*) n
         from email_events, par where event_type='email.sent' and created_at >= par.ini - interval '5 days' group by 1),
cum as (select g.gb, coalesce(sum(sb.n) over (order by g.gb rows between unbounded preceding and 1 preceding),0) c
          from g left join sb on sb.b = g.gb),
grid as (select h, n from unnest(array[12,16,18,20,24,30]) h cross join unnest(array[0,200,400,600,800,1000,1200]) n),
ev as (
  select grid.h, grid.n, p.t, p.lr
    from p cross join grid
    join cum c1 on c1.gb = p.t - make_interval(hours => grid.h)
    join cum c0 on c0.gb = p.t - make_interval(hours => grid.h + 48)
   where extract(isodow from p.t) between 1 and 5
     and extract(hour from p.t) between 14 and 23
     and p.t - p.lr >= make_interval(hours => grid.h)
     and c1.c - c0.c >= grid.n)
select h, n, count(distinct lr) aberturas, count(distinct lr) filter (where lr >= '2026-09-29') pos_warmup,
       string_agg(distinct to_char(lr,'MM-DD HH24:MI'), ' ') eps
  from grid left join ev using (h, n) group by h, n order by h, n;
