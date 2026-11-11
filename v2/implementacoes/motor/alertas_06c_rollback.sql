-- =============================================================================
-- alertas_06c_rollback  |  religa o warm-up de e-mail desagendado pela alertas_06c (09/11/2026)
--
-- Recria o job `warmup_tick` com a agenda e o comando de antes (md5 do comando 548dcf550d690790fd4e73f4d6afdda5).
-- O jobid novo NÃO será 36. Religar o cron não faz o warm-up enviar: as caixas seguem `warmup_mailboxes.enabled
-- = false` desde 28/09; ligar caixa é decisão à parte. Sem segredo no texto: o comando lê LI_PUSH_SECRET do Vault.
-- =============================================================================
do $a06crb$
declare
  v_cmd constant text := $cmd$
  select net.http_post(
    url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/warmup-send',
    headers := jsonb_build_object('Content-Type','application/json','x-li-secret',
               (select decrypted_secret from vault.decrypted_secrets where name='LI_PUSH_SECRET')),
    body := jsonb_build_object('limit', 15),
    timeout_milliseconds := 120000);
$cmd$;
begin
  if md5(v_cmd) <> '548dcf550d690790fd4e73f4d6afdda5' then
    raise exception 'alertas_06c_rollback: o comando no arquivo não é o original (md5 %)', md5(v_cmd);
  end if;
  if exists (select 1 from cron.job where jobname = 'warmup_tick') then
    raise exception 'alertas_06c_rollback: warmup_tick já está agendado';
  end if;
  perform cron.schedule('warmup_tick', '1,11,21,31,41,51 11-23 * * 1-5', v_cmd);
end;
$a06crb$;
