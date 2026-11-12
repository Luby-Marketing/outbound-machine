-- =============================================================================
-- alertas_05 · ENSAIO 5.4 (sem gravar): detector vivo × detector novo NO MESMO INSTANTE
--
-- Tudo num `do` só, que termina em raise exception → a transação inteira volta (migração inclusive).
-- O bloco recebe o texto da migração em v_mig (o builder cola o arquivo alertas_05_….sql entre $MIG$) e
-- imprime o md5 dele, para provar que o ensaio rodou o arquivo salvo.
--   1) copia o corpo vivo para pg_temp._vivo() (mesma definição, só outro nome);
--   2) executa a migração (cria as ob_motor_*, patch do motivo e do detector);
--   3) roda _vivo() e o novo ob_engine_alerts() alternados (vivo, novo, vivo, novo) e mede cada um;
--   4) mede ramo a ramo os trechos 5, 8 e 14, antes e depois;
--   5) devolve: md5 das funções, diferenças chave a chave e os tempos.
-- Nenhuma linha de lead sai: as chaves e os detalhes trazem nome de campanha, caixa da Luby e contagens.
-- =============================================================================
do $ensaio$
declare
  v_mig    text := $MIG$__MIGRACAO__$MIG$;
  v_def    text;
  v_vivo   text;
  v_t0     timestamptz;
  v_ms     jsonb := '[]'::jsonb;
  v_ramos  jsonb := '[]'::jsonb;
  v_n      bigint;
  v_pecas_antes text[];
  v_pecas_depois text[];
  v_i      int;
  v_out    jsonb;
begin
  -- 1) cópia do vivo
  select prosrc into v_vivo from pg_proc where oid = 'public.ob_engine_alerts()'::regprocedure;
  v_def := pg_get_functiondef('public.ob_engine_alerts()'::regprocedure);
  execute replace(v_def, 'FUNCTION public.ob_engine_alerts()', 'FUNCTION pg_temp._vivo()');
  v_pecas_antes := regexp_split_to_array(v_vivo, E'\n  union all\n');

  -- 2) migração
  execute v_mig;
  v_pecas_depois := regexp_split_to_array(
    (select prosrc from pg_proc where oid = 'public.ob_engine_alerts()'::regprocedure), E'\n  union all\n');

  -- 3) os dois detectores, alternados
  create temp table _ens_vivo on commit drop as select * from pg_temp._vivo() limit 0;
  create temp table _ens_novo on commit drop as select * from public.ob_engine_alerts() limit 0;
  for v_i in 1..2 loop
    v_t0 := clock_timestamp();
    if v_i = 1 then insert into _ens_vivo select * from pg_temp._vivo(); else perform count(*) from pg_temp._vivo(); end if;
    v_ms := v_ms || jsonb_build_object('vivo', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
    v_t0 := clock_timestamp();
    if v_i = 1 then insert into _ens_novo select * from public.ob_engine_alerts(); else perform count(*) from public.ob_engine_alerts(); end if;
    v_ms := v_ms || jsonb_build_object('novo', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
  end loop;

  -- 4) ramo a ramo (5, 8, 14), antes e depois; o ramo 14 de antes começa depois do separador da peça 13
  foreach v_i in array array[5, 8, 14] loop
    v_t0 := clock_timestamp();
    execute 'select count(*) from (' || v_pecas_antes[v_i] || E'\n) x' into v_n;
    v_ramos := v_ramos || jsonb_build_object('ramo', v_i, 'antes_ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000), 'antes_n', v_n);
    v_t0 := clock_timestamp();
    execute 'select count(*) from (' || v_pecas_depois[v_i] || E'\n) x' into v_n;
    v_ramos := v_ramos || jsonb_build_object('ramo', v_i, 'depois_ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000), 'depois_n', v_n);
  end loop;

  -- 5) placar
  select jsonb_build_object(
    'agora', now(),
    'arquivo_md5', md5(v_mig), 'arquivo_bytes', octet_length(convert_to(v_mig, 'UTF8')),
    'md5', (select jsonb_object_agg(p.oid::regprocedure::text, md5(p.prosrc))
              from pg_proc p where p.proname in ('ob_engine_alerts', 'ob_alert_motivo', 'ob_motor_dias_cron',
                     'ob_motor_dias_envio', 'ob_motor_canais_campanha', 'ob_motor_horas_janela',
                     'ob_motor_horas_envio', 'ob_motor_pendente_ate') and p.pronamespace = 'public'::regnamespace),
    'ramos_novo', cardinality(v_pecas_depois),
    'tempos', v_ms, 'ramos', v_ramos,
    'vivo_n', (select count(*) from _ens_vivo), 'novo_n', (select count(*) from _ens_novo),
    'so_no_vivo', (select coalesce(jsonb_agg(jsonb_build_object('k', v.alert_key, 'sev', v.severity, 't', v.title, 'd', left(v.detail, 160)) order by v.alert_key), '[]')
                     from _ens_vivo v where not exists (select 1 from _ens_novo n where n.alert_key = v.alert_key)),
    'so_no_novo', (select coalesce(jsonb_agg(jsonb_build_object('k', n.alert_key, 'sev', n.severity, 't', n.title, 'd', left(n.detail, 220)) order by n.alert_key), '[]')
                     from _ens_novo n where not exists (select 1 from _ens_vivo v where v.alert_key = n.alert_key)),
    'mudou', (select coalesce(jsonb_agg(jsonb_build_object('k', n.alert_key, 'antes', left(v.detail, 120), 'depois', left(n.detail, 220),
                                                          't_antes', v.title, 't_depois', n.title) order by n.alert_key), '[]')
                from _ens_novo n join _ens_vivo v on v.alert_key = n.alert_key
               where (v.severity, v.title, v.detail, v.notify) is distinct from (n.severity, n.title, n.detail, n.notify)),
    'iguais', (select count(*) from _ens_novo n join _ens_vivo v on v.alert_key = n.alert_key
                where (v.severity, v.title, v.detail, v.notify) is not distinct from (n.severity, n.title, n.detail, n.notify)),
    'estado_aberto', (select coalesce(jsonb_agg(s.alert_key order by s.alert_key), '[]') from ob_alert_state s
                       where s.source = 'engine' and split_part(s.alert_key, ':', 1) in ('campaign_stale', 'campaign_starved', 'sender_stuck'))
  ) into v_out;
  raise exception 'ENSAIO_5_4 %', v_out::text;
end;
$ensaio$;
