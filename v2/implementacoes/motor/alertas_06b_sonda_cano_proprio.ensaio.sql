-- =============================================================================
-- alertas_06b · ENSAIO (sem gravar): sonda e fonte email vivas × novas no mesmo instante, e a reprodução exata de
-- 60 dias com a sonda nova (estado simulado, retenção até a próxima resposta)
--
-- Um `do` só, que termina em raise exception (a migração volta junto). O builder cola o arquivo
-- alertas_06b_sonda_cano_proprio.sql entre $MIG$; o md5 dele sai no placar.
-- =============================================================================
do $ensaio$
declare
  v_mig    text := $MIG$__MIGRACAO__$MIG$;
  v_t0     timestamptz;
  v_ms     jsonb := '[]'::jsonb;
  v_tr     jsonb;
  v_t      timestamptz;
  v_emite  boolean;
  v_aberta boolean := false;
  v_abre   jsonb := '[]'::jsonb;
  v_fecha  jsonb := '[]'::jsonb;
  v_desde  timestamptz;
  v_rep_ms int;
  v_vivo   jsonb;
  v_novo   jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object('k', a.alert_key, 's', a.severity, 'd', md5(a.detail)) order by a.alert_key), '[]')
    into v_vivo from public.ob_email_health_alerts(now()) a;
  v_t0 := clock_timestamp(); perform count(*) from public.ob_email_respostas_mudas('2026-10-08 17:00:00+00');
  v_ms := v_ms || jsonb_build_object('sonda_vivo_silencio_08_10', round(extract(epoch from clock_timestamp() - v_t0) * 1000, 1));

  execute v_mig;

  select coalesce(jsonb_agg(jsonb_build_object('k', a.alert_key, 's', a.severity, 'd', md5(a.detail)) order by a.alert_key), '[]')
    into v_novo from public.ob_email_health_alerts(now()) a;
  v_t0 := clock_timestamp(); perform count(*) from public.ob_email_respostas_mudas('2026-10-08 17:00:00+00');
  v_ms := v_ms || jsonb_build_object('sonda_nova_08_10', round(extract(epoch from clock_timestamp() - v_t0) * 1000, 1));
  v_t0 := clock_timestamp(); perform count(*) from public.ob_email_respostas_mudas(now() + interval '30 hours');
  v_ms := v_ms || jsonb_build_object('sonda_nova_silencio_contando_envios', round(extract(epoch from clock_timestamp() - v_t0) * 1000, 1));
  v_t0 := clock_timestamp(); perform count(*) from public.ob_email_respostas_mudas(now());
  v_ms := v_ms || jsonb_build_object('sonda_nova_agora', round(extract(epoch from clock_timestamp() - v_t0) * 1000, 1));
  v_t0 := clock_timestamp(); perform count(*) from public.ob_email_health_alerts(now());
  v_ms := v_ms || jsonb_build_object('fonte_email_nova', round(extract(epoch from clock_timestamp() - v_t0) * 1000));

  select coalesce(jsonb_agg(jsonb_build_object('tr', t.transition, 'k', t.alert_key, 'notify', t.notify)), '[]')
    into v_tr from public.ob_alert_reconcile_v2('email') t where t.transition <> 'keep';

  v_t0 := clock_timestamp();
  for v_t in select g from generate_series(date_trunc('hour', now() - interval '60 days'), now(), interval '15 minutes') g loop
    v_emite := exists (select 1 from public.ob_email_respostas_mudas(v_t, v_aberta));
    if v_emite and not v_aberta then
      v_desde := v_t;
      v_abre := v_abre || to_jsonb(v_t);
    elsif v_aberta and not v_emite then
      v_fecha := v_fecha || jsonb_build_object('abriu', v_desde, 'fechou', v_t,
        'motivo', (select m.classe || ': ' || m.motivo from public.ob_alert_motivo('email_respostas_mudas', 'email', v_desde) m));
    end if;
    v_aberta := v_emite;
  end loop;
  v_rep_ms := round(extract(epoch from clock_timestamp() - v_t0) * 1000);

  raise exception 'ENSAIO alertas_06b %', jsonb_build_object(
    'agora', now(), 'arquivo_md5', md5(v_mig), 'arquivo_bytes', octet_length(convert_to(v_mig, 'UTF8')),
    'md5', (select jsonb_object_agg(p.proname, md5(p.prosrc)) from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname in ('ob_email_respostas_mudas', 'ob_email_respostas_limites', 'ob_alert_motivo', 'ob_email_health_alerts')),
    'tempos_ms', v_ms, 'fonte_email_igual', v_vivo = v_novo, 'fonte_email', v_novo, 'proxima_rodada_email', v_tr,
    'reproducao', jsonb_build_object('aberturas', v_abre, 'fechamentos', v_fecha, 'aberta_no_fim', v_aberta, 'ms', v_rep_ms));
end;
$ensaio$;
