-- =============================================================================
-- 030_ob_li_comment_watch_cron.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 6.0 (subtarefa 6.4)
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- Agenda o cron ob_li_comment_watch, que chama public.ob_li_comment_watch (029).
-- Migration: ob_li_comment_watch_cron_v1. Aplicada DEPOIS das suites 029, 019, 020 e 024.
-- Desde o review da 6.0 este arquivo difere dos statements aplicados SO em comentarios do
-- cabecalho (o fora da janela e o "de cron" da medicao); o SQL e o mesmo.
--
-- MINUTO 37, TODA HORA, TODO DIA. A janela da CONTA (ob_li_in_window) ja impede ler fora do
-- horario comercial; fora dela o cron so encerra (prazo, opt-out) e manda o aviso que sai sem reler.
--
-- A MEDICAO QUE FIXOU O MINUTO (2026-09-17, logs de function_edge_logs das ultimas 24 h,
-- inicio = fim do log - execution_time_ms; cron.job_run_details no mesmo periodo):
--   ob_tick_linkedin (jobid 33, :05/:15/.../:55)  cron termina ate +2,3 s do minuto
--     unipile-push + gen-li-copy: chegam a edge entre +0,4 s e +5,5 s e terminam ate +11,8 s
--   ob_eng_tick (jobid 59, :09/:19/.../:59)       cron termina ate +0,6 s
--     ob-eng-scan-posts + unipile-push (react): chegam entre +0,33 s e +0,44 s, terminam ate +9,6 s
--   Nenhuma chamada DE CRON a edge de LinkedIn entre :x5:12 e :x9:00 (chamada manual cai em qualquer minuto).
-- Com o pg_net 0.19.5 deste projeto o dreno sai em SEGUNDOS, e nao nos ~2 min medidos antes
-- (licao antiga do CLAUDE.md, com outra versao). As chamadas do minuto 37 chegam a Unipile
-- entre :37:00 e :37:10: 1 min 48 s depois do fim do trafego do :35 e quase 2 min antes do :39.
-- Se o dreno voltar a atrasar ~2 min, o :37 passa a encostar no :39 do ob_eng_tick - por isso
-- a mesma medida entra no acompanhamento da piloto (10.0).
--
-- PARADA DE EMERGENCIA do acompanhamento (nao para nenhuma campanha nem apaga nada):
--   select cron.unschedule('ob_li_comment_watch');
-- De uma conta so: li_senders.active = false (a reserva de leitura devolve inactive).
-- =============================================================================

do $pre$
begin
  if to_regprocedure('public.ob_li_comment_watch(integer, boolean)') is null then
    raise exception '030: ob_li_comment_watch(integer, boolean) nao existe - aplique o 029 antes';
  end if;
end
$pre$;

-- idempotente: reaplicar nao cria um segundo job
select cron.unschedule(jobid) from cron.job where jobname = 'ob_li_comment_watch';

select cron.schedule(
  'ob_li_comment_watch',
  '37 * * * *',
  $cron$select public.ob_li_comment_watch(50, false)$cron$
);

do $proof$
declare
  v_n int;
begin
  select count(*) into v_n from cron.job
   where jobname = 'ob_li_comment_watch' and schedule = '37 * * * *' and active
     and command = 'select public.ob_li_comment_watch(50, false)';
  if v_n <> 1 then
    raise exception '030: prova falhou: esperado 1 job ob_li_comment_watch ativo em 37 * * * *, achados %', v_n;
  end if;
end
$proof$;
