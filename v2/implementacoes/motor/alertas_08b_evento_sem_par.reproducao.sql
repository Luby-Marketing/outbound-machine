-- =============================================================================
-- alertas_08b_evento_sem_par.reproducao  |  tarefa 8.0b de prd-alertas-acionaveis (regra "evento sem par", K8.1)
--
-- Reprodução de 03/06 até agora, a cada 15 min (o passo do cron 38), com o estado simulado (abre com ≥ N, retém
-- enquanto restar 1, fecha com 0) e o fechamento pelo public.ob_alert_motivo publicado. Só leitura: termina em raise.
--   (A) contagem de eventos sem par em CADA ponto, pela mesma definição da função: só os eventos do nosso cano cujo
--       par chegou mais de M min depois (ou nunca) podem estar sem par num ponto (os outros já têm par em t − M), então
--       a conta é feita sobre eles — exata e barata;
--   (B) estado simulado e motivo de cada fechamento;
--   (C) conferência com a FUNÇÃO publicada (public.ob_email_events_parado(t, aberta)) em todo ponto com pelo menos 1
--       evento sem par, no ponto anterior a cada um e numa quarta-feira 15:00 por semana: emitir ⇔ (aberta ? n ≥ 1 : n ≥ N).
-- LGPD: só horários e contagens.
-- =============================================================================
do $repro$
declare
  l        record;
  r        record;
  m        record;
  v_ini    constant timestamptz := timestamptz '2026-06-03 00:00+00';
  v_fim    timestamptz := date_bin('15 min', now(), timestamptz '2000-01-01');
  v_aberta boolean := false;
  v_abriu  timestamptz;
  v_max    integer;
  v_n_ab   integer := 0;
  v_pts    integer;
  v_lin    text := '';
  v_conf   integer := 0;
  v_dif    integer := 0;
  v_dif_tx text := '';
  v_emite  boolean;
  v_t0     timestamptz := clock_timestamp();
  v_t1     timestamptz;
begin
  select * into l from public.ob_email_events_parado_limites();

  create temp table _r8b_l on commit drop as
    select o.created_at as oc, e.created_at as pa
      from outbound_events o
      left join email_events e on e.dedupe_key = 'resend:' || o.provider_event_id
     where o.provider = 'resend' and o.channel = 'email'
       and o.created_at >= v_ini - make_interval(hours => l.horas_busca)
       and (e.id is null or e.created_at > o.created_at + make_interval(mins => l.minutos_sem_par));

  create temp table _r8b_p on commit drop as
    select g.t,
           (select count(*) from _r8b_l x
             where x.oc >= g.t - make_interval(hours => l.horas_busca)
               and x.oc <  g.t - make_interval(mins => l.minutos_sem_par)
               and (x.pa is null or x.pa >= g.t))::integer as n,
           false as aberta_antes
      from generate_series(v_ini, v_fim, interval '15 minutes') g(t);
  alter table _r8b_p add primary key (t);
  select count(*) into v_pts from _r8b_p;

  -- (B) estado simulado
  for r in select t, n from _r8b_p order by t loop
    update _r8b_p set aberta_antes = v_aberta where t = r.t;
    if not v_aberta and r.n >= l.eventos_minimos then
      v_aberta := true; v_abriu := r.t; v_max := r.n; v_n_ab := v_n_ab + 1;
    elsif v_aberta and r.n >= 1 then
      v_max := greatest(v_max, r.n);
    elsif v_aberta and r.n < 1 then
      select * into m from public.ob_alert_motivo('email_events_parado', 'email', v_abriu);
      v_lin := v_lin || format(E'\n· abre %s UTC · fecha %s UTC (%s h) · máx. %s sem par · %s: %s',
                               to_char(v_abriu at time zone 'UTC', 'Dy DD/MM HH24:MI'), to_char(r.t at time zone 'UTC', 'Dy DD/MM HH24:MI'),
                               round(extract(epoch from r.t - v_abriu) / 3600.0, 2), v_max, m.classe, m.motivo);
      v_aberta := false;
    end if;
  end loop;
  if v_aberta then
    v_lin := v_lin || format(E'\n· abre %s UTC · ABERTA no fim', to_char(v_abriu at time zone 'UTC', 'Dy DD/MM HH24:MI'));
  end if;
  v_t1 := clock_timestamp();

  -- (C) a função publicada nos pontos que importam
  for r in
    select p.t, p.n, p.aberta_antes from _r8b_p p
     where p.n > 0
        or exists (select 1 from _r8b_p q where q.t = p.t + interval '15 minutes' and q.n > 0)
        or (extract(isodow from p.t) = 3 and to_char(p.t at time zone 'UTC', 'HH24:MI') = '15:00')
     order by p.t
  loop
    v_conf := v_conf + 1;
    v_emite := exists (select 1 from public.ob_email_events_parado(r.t, r.aberta_antes));
    if v_emite is distinct from (r.n >= case when r.aberta_antes then 1 else l.eventos_minimos end) then
      v_dif := v_dif + 1;
      v_dif_tx := v_dif_tx || format(' %s(n=%s,aberta=%s,f=%s)', to_char(r.t at time zone 'UTC', 'DD/MM HH24:MI'), r.n, r.aberta_antes, v_emite);
    end if;
  end loop;

  raise exception 'REPRO 8.0b evento_sem_par: % abertura(s) em % pontos (% → % UTC) · limites (N=%, M=% min, H=% h) · simulação % ms · conferência com a função: % pontos, % diferença(s)% (% ms) · md5 parado=% limites=% motivo=% %',
    v_n_ab, v_pts, to_char(v_ini at time zone 'UTC', 'DD/MM HH24:MI'), to_char(v_fim at time zone 'UTC', 'DD/MM HH24:MI'),
    l.eventos_minimos, l.minutos_sem_par, l.horas_busca,
    round(extract(epoch from v_t1 - v_t0) * 1000), v_conf, v_dif, v_dif_tx,
    round(extract(epoch from clock_timestamp() - v_t1) * 1000),
    (select md5(prosrc) from pg_proc where oid = 'public.ob_email_events_parado(timestamptz, boolean)'::regprocedure),
    (select md5(prosrc) from pg_proc where oid = 'public.ob_email_events_parado_limites()'::regprocedure),
    (select md5(prosrc) from pg_proc where oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure),
    v_lin;
end;
$repro$;
