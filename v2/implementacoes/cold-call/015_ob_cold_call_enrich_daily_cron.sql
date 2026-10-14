-- Cold call (tarefa 4.0, subtarefa 4.9): agendamento diario do enriquecimento de telefone.
-- Ativado em 14/10/2026 com o "sim" do dono, depois do piloto (2 pessoas) e do primeiro lote (50).
--
-- Dias uteis, 13:17 UTC (10:17 em Brasilia). Minuto escolhido fora dos jobs que ja existem
-- (:00 horarios, :01/:11 warm-up, :03/:13 drenagem de e-mail, :05 bounce guard, :07 caixas de
-- resposta, :09/:19 engajamento, :10 bounce watch, :15/:20/:25 sincronizacoes). Lembrete do
-- CLAUDE.md do motor: o pg_net despacha em rajadas depois do tick, entao o minuto do cron nao e'
-- o minuto em que a edge roda - o que importa aqui e' que o teto e' por execucao.
--
-- Cada execucao: ate 50 pessoas no Apollo, teto de 450 creditos (pior caso de 9 por pessoa).
-- A edge registra cada execucao em ob_cold_call_enrich_runs; o alerta do motor avisa se ela
-- falhar duas vezes seguidas ou nao rodar.
--
-- Parar:     select cron.unschedule('ob_cold_call_enrich_daily');
-- Pausar:    update cron.job set active = false where jobname = 'ob_cold_call_enrich_daily';

select cron.schedule(
  'ob_cold_call_enrich_daily',
  '17 13 * * 1-5',
  $cron$
  select net.http_post(
    url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-cold-call-enrich',
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-ob-secret', (select decrypted_secret from vault.decrypted_secrets
                                                   where name = 'OB_PUSH_SECRET')),
    body := '{"dry_run": false, "limit": 50, "max_credits": 450}'::jsonb,
    timeout_milliseconds := 150000);
  $cron$
);
