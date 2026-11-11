-- =============================================================================
-- alertas_05 · REPRODUÇÃO APROXIMADA 5.5 (só leitura) — tarefa 5.0 de prd-alertas-acionaveis
--
-- Passa as aberturas reais de campanha parada de 30 dias de ob_alert_log (06/10 22:00 → 05/11 22:00 UTC,
-- deduplicadas por chave e minuto: 63 do ramo 8, 37 do ramo 14) pelos filtros de CALENDÁRIO novos, com a
-- mesma conta de ob_motor_horas_janela (cópia em pg_temp, porque a reprodução rodou antes da publicação;
-- o corpo é o do arquivo alertas_05_calendario_campanha_parada.sql, ticks 1-5 nos dois canais).
--
-- O que a consulta mede, por abertura:
--   h8      horas de envio entre o último envio real (ob_activities, os 6 tipos de last_dispatch_at) e a
--           abertura; o ramo 8 novo só abriria com h8 >= janela (end_hour - start_hour);
--   agora   o motor estava enviando no minuto da abertura (janela da campanha × dia UTC do tick);
--   hoje    horas de envio desde a abertura da janela daquele dia; o ramo 14 só é avaliável com >= 3;
--   parada  horas de envio desde greatest(abertura do dia, último envio); o ramo 14 só abre com >= 3.
-- O que ela NÃO mede (sem histórico): a pendência de envio e o status visto antes de 06/11. Esses dois
-- filtros entram por evidência, caso a caso, no 5_task.md (tabela da 5.5): reativação da TP email em
-- 15/10 (contexto-e-decisoes.md), TP email esperando o `end`, campanha que terminou a cadência no dia
-- seguinte e campanha de LinkedIn só com mensagem (convites já enviados: espera de aceite).
-- Nenhum dado de lead sai: nome de campanha, horários e contagens.
-- =============================================================================
create or replace function pg_temp.h(p_timezone text, p_active_days integer[], p_start_hour integer, p_end_hour integer,
                                     p_dias_tick integer[], p_desde timestamptz, p_ate timestamptz)
returns numeric language sql stable as $f$
  with lim as (
    select greatest(p_desde, p_ate - interval '7 days') as ini, p_ate as fim
  ), jan as (
    select ((g.d::date + make_time(p_start_hour, 0, 0)) at time zone p_timezone) as ini,
           ((g.d::date + make_time(p_end_hour, 0, 0))   at time zone p_timezone) as fim
      from lim,
           generate_series(((lim.ini at time zone p_timezone)::date - 1)::timestamp,
                           ((lim.fim at time zone p_timezone)::date)::timestamp,
                           interval '1 day') as g(d)
     where extract(dow from g.d)::integer = any(p_active_days)
  ), tick as (
    select (g.d at time zone 'UTC') as ini,
           ((g.d + interval '1 day') at time zone 'UTC') as fim
      from lim,
           generate_series(((lim.ini at time zone 'UTC')::date)::timestamp,
                           ((lim.fim at time zone 'UTC')::date)::timestamp,
                           interval '1 day') as g(d)
     where extract(dow from g.d)::integer = any(p_dias_tick)
  )
  select coalesce(round(sum(extract(epoch from (least(j.fim, t.fim, l.fim) - greatest(j.ini, t.ini, l.ini))))
                        / 3600.0, 4), 0)
    from lim l, jan j, tick t
   where p_start_hour < p_end_hour
     and least(j.fim, t.fim, l.fim) > greatest(j.ini, t.ini, l.ini);
$f$;

with o as (
  select distinct on (l.alert_key, date_trunc('minute', l.ts))
         l.alert_key, split_part(l.alert_key, ':', 1) as fam, split_part(l.alert_key, ':', 2)::uuid as cid, l.ts
    from ob_alert_log l
   where l.transition = 'open'
     and split_part(l.alert_key, ':', 1) in ('campaign_stale', 'campaign_starved')
     and l.ts >= '2026-10-06 22:00Z' and l.ts < '2026-11-05 22:00Z'
   order by l.alert_key, date_trunc('minute', l.ts), l.ts
), x as (
  select o.*, c.name, c.timezone as tz, c.active_days as ad, c.start_hour as sh, c.end_hour as eh,
         (select max(a.created_at) from ob_activities a
           where a.campaign_id = o.cid and a.created_at <= o.ts
             and a.event_type in ('li_invite_sent', 'li_message_sent', 'email_sent',
                                  'li_profile_visited', 'li_post_liked', 'li_post_commented')) as ld,
         (((o.ts at time zone c.timezone)::date + make_time(c.start_hour, 0, 0)) at time zone c.timezone) as ini_hoje
    from o join ob_campaigns c on c.id = o.cid
), y as (
  select x.*,
         pg_temp.h(tz, ad, sh, eh, '{1,2,3,4,5}', ld, ts)                               as h8,
         pg_temp.h(tz, ad, sh, eh, '{1,2,3,4,5}', ts - interval '1 minute', ts) > 0     as agora,
         pg_temp.h(tz, ad, sh, eh, '{1,2,3,4,5}', ini_hoje, ts)                         as hoje,
         pg_temp.h(tz, ad, sh, eh, '{1,2,3,4,5}', greatest(ini_hoje, ld), ts)           as parada
    from x
)
select fam,
       case when fam = 'campaign_stale' and h8 >= eh - sh then 'passa no calendário'
            when fam = 'campaign_stale' then 'descarta: menos de uma janela de envio desde o último envio'
            when not agora then 'descarta: fora das horas de envio (fim de semana / janela fechada)'
            when hoje < 3 then 'descarta: menos de 3 horas de envio na janela do dia'
            when parada < 3 then 'descarta: menos de 3 horas de envio sem envio'
            else 'passa no calendário' end as calendario,
       extract(isodow from ts) between 1 and 5 as dia_util,
       count(*) as aberturas,
       string_agg(left(name, 28) || ' ' || to_char(ts, 'DD/MM HH24:MI'), ' | ' order by ts) as quais
  from y
 group by 1, 2, 3
 order by 1, 2, 3;
