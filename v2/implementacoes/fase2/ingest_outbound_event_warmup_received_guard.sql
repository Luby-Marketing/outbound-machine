-- ingest_outbound_event: guard de warm-up para o caminho email.received
--
-- CONTEXTO (28/07): depois que o cron warmup_tick entrou no ar, o outbound_events
-- passou a receber eventos "received" de warm-up (pool->pool). O guard antigo
-- pulava warm-up por (1) tag `warmup` no payload OU (2) provider_message_id in warmup_log.
-- AMBAS falham no caminho email.received do Resend:
--   1. o webhook de recebimento e um objeto NOVO (a resposta) -> NAO carrega a tag do envio;
--   2. o provider_message_id do evento recebido e um id de receiving novo, NAO o id de
--      envio gravado no warmup_log.
-- Resultado: 145 linhas de warm-up vazaram (24/07 -> 28/07). Sent/delivered/opened NAO
-- vazam (carregam tag+id do envio).
--
-- FIX: 3a condicao no guard — warm-up e SEMPRE trafego pool->pool. Se remetente E
-- destinatario estao no warmup_mailboxes, e warm-up interno. Resposta real de prospect
-- sempre vem de endereco externo (from NAO no pool), entao nunca e pulada.
-- Provado E2E: pool->pool -> {skipped:warmup}; externo->pool -> insere.
--
-- Limpeza das 145 ja vazadas (rodada junto):
--   with p as (select lower(address) a from warmup_mailboxes)
--   delete from outbound_events
--   where event_type='received' and channel='email'
--     and lower(email_from) in (select a from p)
--     and lower(email_to)   in (select a from p);

CREATE OR REPLACE FUNCTION public.ingest_outbound_event(event jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_email    text := lower(nullif(event->>'contact_email',''));
  v_linkedin text := nullif(event->>'linkedin_url','');
  v_person_id uuid;
  v_target_id uuid;
  v_id uuid;
BEGIN
  -- WARM-UP: nunca entra no outbound_events (isolamento no choke point compartilhado).
  IF (event->'payload'->'data'->'tags')::text ILIKE '%warmup%'
     OR (event->>'provider' = 'resend'
         AND event->>'provider_message_id' IS NOT NULL
         AND EXISTS (SELECT 1 FROM warmup_log WHERE resend_email_id = event->>'provider_message_id'))
     -- Caminho email.received: o webhook de recebimento NAO carrega a tag do envio
     -- nem o email_id do envio (traz um id de receiving novo). Warm-up e sempre
     -- trafego pool->pool; resposta real de prospect vem de endereco externo.
     OR (lower(nullif(event->>'email_from','')) IN (SELECT lower(address) FROM warmup_mailboxes)
         AND lower(nullif(event->>'email_to','')) IN (SELECT lower(address) FROM warmup_mailboxes)) THEN
    RETURN jsonb_build_object('id', null, 'skipped', 'warmup');
  END IF;

  SELECT id, company_id
    INTO v_person_id, v_target_id
  FROM people
  WHERE (v_email IS NOT NULL AND email = v_email)
     OR (v_email IS NULL AND v_linkedin IS NOT NULL AND linkedin_page = v_linkedin)
  LIMIT 1;

  INSERT INTO outbound_events (
    person_id, target_id, provider, channel, event_type, raw_event_type,
    event_ts, provider_event_id, provider_message_id, campaign,
    contact_email, linkedin_url, email_from, email_to, subject,
    payload, dedupe_key
  ) VALUES (
    v_person_id, v_target_id,
    event->>'provider',
    COALESCE(NULLIF(event->>'channel',''),'email'),
    event->>'event_type',
    event->>'raw_event_type',
    NULLIF(event->>'event_ts','')::timestamptz,
    event->>'provider_event_id',
    event->>'provider_message_id',
    event->>'campaign',
    v_email,
    v_linkedin,
    event->>'email_from',
    event->>'email_to',
    event->>'subject',
    COALESCE(event->'payload','{}'::jsonb),
    event->>'dedupe_key'
  )
  ON CONFLICT (dedupe_key) DO NOTHING
  RETURNING id INTO v_id;

  RETURN jsonb_build_object('id', v_id, 'deduped', v_id IS NULL);
END;
$function$;
