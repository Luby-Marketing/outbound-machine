-- =============================================================================
-- alertas_06 · ENSAIO (sem gravar): detectores vivos × novos NO MESMO INSTANTE, a limpeza do warm-up e a
-- reprodução exata de 60 dias com a função nova
--
-- Tudo num `do` só, que termina em raise exception → a transação inteira volta (migração, cron.unschedule e
-- limpeza inclusive). O builder cola o arquivo alertas_06_sonda_respostas.sql entre $MIG$; o md5 dele sai no
-- placar, para provar que o ensaio rodou o arquivo salvo.
--   1) copia os corpos vivos para pg_temp._vivo() (motor) e pg_temp._vivo_email(...) (fonte email);
--   2) executa a migração;
--   3) roda vivo e novo alternados (vivo, novo, vivo, novo) e mede;
--   4) as transições que a próxima rodada real faria (reconcile v2 de engine e email, dentro da transação);
--   5) reprodução de 60 dias, a cada 15 min, com ob_email_respostas_mudas e a retenção (estado simulado).
-- Nenhuma linha de lead sai: chaves, títulos, contagens e horários.
-- =============================================================================
do $ensaio$
declare
  v_mig    text := $MIG$__MIGRACAO__$MIG$;
  v_t0     timestamptz;
  v_ms     jsonb := '[]'::jsonb;
  v_i      int;
  v_tr     jsonb;
  v_warm   jsonb;
  v_t      timestamptz;
  v_emite  boolean;
  v_aberta boolean := false;
  v_abre   jsonb := '[]'::jsonb;
  v_fecha  jsonb := '[]'::jsonb;
  v_desde  timestamptz;
  v_rep_ms int;
begin
  -- 1) cópias dos vivos
  execute replace(pg_get_functiondef('public.ob_engine_alerts()'::regprocedure),
                  'FUNCTION public.ob_engine_alerts()', 'FUNCTION pg_temp._vivo()');
  execute replace(pg_get_functiondef('public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure),
                  'FUNCTION public.ob_email_health_alerts(', 'FUNCTION pg_temp._vivo_email(');
  create temp table _e_vivo on commit drop as select * from pg_temp._vivo();
  create temp table _e_vivo_email on commit drop as select * from pg_temp._vivo_email(now());
  select coalesce(jsonb_agg(jsonb_build_object('k', s.alert_key, 'src', s.source)), '[]') into v_warm
    from ob_alert_state s where s.source = 'warmup';

  -- 2) migração
  execute v_mig;

  -- 3) vivo × novo, alternados
  create temp table _e_novo on commit drop as select * from public.ob_engine_alerts();
  create temp table _e_novo_email on commit drop as select * from public.ob_email_health_alerts(now());
  for v_i in 1..2 loop
    v_t0 := clock_timestamp(); perform count(*) from pg_temp._vivo();
    v_ms := v_ms || jsonb_build_object('motor_vivo', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
    v_t0 := clock_timestamp(); perform count(*) from public.ob_engine_alerts();
    v_ms := v_ms || jsonb_build_object('motor_novo', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
    v_t0 := clock_timestamp(); perform count(*) from pg_temp._vivo_email(now());
    v_ms := v_ms || jsonb_build_object('email_vivo', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
    v_t0 := clock_timestamp(); perform count(*) from public.ob_email_health_alerts(now());
    v_ms := v_ms || jsonb_build_object('email_novo', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
  end loop;
  -- a sonda no caminho caro (silêncio: conta os envios) e no barato (resposta recente)
  v_t0 := clock_timestamp(); perform count(*) from public.ob_email_respostas_mudas('2026-10-08 17:00:00+00');
  v_ms := v_ms || jsonb_build_object('sonda_silencio_08_10', round(extract(epoch from clock_timestamp() - v_t0) * 1000, 1));
  v_t0 := clock_timestamp(); perform count(*) from public.ob_email_respostas_mudas(now());
  v_ms := v_ms || jsonb_build_object('sonda_agora', round(extract(epoch from clock_timestamp() - v_t0) * 1000, 1));

  -- 4) o que a próxima rodada real faria (dentro desta transação, que volta)
  select coalesce(jsonb_agg(jsonb_build_object('src', x.src, 'tr', x.transition, 'k', x.alert_key, 'sev', x.severity,
                                               'notify', x.notify, 'classe', x.motivo_classe)), '[]')
    into v_tr
    from (select 'engine' src, t.* from public.ob_alert_reconcile_v2('engine') t
          union all
          select 'email', t.* from public.ob_alert_reconcile_v2('email') t) x
   where x.transition <> 'keep';

  -- 5) reprodução de 60 dias com a função nova (estado simulado: a chave aberta retém)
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

  raise exception 'ENSAIO alertas_06 %', jsonb_build_object(
    'agora', now(),
    'arquivo_md5', md5(v_mig), 'arquivo_bytes', octet_length(convert_to(v_mig, 'UTF8')),
    'md5', (select jsonb_object_agg(p.oid::regprocedure::text, md5(p.prosrc))
              from pg_proc p where p.pronamespace = 'public'::regnamespace
               and p.proname in ('ob_engine_alerts', 'ob_alert_motivo', 'ob_email_health_alerts',
                                 'ob_email_respostas_limites', 'ob_email_respostas_mudas', 'ob_tick', 'warmup_health_alerts')),
    'ramos_novo', cardinality(regexp_split_to_array((select prosrc from pg_proc where oid = 'public.ob_engine_alerts()'::regprocedure), E'\n  union all\n')),
    'tempos_ms', v_ms,
    'motor', jsonb_build_object(
       'vivo_n', (select count(*) from _e_vivo), 'novo_n', (select count(*) from _e_novo),
       'so_no_vivo', (select coalesce(jsonb_agg(v.alert_key), '[]') from _e_vivo v where not exists (select 1 from _e_novo n where n.alert_key = v.alert_key)),
       'so_no_novo', (select coalesce(jsonb_agg(n.alert_key), '[]') from _e_novo n where not exists (select 1 from _e_vivo v where v.alert_key = n.alert_key)),
       'mudou', (select count(*) from _e_novo n join _e_vivo v using (alert_key)
                  where (v.severity, v.title, v.detail, v.notify) is distinct from (n.severity, n.title, n.detail, n.notify))),
    'email', jsonb_build_object(
       'vivo', (select coalesce(jsonb_agg(v.alert_key || '/' || v.severity order by v.alert_key), '[]') from _e_vivo_email v),
       'novo', (select coalesce(jsonb_agg(n.alert_key || '/' || n.severity order by n.alert_key), '[]') from _e_novo_email n),
       'mudou', (select count(*) from _e_novo_email n join _e_vivo_email v using (alert_key)
                  where (v.severity, v.title, v.detail, v.notify) is distinct from (n.severity, n.title, n.detail, n.notify))),
    'warmup_antes', v_warm,
    'warmup_depois', (select count(*) from ob_alert_state where source = 'warmup'),
    'cron_warmup_alert', (select count(*) from cron.job where jobname = 'warmup_health_alert'),
    'proxima_rodada', v_tr,
    'reproducao', jsonb_build_object('pontos', (select count(*) from generate_series(date_trunc('hour', now() - interval '60 days'), now(), interval '15 minutes')),
                                     'aberturas', v_abre, 'fechamentos', v_fecha, 'aberta_no_fim', v_aberta, 'ms', v_rep_ms));
end;
$ensaio$;
