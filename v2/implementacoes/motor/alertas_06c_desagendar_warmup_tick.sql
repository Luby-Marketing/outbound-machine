-- =============================================================================
-- alertas_06c_desagendar_warmup_tick  |  pós-fechamento de prd-alertas-acionaveis (decisão da Karime, 09/11/2026)
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu).
--
-- POR QUE
--   O cron 36 `warmup_tick` chamava a edge `warmup-send` 6× por hora, 11h–23h UTC, seg–sex (78 chamadas por dia
--   útil). As 47 caixas de `warmup_mailboxes` estão `enabled = false` desde 28/09/2026 15:12 UTC; o último envio
--   do warm-up (`warmup_log.sent_at`) é de 28/09 15:11. Desde então toda chamada responde
--   {"ok":true,"sent":0,"pairs":0,"note":"nada devido"} (390 rodadas em 7 dias, 0 falhas, conferido em 09/11).
--   O alerta do warm-up (cron 37) já tinha saído na tarefa 6.0. Decisão K4 da 6.0 → "Desagendar" (Karime, 09/11).
--
-- O QUE MUDA
--   Só `cron.unschedule(36)`. Caixas, `warmup_log`, edge `warmup-send` e segredo ficam como estão.
--
-- GUARDA
--   Aborta se o job 36 não for exatamente o conferido em 09/11 (nome, agenda, comando md5 548dcf55…) ou se algum
--   corpo de função do schema public citar `warmup_tick` (nenhum alerta depende dele).
--
-- COMANDO ORIGINAL (para religar: ver alertas_06c_rollback.sql) — sem segredo no texto, lê do Vault:
--   jobname  warmup_tick
--   schedule 1,11,21,31,41,51 11-23 * * 1-5
--   command  (md5 548dcf550d690790fd4e73f4d6afdda5)
--
--   select net.http_post(
--     url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/warmup-send',
--     headers := jsonb_build_object('Content-Type','application/json','x-li-secret',
--                (select decrypted_secret from vault.decrypted_secrets where name='LI_PUSH_SECRET')),
--     body := jsonb_build_object('limit', 15),
--     timeout_milliseconds := 120000);
-- =============================================================================
do $a06c$
declare
  j record;
begin
  select jobname, schedule, active, md5(command) m into j from cron.job where jobid = 36;
  if not found then
    raise exception 'alertas_06c: job 36 não existe: abortado';
  end if;
  if j.jobname <> 'warmup_tick' or j.schedule <> '1,11,21,31,41,51 11-23 * * 1-5'
     or j.m <> '548dcf550d690790fd4e73f4d6afdda5' then
    raise exception 'alertas_06c: job 36 mudou (% / % / %): abortado', j.jobname, j.schedule, j.m;
  end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'public' and p.prosrc like '%warmup_tick%') then
    raise exception 'alertas_06c: há função em public que cita warmup_tick: abortado';
  end if;
  perform cron.unschedule(36);
  if exists (select 1 from cron.job where jobid = 36 or jobname = 'warmup_tick') then
    raise exception 'alertas_06c: o job continua agendado';
  end if;
end;
$a06c$;
