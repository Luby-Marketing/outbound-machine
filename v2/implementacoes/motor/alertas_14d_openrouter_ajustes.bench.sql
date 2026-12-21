-- =============================================================================
-- alertas_14d_openrouter_ajustes.bench.sql  |  tarefa 13.0, review da B1, M1: custo da seção de configuração e do motivo
-- com o volume da review. Um do-bloco que grava a fixture e termina SEMPRE em raise exception (nada fica; o cron 38 não
-- vê). ⚠️ Consome ~46,4 mil valores da identidade de ob_ia_chamadas (a sequência não volta com rollback; bigint, sem efeito).
--
-- Fixture (edges zzt14d-*, nenhuma real): 46.000 chamadas 'ok' em 30 dias em 4 edges; nas 2 edges "quebradas" os 'ok'
-- param 25 h antes (o crédito acabou), e 95 falhas de configuração (sem_credito / limite_da_chave) caem nas últimas 24 h
-- delas, todas pendentes (o pior caso do "not exists" por falha). Depois, mais 300 pedido_recusado de 300 pessoas
-- (ref_id distintos) no mesmo prompt. Mede ob_openrouter_alerts(now()) e ob_alert_motivo da chave sem_credito aberta há
-- 23 h, duas vezes cada (a 1a pode pegar cache frio). Rodar ANTES e DEPOIS da 14d, com o mesmo arquivo.
-- =============================================================================
do $bench$
declare
  v_t0  timestamptz;
  v_out text := '';
  v_n   int;
begin
  insert into public.ob_ia_chamadas (ts, edge, modelo, acao, http, codigo, natureza, ref_id)
  select case when g.e <= 2 then now() - interval '25 hours' - random() * interval '29 days'
              else now() - random() * interval '30 days' end,
         'zzt14d-' || g.e, 'zzt/modelo-' || (g.i % 2), 'zzt-prompt-' || (g.i % 3), 200, 'ok', 'ok', gen_random_uuid()
    from (select i, 1 + (i % 4) as e from generate_series(1, 46000) i) g;
  insert into public.ob_ia_chamadas (ts, edge, modelo, acao, http, codigo, natureza, ref_id)
  select now() - random() * interval '23 hours', 'zzt14d-' || (1 + i % 2), 'zzt/modelo-' || (i % 2), 'zzt-prompt-0',
         case when i % 5 = 0 then 403 else 402 end, case when i % 5 = 0 then 'limite_da_chave' else 'sem_credito' end,
         'configuracao', gen_random_uuid()
    from generate_series(1, 95) i;
  analyze public.ob_ia_chamadas;

  for i in 1 .. 2 loop
    v_t0 := clock_timestamp();
    select count(*) into v_n from public.ob_openrouter_alerts(now());
    v_out := v_out || format(' · 95 falhas: alerts %s ms (%s chave(s))', round(extract(epoch from clock_timestamp() - v_t0) * 1000), v_n);
    v_t0 := clock_timestamp();
    perform * from public.ob_alert_motivo('openrouter_config:sem_credito', 'engine', now() - interval '23 hours');
    v_out := v_out || format(', motivo %s ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
  end loop;

  insert into public.ob_ia_chamadas (ts, edge, modelo, acao, http, codigo, natureza, ref_id)
  select now() - random() * interval '23 hours', 'zzt14d-2', 'zzt/modelo-0', 'zzt-prompt-9', 403, 'pedido_recusado',
         'configuracao', gen_random_uuid()
    from generate_series(1, 300) i;
  analyze public.ob_ia_chamadas;

  for i in 1 .. 2 loop
    v_t0 := clock_timestamp();
    select count(*) into v_n from public.ob_openrouter_alerts(now());
    v_out := v_out || format(' · 395 falhas: alerts %s ms (%s chave(s))', round(extract(epoch from clock_timestamp() - v_t0) * 1000), v_n);
    v_t0 := clock_timestamp();
    perform * from public.ob_alert_motivo('openrouter_config:sem_credito', 'engine', now() - interval '23 hours');
    v_out := v_out || format(', motivo %s ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
  end loop;

  raise warning 'BENCH alertas_14d (alerts %): %',
    (select md5(prosrc) from pg_proc where oid = 'public.ob_openrouter_alerts(timestamptz)'::regprocedure), v_out;
  raise exception 'BENCH alertas_14d (desfeito) alerts=% motivo=%:%',
    (select left(md5(prosrc), 8) from pg_proc where oid = 'public.ob_openrouter_alerts(timestamptz)'::regprocedure),
    (select left(md5(prosrc), 8) from pg_proc where oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure),
    v_out;
end;
$bench$;
