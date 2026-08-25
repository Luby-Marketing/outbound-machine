-- ═══════════════════════════════════════════════════════════════════════════
-- outbound_events — feed UNIPILE do nosso lado  (aplicada 2026-07-27, nearsmart)
-- ---------------------------------------------------------------------------
-- FASE 2 do item (c): mover a ingestão do outbound_events do worker n8n
-- ("Fluxo Outbound - Get Steps / outbound_events - supabase", id hVp0bAZL7GELHUrc)
-- para o nosso lado, p/ poder desligar os ramos legados do n8n (lemlist FICA — decisão da Karime).
--
-- COMO O n8n FUNCIONAVA: recebe webhook cru (resend/unipile/lemlist) → normaliza (JS) →
-- chama a RPC public.ingest_outbound_event(event jsonb) que JÁ mora no Supabase (insert + dedupe
-- ON CONFLICT (dedupe_key) DO NOTHING). Ou seja, a lógica de insert já era nossa; só a
-- recepção+normalização era no n8n.
--
-- LADO UNIPILE (feito aqui): o nosso unipile-webhook já grava TODO evento cru em li_webhook_raw.
-- Um TRIGGER em li_webhook_raw normaliza (MESMO dedupe_key do n8n → transição dedupe-safe) e
-- chama ingest_outbound_event. Cobre:
--   • message_received + is_sender  → linkedin_message_sent
--   • message_received + !is_sender → linkedin_replied
--   • new_relation                  → linkedin_invite_accepted  (event_ts CORRIGIDO, ver abaixo)
-- + o invite_sent vem do unipile-push v20 (nenhum webhook cobre; só o motor sabe do envio).
--
-- 🐛 FIX event_ts: o new_relation traz timestamp em EPOCH-MS (ex.: 1783608172000), as mensagens
-- em ISO. O nó do n8n hardcodava event_ts=null nos aceites (por isso 408 estavam NULL). Aqui:
-- epoch-ms → to_timestamp(/1000); ISO passa direto. + backfill dos 408 históricos.
--
-- ⚠️ GAP conhecido: o nosso unipile-webhook NÃO recebe `message_read` (li_webhook_raw só tem
-- message_received + new_relation). Logo `linkedin_opened` NÃO é coberto pelo nosso lado — só o
-- n8n (unipile-activities) recebe message_read. Para cobrir, adicionar message_read à assinatura
-- do webhook Unipile do nosso endpoint. Baixo valor/volume; deixado para depois.
--
-- ⚠️ LADO RESEND: NÃO migrado aqui. O nosso resend-webhook assina só 7 de 11 tipos (falta
-- email.sent/received/scheduled/suppressed) e ainda não chama ingest. Migrar = expandir a
-- assinatura + add ingest (ou uma edge dedicada). Item à parte.
--
-- Testado E2E em tx revertida (4 eventos + os 2 formatos de timestamp): PASS.
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.li_webhook_raw_ingest() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $fn$
DECLARE
  b jsonb := NEW.raw; ev text := COALESCE(NEW.event, NEW.raw->>'event');
  my_id text; sender_id text; i_am_sender boolean; etype text; li text; ddk text; v_ts text;
BEGIN
  IF b IS NULL OR ev IS NULL THEN RETURN NEW; END IF;
  -- timestamp robusto: epoch-ms (aceite) → timestamptz; ISO (mensagem) passa direto
  v_ts := CASE
    WHEN NULLIF(b->>'timestamp','') IS NULL THEN NULL
    WHEN (b->>'timestamp') ~ '^\d{10,}$'
      THEN to_timestamp((b->>'timestamp')::numeric / CASE WHEN length(b->>'timestamp') >= 12 THEN 1000.0 ELSE 1.0 END)::text
    ELSE b->>'timestamp' END;
  IF ev IN ('message_received','message_read') THEN
    my_id := b->'account_info'->>'user_id';
    sender_id := b->'sender'->>'attendee_provider_id';
    i_am_sender := (my_id IS NOT NULL AND sender_id IS NOT NULL AND my_id=sender_id);
    etype := CASE WHEN ev='message_read' THEN 'linkedin_opened'
                  WHEN i_am_sender THEN 'linkedin_message_sent' ELSE 'linkedin_replied' END;
    SELECT a->>'attendee_profile_url' INTO li
      FROM jsonb_array_elements(COALESCE(b->'attendees','[]'::jsonb)) a
      WHERE a->>'attendee_provider_id' IS DISTINCT FROM my_id LIMIT 1;
    li := COALESCE(li, b->'sender'->>'attendee_profile_url');
    ddk := 'unipile:' || CASE WHEN NULLIF(b->>'message_id','') IS NOT NULL
                THEN (b->>'message_id')||':'||ev
                ELSE array_to_string(array_remove(array_remove(ARRAY[ev,b->>'chat_id',b->>'account_id',b->>'timestamp'],NULL),''),'|') END;
    PERFORM public.ingest_outbound_event(jsonb_build_object(
      'provider','unipile','channel','linkedin','event_type',etype,'raw_event_type',ev,
      'event_ts', v_ts,'provider_event_id', b->>'message_id','provider_message_id', b->>'message_id',
      'campaign',NULL,'contact_email','','linkedin_url',li,'email_from',NULL,'email_to',NULL,'subject',NULL,
      'payload', b, 'dedupe_key', ddk));
  ELSIF ev='new_relation' THEN
    ddk := 'unipile:new_relation:'||COALESCE(b->>'account_id','')||':'||
           COALESCE(NULLIF(b->>'user_provider_id',''), b->>'user_public_identifier','');
    PERFORM public.ingest_outbound_event(jsonb_build_object(
      'provider','unipile','channel','linkedin','event_type','linkedin_invite_accepted','raw_event_type',ev,
      'event_ts', v_ts,'provider_event_id',NULL,'provider_message_id',NULL,
      'campaign',NULL,'contact_email','','linkedin_url', b->>'user_profile_url','email_from',NULL,'email_to',NULL,'subject',NULL,
      'payload', b, 'dedupe_key', ddk));
  END IF;
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN RAISE WARNING 'li_webhook_raw_ingest: %', SQLERRM; RETURN NEW;
END $fn$;

DROP TRIGGER IF EXISTS trg_li_webhook_raw_ingest ON public.li_webhook_raw;
CREATE TRIGGER trg_li_webhook_raw_ingest
  AFTER INSERT ON public.li_webhook_raw
  FOR EACH ROW EXECUTE FUNCTION public.li_webhook_raw_ingest();

-- backfill dos aceites históricos (event_ts NULL) a partir do epoch-ms do payload
UPDATE public.outbound_events
   SET event_ts = to_timestamp((payload->>'timestamp')::numeric / 1000.0)
 WHERE provider='unipile' AND event_type='linkedin_invite_accepted'
   AND event_ts IS NULL AND (payload->>'timestamp') ~ '^\d{10,}$';

-- + invite_sent: unipile-push v20 emite linkedin_invite_sent (dedupe_key unipile:invite_sent:<invitation_id>)
--   no caminho de envio de convite. Fonte da edge em v2/implementacoes/fase2/ (deploy via MCP).
