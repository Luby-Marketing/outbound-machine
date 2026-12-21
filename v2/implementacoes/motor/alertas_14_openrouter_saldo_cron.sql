-- alertas_14_openrouter_saldo_cron.sql — tarefa 13.0 de prd-alertas-acionaveis, subtarefa 13.5: o cron da sonda de saldo.
-- Entra DEPOIS do ensaio da edge ob-ia-saldo (21/12/2026: dry_run e uma rodada real pelo kick, 200 nas duas fontes).
-- Minuto 34 de toda hora, todos os dias: fora de :00/:15/:30/:45 +-2 e de minuto terminado em 0; nenhum job de hora
-- cheia usa o 34 (vizinhos: ob_drain_email no 33, ob_li_comment_watch no 37; os ticks de 2 em 2 min nao contam - a sonda
-- nao fala com Resend nem com Unipile). O kick limpa a retencao, le o LI_PUSH_SECRET do Vault e chama a edge.
-- Desfazer: select cron.unschedule('ob_ia_saldo'); (tambem no alertas_14_openrouter_rollback.sql).
select cron.schedule('ob_ia_saldo', '34 * * * *', 'select public.ob_ia_saldo_kick()');
