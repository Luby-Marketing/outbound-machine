-- =============================================================================
-- alertas_08_email_events_parado.reproducao  |  tarefa 8.0 de prd-alertas-acionaveis
--
-- Reprodução EXATA de 60 dias da chave email_events_parado com as funções publicadas (ou com a migração executada
-- na mesma transação, antes de publicar): public.ob_email_events_parado(t, aberta) a cada 15 min (o passo do
-- cron 38), com o estado simulado (retenção) e o motivo do fechamento pelo public.ob_alert_motivo publicado
-- (o primeiro evento depois da abertura é sempre anterior ao instante do fechamento, então o motivo de "agora" é o
-- motivo daquele instante). Só leitura: termina em raise exception com o placar.
-- LGPD: só horários, contagens e o texto do aviso (que não traz endereço).
-- =============================================================================
do $repro$
declare
  v_ini    constant timestamptz := timestamptz '2026-09-09 00:00+00';
  v_fim    timestamptz := date_bin('15 min', now(), timestamptz '2000-01-01');
  t        timestamptz;
  r        record;
  m        record;
  v_aberta boolean := false;
  v_abriu  timestamptz;
  v_det    text;
  v_n      integer := 0;
  v_pts    integer := 0;
  v_lin    text := '';
  v_t0     timestamptz := clock_timestamp();
begin
  for t in select g from generate_series(v_ini, v_fim, interval '15 min') g loop
    v_pts := v_pts + 1;
    select * into r from public.ob_email_events_parado(t, v_aberta);
    if found and not v_aberta then
      v_aberta := true;
      v_abriu  := t;
      v_det    := r.detail;
      v_n      := v_n + 1;
    elsif not found and v_aberta then
      select * into m from public.ob_alert_motivo('email_events_parado', 'email', v_abriu);
      v_lin := v_lin || format(E'\n· abre %s UTC · fecha %s UTC (%s h) · %s: %s\n  detalhe da abertura: %s',
                               to_char(v_abriu at time zone 'UTC', 'DD/MM HH24:MI'),
                               to_char(t at time zone 'UTC', 'DD/MM HH24:MI'),
                               round(extract(epoch from t - v_abriu) / 3600.0, 2),
                               m.classe, m.motivo, v_det);
      v_aberta := false;
    end if;
  end loop;
  if v_aberta then
    v_lin := v_lin || format(E'\n· abre %s UTC · ABERTA no fim (%s)\n  detalhe: %s',
                             to_char(v_abriu at time zone 'UTC', 'DD/MM HH24:MI'),
                             to_char(v_fim at time zone 'UTC', 'DD/MM HH24:MI'), v_det);
  end if;
  raise exception 'REPRO 8.0 email_events_parado: % abertura(s) em % pontos de 15 min (% → % UTC), % ms (% ms por ponto); limites %; md5 parado=% limites=% motivo=% %',
    v_n, v_pts, to_char(v_ini at time zone 'UTC', 'DD/MM HH24:MI'), to_char(v_fim at time zone 'UTC', 'DD/MM HH24:MI'),
    round(extract(epoch from clock_timestamp() - v_t0) * 1000),
    round(extract(epoch from clock_timestamp() - v_t0) * 1000 / v_pts, 2),
    (select row(l.*)::text from public.ob_email_events_parado_limites() l),
    (select md5(prosrc) from pg_proc where oid = 'public.ob_email_events_parado(timestamptz, boolean)'::regprocedure),
    (select md5(prosrc) from pg_proc where oid = 'public.ob_email_events_parado_limites()'::regprocedure),
    (select md5(prosrc) from pg_proc where oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure),
    v_lin;
end;
$repro$;
