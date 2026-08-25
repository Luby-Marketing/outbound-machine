-- Fase 2b: sementes Gmail/Outlook RECEIVE-ONLY.
--
-- Diversidade de provedor: reputação de e-mail é POR PROVEDOR, então aquecer só entre os
-- nossos domínios não constrói reputação com Gmail/Outlook. As sementes são caixas EXTERNAS
-- (contas Gmail/Outlook da Karime) que RECEBEM o warm-up das nossas caixas.
--
-- SEM deploy de código: o warmup-send monta a lista de destinos com qualquer caixa
-- `enabled AND can_receive` do warmup_mailboxes (preferindo cross-domínio), então basta
-- inserir a semente com can_receive=true. can_send=false → nunca vira remetente
-- (warmup_due_senders exige can_send=true). warmup_sync_pool() só mexe em source='email_sender',
-- então as sementes persistem.
--
-- As respostas das sementes (bidirecional) ficam pra Fase 3 (IMAP). Se uma semente responder
-- mesmo assim, o guard pool->pool do ingest_outbound_event já ignora (from E to ∈ pool).
--
-- ⚠️ NÃO há cap por RECEPTOR: conforme o volume do warm-up sobe, as caixas pessoais recebem
-- um trickle crescente. Se incomodar, adicionar throttle de receptor no warmup-send.

INSERT INTO public.warmup_mailboxes (address, source, provider, can_send, can_receive, enabled)
VALUES
  ('karime.arriigo@gmail.com',  'external_seed', 'gmail',   false, true, true),
  ('karime.kumagai@gmail.com',  'external_seed', 'gmail',   false, true, true),
  ('karime.arrigo@hotmail.com', 'external_seed', 'outlook', false, true, true)
ON CONFLICT (address) DO UPDATE
  SET source='external_seed', can_send=false, can_receive=true, enabled=true,
      provider=excluded.provider, updated_at=now();

-- Adicionar mais sementes depois = repetir o mesmo INSERT com os novos endereços.
