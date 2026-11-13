-- =============================================================================
-- alertas_11_lado_c_fechamento.reproducao  |  tarefa 11.0 de prd-alertas-acionaveis (lado (C) e fechamento N de M)
--
-- Reprodução de 03/06 até agora (em pedaços: repro11.periodo = 'DE/ATÉ', set local no envelope), a cada 15 min (o passo
-- do cron 38), com o estado simulado (abre com (A), (B) ou (C) ≥ N; retém enquanto um deles ≥ 1; fecha com 0) e o
-- fechamento pelo ob_alert_motivo VIVO numa cópia em pg_temp em que now() vira o instante da rodada que fecha
-- (pg_temp._agora(), lido de repro11.agora) — o motivo da 11.0 conta o que faltou até o fechamento, e com o now() real
-- leria até hoje. O md5 do corpo copiado sai no placar. Só leitura: termina em raise. Roda depois do texto da migração
-- na MESMA transação (antes de publicar) ou sozinha (depois).
--   (1) contagens em CADA ponto pela definição da chave, sobre os candidatos (só quem teve o par / 1º evento / reflexo
--       mais de M min depois, ou nunca, pode contar num ponto):
--       (A) eventos do email_events sem o par no nosso cano; (B) e-mails do motor sem evento nosso; (C) eventos nossos
--       de entrega, bounce ou reclamação de um e-mail do motor sem o reflexo no email_outbox (delivered_at, bounced_at;
--       reclamação: status complained/replied, sem hora — conta como sem reflexo se o status não está lá hoje);
--   (2) estado simulado e motivo de cada fechamento, dizendo que lado abriu;
--   (3) conferência com a FUNÇÃO (public.ob_resend_webhook_parado(t, aberta)) em todo ponto em que (A, B, C) muda, no
--       anterior e numa quarta-feira 15:00 por semana: emitir ⇔ (aberta ? algum ≥ 1 : algum ≥ N).
-- LGPD: só horários e contagens.
-- =============================================================================
create function pg_temp._agora() returns timestamptz language sql stable as $ag$
  select current_setting('repro11.agora')::timestamptz
$ag$;

do $repro$
declare
  l        record;
  r        record;
  m        record;
  v_ini    timestamptz := coalesce(nullif(split_part(coalesce(current_setting('repro11.periodo', true), ''), '/', 1), ''), '2026-06-03 00:00+00')::timestamptz;
  v_fim    timestamptz := least(coalesce(nullif(split_part(coalesce(current_setting('repro11.periodo', true), ''), '/', 2), ''), '2100-01-01')::timestamptz,
                                date_bin('15 min', now(), timestamptz '2000-01-01'));
  v_src    text;
  v_aberta boolean := false;
  v_abriu  timestamptz;
  v_lado   text;
  v_max_a  integer;
  v_max_b  integer;
  v_max_c  integer;
  v_n_ab   integer := 0;
  v_n_lado jsonb := '{}';
  v_pts    integer;
  v_lin    text := '';
  v_conf   integer := 0;
  v_dif    integer := 0;
  v_dif_tx text := '';
  v_emite  boolean;
  v_ms     numeric := 0;
  v_ms_em  timestamptz;
  v_mms    numeric := 0;
  v_tc     timestamptz;
  v_t0     timestamptz := clock_timestamp();
  v_t1     timestamptz;
