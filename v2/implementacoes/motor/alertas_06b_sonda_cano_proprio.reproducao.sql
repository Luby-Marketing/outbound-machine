-- =============================================================================
-- alertas_06b · CALIBRAÇÃO e SIMULAÇÃO DE MORTE da sonda com as fontes próprias (review A1/A2 e M1 da 6.0), só leitura
--
-- Fontes: resposta = messages_received (canal e-mail, reply_at = chegada); envio = email_outbox.sent_at.
-- Rodadas em 06/11/2026 ~21:40 UTC. Resultados em motor/tasks/prd-alertas-acionaveis/6_task.md (Ajustes do review).
-- =============================================================================

-- 1) Grade H × mínimo (aberturas em 60 dias, a cada 15 min, dia útil 14h00–23h59 UTC; um episódio por silêncio) e
--    taxa de resposta de 29/09 a 05/11. Resultado: 0 aberturas nos 9 pares; taxa 0,976%.
--    P(0) por janela = exp(−taxa × mínimo × H/48) (pior caso, volume no mínimo).
with par as (select date_trunc('hour', now() - interval '60 days') ini, date_trunc('hour', now()) fim),
pts as (select t from par, generate_series(par.ini, par.fim, interval '15 min') t),
rec as (select reply_at ts from messages_received, par where channel='email' and reply_at > par.ini - interval '5 days'),
p as (select t, (select max(ts) from rec where ts < t) lr from pts),
g as (select gb from par, generate_series(par.ini - interval '5 days', par.fim, interval '15 min') gb),
sb as (select date_bin('15 min', sent_at, '2000-01-01'::timestamptz) b, count(*) n
         from email_outbox, par where sent_at >= par.ini - interval '5 days' group by 1),
cum as (select g.gb, coalesce(sum(sb.n) over (order by g.gb rows between unbounded preceding and 1 preceding),0) c
          from g left join sb on sb.b = g.gb),
grid as (select h, n from unnest(array[12,16,24]) h cross join unnest(array[400,1000,1200]) n),
ev as (
  select grid.h, grid.n, p.t, p.lr
    from p cross join grid
    join cum c1 on c1.gb = p.t - make_interval(hours => grid.h)
    join cum c0 on c0.gb = p.t - make_interval(hours => grid.h + 48)
   where extract(isodow from p.t) between 1 and 5
     and extract(hour from p.t) between 14 and 23
     and p.t - p.lr >= make_interval(hours => grid.h)
     and c1.c - c0.c >= grid.n),
taxa as (select (select count(*) from messages_received where channel='email' and reply_at >= '2026-09-29' and reply_at < '2026-11-06')::numeric r,
                (select count(*) from email_outbox where sent_at >= '2026-09-29' and sent_at < '2026-11-06')::numeric s)
select h, n, count(distinct lr) aberturas, string_agg(distinct to_char(lr,'MM-DD HH24:MI'), ' ') eps,
       round(100*(select r/s from taxa),3) taxa_pct
  from grid left join ev using (h, n) group by h, n order by h, n;

-- 2) Maior silêncio de resposta por dia útil dentro da faixa (60 dias). Resultado: 12,8 h (21/09), 10,2 h (14/09),
--    9,4 h (26/10), 8,8 h (03/11).
with par as (select date_trunc('hour', now() - interval '60 days') ini, date_trunc('hour', now()) fim),
pts as (select t from par, generate_series(par.ini, par.fim, interval '15 min') t
         where extract(isodow from t) between 1 and 5 and extract(hour from t) between 14 and 23),
p as (select t, (select max(reply_at) from messages_received where channel='email' and reply_at < t) lr from pts)
select (t at time zone 'UTC')::date d, round(max(extract(epoch from t-lr)/3600)::numeric,1) max_h
  from p group by 1 order by 2 desc limit 8;

-- 3) Simulação de morte do cano: 745 instantes T0 (de hora em hora, 29/09 00:00 → 30/10 00:00). A partir de T0 nenhuma
--    resposta chega; o motor segue enviando (envios reais). Primeiro ponto de 15 min em (T0, T0 + 7 d] em que a sonda
--    abriria. Resultado: 0/745 sem aviso em todos os pares; 24 h × 400 com atraso médio 32,9 h e máximo 101 h.
with mortes as materialized (select m from generate_series('2026-09-29 00:00+00'::timestamptz, '2026-10-30 00:00+00', interval '1 hour') m),
g as materialized (select gb from generate_series('2026-09-20 00:00+00'::timestamptz, '2026-11-07 00:00+00', interval '15 min') gb),
sb as (select date_bin('15 min', sent_at, '2000-01-01'::timestamptz) b, count(*) n from email_outbox where sent_at >= '2026-09-20' and sent_at < '2026-11-07' group by 1),
cum as materialized (select g.gb, coalesce(sum(sb.n) over (order by g.gb rows between unbounded preceding and 1 preceding),0) c from g left join sb on sb.b = g.gb),
hh as (select unnest(array[12,16,24]) h),
pt as materialized (
  select c.gb t, hh.h, (c1.c - c0.c) env
    from cum c cross join hh
    join cum c1 on c1.gb = c.gb - make_interval(hours => hh.h)
    join cum c0 on c0.gb = c.gb - make_interval(hours => hh.h + 48)
   where c.gb >= '2026-09-29' and extract(isodow from c.gb) between 1 and 5 and extract(hour from c.gb) between 14 and 23),
lr as materialized (select m, (select max(reply_at) from messages_received where channel='email' and reply_at <= m) lr from mortes),
nn as (select unnest(array[400,1000,1200]) n),
prim as (
  select l.m, hh.h, nn.n,
         (select min(pt.t) from pt where pt.h = hh.h and pt.t > l.m and pt.t <= l.m + interval '7 days'
             and pt.t >= l.lr + make_interval(hours => hh.h) and pt.env >= nn.n) abre
    from lr l cross join hh cross join nn)
select h, n, count(*) mortes, count(*) filter (where abre is null) sem_aviso,
       round(avg(extract(epoch from abre - m)/3600)::numeric,1) atraso_medio_h,
       round(max(extract(epoch from abre - m)/3600)::numeric,1) atraso_max_h
  from prim group by h, n order by h, n;
