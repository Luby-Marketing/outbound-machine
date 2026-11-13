-- Desfaz alertas_12_ob5_revoke_ingest.sql: devolve o EXECUTE como estava antes de 2026-11-12.
grant execute on function public.ingest_outbound_event(jsonb) to public, anon, authenticated;
