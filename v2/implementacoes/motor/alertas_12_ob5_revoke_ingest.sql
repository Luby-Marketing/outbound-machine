-- Tarefa 12.0 / K11.3 (OB5), aprovada pela Karime em 2026-11-12 ("Sim, os dois").
-- O ingest_outbound_event(jsonb) é SECURITY DEFINER e podia ser executado por PUBLIC, anon e authenticated: com a
-- chave pública dos sites dava para forjar eventos em outbound_events e cegar o lado (A) do resend_webhook_parado.
-- Chamadores legítimos (medido em 12/11): as edges resend-webhook e unipile-push com a chave secreta (service_role;
-- 1.361 chamadas em 24 h, todas com ela) e o gatilho li_webhook_raw_ingest (SECURITY DEFINER, dono postgres, não
-- depende deste grant). Nenhum chamador anon/authenticated.
-- Só tira permissão; o corpo (md5 5db1047a…) não muda. Desfazer: alertas_12_ob5_rollback.sql.
revoke execute on function public.ingest_outbound_event(jsonb) from public, anon, authenticated;
grant execute on function public.ingest_outbound_event(jsonb) to service_role;
