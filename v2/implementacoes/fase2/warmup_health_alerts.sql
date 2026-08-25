-- Fase 2: alerta de saúde do warm-up (detecção). A ENTREGA é via Discord
-- (edge warmup-alert -> DISCORD_WEBHOOK_URL, canal geral/BR).
--
-- warmup_health_alerts() retorna 0 linhas quando saudável. Problemas detectados:
--   (1) send_errors — erros de envio hoje por domínio (baseado em falha logada);
--   (2) engine_down — HÁ remetente devido agora (warmup_due_senders não-vazio) mas nenhum
--       envio saiu em 45min na janela útil (cron/edge/Resend parado).
--
-- ⚠️ FIX 29/07 — falso positivo do engine_down: a versão antiga olhava só "sem opens em 3h",
-- mas o warm-up CUMPRE a cota diária e para de propósito (aí warmup_due_senders fica vazio) —
-- disparava todo fim de dia. Agora exige trabalho devido. Removido também o 'stalled' por
-- domínio (mesma classe de falso positivo; falha REAL de envio já é pega pelo send_errors).
CREATE OR REPLACE FUNCTION public.warmup_health_alerts()
 RETURNS TABLE(severity text, domain text, reason text, detail text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select 'error'::text, d.domain, 'send_errors'::text,
         ('erros hoje: ' || d.erros_hoje)::text
    from warmup_health_by_domain d
   where coalesce(d.erros_hoje, 0) > 0

  union all
  select 'error'::text, '*'::text, 'engine_down'::text,
         'há warm-up devido mas nenhum envio em 45min (cron/edge/Resend parado?)'::text
   where extract(isodow from now()) between 1 and 5
     and extract(hour from now() at time zone 'UTC') between 14 and 23
     and exists (select 1 from warmup_due_senders(50))
     and not exists (
       select 1 from warmup_log
        where direction = 'open' and sent_at > now() - interval '45 minutes');
$function$;

REVOKE ALL ON FUNCTION public.warmup_health_alerts() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.warmup_health_alerts() TO service_role;

-- Guard: o ingest_outbound_event também pula e-mails com tag type=ops-alert
-- (migration ingest_outbound_event_skip_ops_alert). Isso era p/ o caminho de e-mail
-- do alerta; como a entrega final ficou no Discord, essa condição está DORMENTE
-- (nada emite ops-alert hoje) — mantida como rede caso volte o fallback por e-mail.
--
-- Cron: warmup_health_alert (jobid 37) = '0 14,16,18,20,22 * * 1-5', invoca a edge
-- warmup-alert via pg_net + segredo do Vault. Só posta quando há problema.
--   pausar: select cron.unschedule('warmup_health_alert');
--   testar canal: POST warmup-alert body {"test":true} (header x-li-secret).
