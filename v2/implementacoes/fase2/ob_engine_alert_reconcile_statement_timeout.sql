-- Migration aplicada em 2026-11-05 22:00 UTC: ob_engine_alert_reconcile_statement_timeout
--
-- O reconcile dos alertas do motor e chamado pela edge ob-engine-alert via PostgREST (supabase-js rpc),
-- que herda statement_timeout=8s do papel authenticator. No horario do cron (min 0/15/30/45) o detector
-- leva ~8s e estourava em 50-88% das rodadas desde 15/10/2026 ("canceling statement due to statement
-- timeout" -> edge 500 -> nada postado). Timeout proprio SO desta funcao; o corpo nao muda.
--
-- Medido antes de aplicar (05/11):
--   edge ob-engine-alert, falhas por dia: 08/10 21% · 15/10 50% · 22/10 87% · 29/10 55% · 02/11 69% · 05/11 87%
--   pg_stat_statements da chamada PostgREST: media 2,1 s, maximo 7.991 ms (as que passam de 8 s nao entram)
--   detector com o banco calmo: 1,6 s; no horario do cron: ~8 s
--
-- O Supabase documenta que o statement_timeout da funcao vale quando ela e chamada pelas bibliotecas
-- cliente (guides/database/postgres/timeouts, "Function level").
--
-- Desfazer: alter function public.ob_engine_alert_reconcile() reset statement_timeout; notify pgrst, 'reload schema';
do $$
begin
  if md5((select prosrc from pg_proc where oid = 'public.ob_engine_alert_reconcile()'::regprocedure))
     <> 'd6d6b5157f5deebe2eeceac2fd78ba23' then
    raise exception 'ob_engine_alert_reconcile mudou desde a revisao de 05/11; conferir antes de aplicar';
  end if;
end $$;

alter function public.ob_engine_alert_reconcile() set statement_timeout = '30s';

do $$
declare v_cfg text[];
begin
  select proconfig into v_cfg from pg_proc where oid = 'public.ob_engine_alert_reconcile()'::regprocedure;
  if not ('statement_timeout=30s' = any(v_cfg)) or not ('search_path=public' = any(v_cfg)) then
    raise exception 'proconfig inesperado: %', v_cfg;
  end if;
end $$;

notify pgrst, 'reload schema';