begin
  select * into l from public.ob_resend_webhook_parado_limites();
  select prosrc into v_src from pg_proc where oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure;
  execute format('create function pg_temp._motivo11(p_alert_key text, p_source text, p_opened_at timestamptz) returns table (classe text, motivo text) language plpgsql stable set search_path = public as %L',
                 replace(v_src, 'now()', 'pg_temp._agora()'));

  -- o nosso cano no período (a leitura mais cara), para (A), (B) e (C)
  create temp table _r11_ob on commit drop as
    select o.dedupe_key, o.provider_message_id as pm, o.created_at, o.event_type
      from outbound_events o
     where o.provider = 'resend' and o.channel = 'email'
       and o.created_at >= v_ini - interval '4 days'
       and o.created_at <  v_fim;
  -- (A) como na 10.0: eventos do alimentador com a hora do par (nula = nunca), fora o que o ingest descarta
  create temp table _r11_oa on commit drop as
    select o.dedupe_key, min(o.created_at) as pa from _r11_ob o group by 1;
  create temp table _r11_ec on commit drop as
    with recursive tipos (t) as (
      select min(e.event_type) from email_events e
      union all
      select (select min(e.event_type) from email_events e where e.event_type > tipos.t) from tipos where tipos.t is not null
    )
    select e.id, e.created_at as ea, o.pa, e.provider_message_id as pm, lower(e.email_from) as de, lower(e.email_to) as para
      from tipos
      cross join lateral (
        select e.id, e.created_at, e.dedupe_key, e.provider_message_id, e.email_from, e.email_to
          from email_events e
         where e.event_type = tipos.t
           and e.created_at >= v_ini - make_interval(hours => l.horas_busca)
           and e.created_at <  v_fim
      ) e
      left join _r11_oa o on o.dedupe_key = e.dedupe_key
     where tipos.t like 'email.%'
       and (o.pa is null or o.pa > e.created_at + make_interval(mins => l.minutos_sem_par));
  create temp table _r11_a on commit drop as
    select c.ea, c.pa from _r11_ec c
     where not exists (select 1 from warmup_log w where w.resend_email_id = c.pm)
       and not (exists (select 1 from warmup_mailboxes w where lower(w.address) = c.de)
                and exists (select 1 from warmup_mailboxes w where lower(w.address) = c.para))
       and not exists (select 1 from email_events e
                        where e.id = c.id
                          and coalesce((e.payload -> 'data' -> 'tags')::text ilike '%warmup%'
                                       or (e.payload -> 'data' -> 'tags')::text ilike '%ops-alert%', false));
  -- (B) como na 10.0: e-mails do motor com a hora do 1º evento nosso
  create temp table _r11_o on commit drop as
    select o.pm, min(o.created_at) as pa from _r11_ob o where o.pm is not null group by 1;
  create temp table _r11_b on commit drop as
    select x.sent_at as sa, o.pa
      from email_outbox x
      left join _r11_o o on o.pm = x.resend_email_id
     where x.sent_at >= v_ini - make_interval(hours => l.horas_busca)
       and x.sent_at <  v_fim
       and x.resend_email_id is not null
       and (o.pa is null or o.pa > x.sent_at + make_interval(mins => l.minutos_sem_par));
  -- (C) eventos nossos de entrega, bounce ou reclamação de um e-mail do motor, com a hora do reflexo (nula = sem)
  create temp table _r11_c on commit drop as
    select o.created_at as ca, o.event_type as tipo,
           case o.event_type when 'delivered' then x.delivered_at when 'bounced' then x.bounced_at
                else case when coalesce(x.status, '') in ('complained', 'replied') then o.created_at end end as ra
      from _r11_ob o
      join email_outbox x on x.resend_email_id = o.pm
     where o.event_type in ('delivered', 'bounced', 'complained')
       and o.created_at >= v_ini - make_interval(hours => l.horas_busca);
  create temp table _r11_cc on commit drop as
    select * from _r11_c c where c.ra is null or c.ra > c.ca + make_interval(mins => l.minutos_sem_par);

  create temp table _r11_p on commit drop as
    select g.t,
           (select count(*) from _r11_a x
             where x.ea >= g.t - make_interval(hours => l.horas_busca)
               and x.ea <  g.t - make_interval(mins => l.minutos_sem_par)
               and (x.pa is null or x.pa >= g.t))::integer as na,
           (select count(*) from _r11_b x
             where x.sa >= g.t - make_interval(hours => l.horas_busca)
               and x.sa <  g.t - make_interval(mins => l.minutos_sem_par)
               and (x.pa is null or x.pa >= g.t))::integer as nb,
           (select count(*) from _r11_cc x
             where x.ca >= g.t - make_interval(hours => l.horas_busca)
               and x.ca <  g.t - make_interval(mins => l.minutos_sem_par)
               and (x.ra is null or x.ra >= g.t))::integer as nc,
           false as aberta_antes
      from generate_series(v_ini, v_fim, interval '15 minutes') g(t);
  alter table _r11_p add primary key (t);
  select count(*) into v_pts from _r11_p;

  -- (2) estado simulado; fechamento pelo motivo vivo com now() = a rodada que fecha
  for r in select t, na, nb, nc from _r11_p order by t loop
    update _r11_p set aberta_antes = v_aberta where t = r.t;
    if not v_aberta and (r.na >= l.eventos_minimos or r.nb >= l.eventos_minimos or r.nc >= l.eventos_minimos) then
      v_aberta := true; v_abriu := r.t; v_max_a := r.na; v_max_b := r.nb; v_max_c := r.nc; v_n_ab := v_n_ab + 1;
      v_lado := concat_ws('+', case when r.na >= l.eventos_minimos then 'A' end, case when r.nb >= l.eventos_minimos then 'B' end,
                          case when r.nc >= l.eventos_minimos then 'C' end);
      v_n_lado := jsonb_set(v_n_lado, array[v_lado], to_jsonb(coalesce((v_n_lado ->> v_lado)::int, 0) + 1));
    elsif v_aberta and (r.na >= 1 or r.nb >= 1 or r.nc >= 1) then
      v_max_a := greatest(v_max_a, r.na); v_max_b := greatest(v_max_b, r.nb); v_max_c := greatest(v_max_c, r.nc);
    elsif v_aberta then
      perform set_config('repro11.agora', r.t::text, true);
      v_tc := clock_timestamp();
      select * into m from pg_temp._motivo11('resend_webhook_parado', 'email', v_abriu);
      v_mms := greatest(v_mms, extract(epoch from clock_timestamp() - v_tc) * 1000);
      v_lin := v_lin || format(E'\n· abre %s UTC por %s · fecha %s UTC (%s h) · máx. A=%s B=%s C=%s · %s: %s',
                               to_char(v_abriu at time zone 'UTC', 'Dy DD/MM HH24:MI'), v_lado,
                               to_char(r.t at time zone 'UTC', 'Dy DD/MM HH24:MI'),
                               round(extract(epoch from r.t - v_abriu) / 3600.0, 2), v_max_a, v_max_b, v_max_c, m.classe, m.motivo);
      v_aberta := false;
    end if;
  end loop;
  if v_aberta then
    v_lin := v_lin || format(E'\n· abre %s UTC por %s · ABERTA no fim (máx. A=%s B=%s C=%s)',
                             to_char(v_abriu at time zone 'UTC', 'Dy DD/MM HH24:MI'), v_lado, v_max_a, v_max_b, v_max_c);
  end if;
  v_t1 := clock_timestamp();

  -- (3) a função nos pontos que importam
  for r in
    select p.t, p.na, p.nb, p.nc, p.aberta_antes from _r11_p p
      left join _r11_p q on q.t = p.t - interval '15 minutes'
      left join _r11_p s on s.t = p.t + interval '15 minutes'
     where (q.t is not null and (q.na, q.nb, q.nc) is distinct from (p.na, p.nb, p.nc))
        or (s.t is not null and (s.na, s.nb, s.nc) is distinct from (p.na, p.nb, p.nc))
        or (extract(isodow from p.t) = 3 and to_char(p.t at time zone 'UTC', 'HH24:MI') = '15:00')
     order by p.t
  loop
    v_conf := v_conf + 1;
    v_tc := clock_timestamp();
    v_emite := exists (select 1 from public.ob_resend_webhook_parado(r.t, r.aberta_antes));
    if extract(epoch from clock_timestamp() - v_tc) * 1000 > v_ms then
      v_ms := extract(epoch from clock_timestamp() - v_tc) * 1000; v_ms_em := r.t;
    end if;
    if v_emite is distinct from (case when r.aberta_antes then r.na >= 1 or r.nb >= 1 or r.nc >= 1
                                      else r.na >= l.eventos_minimos or r.nb >= l.eventos_minimos
                                           or r.nc >= l.eventos_minimos end) then
      v_dif := v_dif + 1;
      v_dif_tx := v_dif_tx || format(' %s(A=%s,B=%s,C=%s,aberta=%s,f=%s)', to_char(r.t at time zone 'UTC', 'DD/MM HH24:MI'),
                                     r.na, r.nb, r.nc, r.aberta_antes, v_emite);
    end if;
  end loop;

  raise exception 'REPRO 11.0 resend_webhook_parado: % abertura(s) em % pontos (% → % UTC) · por lado % · limites (N=%, M=% min, H=% h) · candidatos A=% B=% C=% (dos quais % de bounce/reclamação; % eventos C no período) · pontos com A≥1: % · B≥1: % · C≥1: % · simulação % ms (motivo mais lento % ms) · conferência com a função: % pontos, % diferença(s)% (a mais lenta % ms em %) · md5 chave=% limites=% motivo=% cópia=% %',
    v_n_ab, v_pts, to_char(v_ini at time zone 'UTC', 'DD/MM HH24:MI'), to_char(v_fim at time zone 'UTC', 'DD/MM HH24:MI'), v_n_lado,
    l.eventos_minimos, l.minutos_sem_par, l.horas_busca,
    (select count(*) from _r11_a), (select count(*) from _r11_b), (select count(*) from _r11_cc),
    (select count(*) from _r11_cc where tipo <> 'delivered'), (select count(*) from _r11_c),
    (select count(*) from _r11_p where na >= 1), (select count(*) from _r11_p where nb >= 1), (select count(*) from _r11_p where nc >= 1),
    round(extract(epoch from v_t1 - v_t0) * 1000), round(v_mms), v_conf, v_dif, v_dif_tx, round(v_ms), to_char(v_ms_em at time zone 'UTC', 'DD/MM HH24:MI'),
    (select md5(prosrc) from pg_proc where oid = 'public.ob_resend_webhook_parado(timestamptz, boolean)'::regprocedure),
    (select md5(prosrc) from pg_proc where oid = 'public.ob_resend_webhook_parado_limites()'::regprocedure),
    md5(v_src),
    (select md5(prosrc) from pg_proc where proname = '_motivo11' and pronamespace = pg_my_temp_schema()),
    v_lin;
end;
$repro$;
