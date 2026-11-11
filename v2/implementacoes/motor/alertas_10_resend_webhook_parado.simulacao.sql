-- =============================================================================
-- alertas_10_resend_webhook_parado.simulacao  |  tarefa 10.0 de prd-alertas-acionaveis (review MI3)
--
-- "Quanto tempo a chave resend_webhook_parado leva para avisar se o NOSSO webhook morrer agora?" — 1.416 instantes
-- de morte (de hora em hora, 10/09 00:00 → 07/11 23:00 UTC). Para cada instante T supõe-se que o nosso cano não grava
-- mais nada a partir de T e que o cano externo e os envios do motor seguem como foram:
--   (A) abre no 1º ponto de 15 min estritamente depois de (3º evento do email_events gravado a partir de T) + 30 min;
--   (B) idem com o 3º envio do motor (email_outbox.sent_at) a partir de T;
--   A ou B = o que vier primeiro.
-- Os eventos do email_events levam os mesmos filtros da chave (os que o ingest_outbound_event descarta de propósito).
-- Aproximação: não confere que os 3 caem numa janela de 24 h (desde 10/08 todo intervalo de 24 h teve ≥ 4 eventos no
-- email_events e os envios de segunda saem em minutos, então não muda o resultado). "Fim de semana" = sábado, domingo
-- e sexta a partir das 21 h UTC. Só leitura: tabelas temporárias e termina em raise.
-- Medição original: 11/11/2026 ~14:40 UTC, num bloco avulso com este mesmo SQL (sem arquivo); este é a versão salva
-- dele, rodada de novo do arquivo nos ajustes do review (resultado e hora em 10_task.md, *As regras medidas*).
-- LGPD: só horários e médias.
-- =============================================================================
do $sim$
declare
  v_ini timestamptz := '2026-09-10 00:00+00';
  v_fim timestamptz := '2026-11-08 00:00+00';
  v_out text;
begin
  create temp table _s10_ea on commit drop as
    select e.created_at as ea
      from (values ('email.sent'), ('email.delivered'), ('email.opened'), ('email.received'), ('email.delivery_delayed'),
                   ('email.clicked'), ('email.bounced'), ('email.suppressed'), ('email.complained')) t(tp)
      cross join lateral (select * from email_events e
                           where e.event_type = t.tp and e.created_at >= v_ini and e.created_at < v_fim + interval '3 days') e
     where not (coalesce((e.payload -> 'data' -> 'tags')::text ilike '%warmup%'
                         or (e.payload -> 'data' -> 'tags')::text ilike '%ops-alert%', false)
                or (exists (select 1 from warmup_mailboxes m where lower(m.address) = lower(e.email_from))
                    and exists (select 1 from warmup_mailboxes m where lower(m.address) = lower(e.email_to)))
                or exists (select 1 from warmup_log w where w.resend_email_id = e.provider_message_id));
  create index on _s10_ea (ea);
  create temp table _s10_sb on commit drop as
    select x.sent_at as sb from email_outbox x
     where x.sent_at >= v_ini and x.sent_at < v_fim + interval '3 days' and x.resend_email_id is not null;
  create index on _s10_sb (sb);
  create temp table _s10_sim on commit drop as
    select g.t,
           extract(isodow from g.t) >= 6 or (extract(isodow from g.t) = 5 and extract(hour from g.t) >= 21) as fds,
           (select ea from _s10_ea where ea >= g.t order by ea offset 2 limit 1) as a3,
           (select sb from _s10_sb where sb >= g.t order by sb offset 2 limit 1) as b3
      from generate_series(v_ini, v_fim - interval '1 hour', interval '1 hour') g(t);
  select string_agg(format('%s: n=%s médio=%s h máx=%s h | fds médio=%s máx=%s | útil médio=%s máx=%s',
                           k, n, round(avg_h, 1), round(max_h, 1), round(fa, 1), round(fm, 1), round(ua, 1), round(um, 1)),
                    E'\n' order by k)
    into v_out
    from (select k, count(*) as n, avg(h) as avg_h, max(h) as max_h,
                 avg(h) filter (where fds) as fa, max(h) filter (where fds) as fm,
                 avg(h) filter (where not fds) as ua, max(h) filter (where not fds) as um
            from (select 'A' as k, fds,
                         extract(epoch from date_bin('15 min', a3 + interval '30 min', '2000-01-01') + interval '15 min' - t) / 3600 as h
                    from _s10_sim
                  union all
                  select 'B', fds,
                         extract(epoch from date_bin('15 min', b3 + interval '30 min', '2000-01-01') + interval '15 min' - t) / 3600
                    from _s10_sim
                  union all
                  select 'A ou B', fds,
                         extract(epoch from date_bin('15 min', least(a3, b3) + interval '30 min', '2000-01-01') + interval '15 min' - t) / 3600
                    from _s10_sim) z
           group by k) w;
  raise exception E'SIM 10.0 resend_webhook_parado (morte do nosso cano de hora em hora, % → %)\n%',
    to_char(v_ini at time zone 'UTC', 'DD/MM HH24:MI'), to_char(v_fim at time zone 'UTC', 'DD/MM HH24:MI'), v_out;
end
$sim$;
