-- =============================================================================
-- alertas_01_bounce_categoria.test.sql — suíte da tarefa 1.0 de prd-alertas-acionaveis (motor).
--   ob_bounce_categoria (régua de bounce) e ob_email_bounces (base de eventos).
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu). Funções em alertas_01_bounce_categoria.sql.
--
-- >>> TERMINA SEMPRE EM ERRO DE PROPÓSITO: raise exception 'PLACAR {...}'. É o único jeito de o
--     execute_sql do MCP mostrar o resultado (raise notice não volta), e o raise ABORTA a transação:
--     nada do que o bloco grava (campanha, matrícula, envio e eventos de teste) fica no banco.
-- >>> SEM DELETE e sem tabela temporária: o execute_sql do MCP recusa qualquer bloco com DELETE.
-- >>> RECUSA O "ok" se não rodarem exatamente c_total asserções.
-- >>> LGPD: nenhum endereço real. Os casos usam o texto real de cada família de diagnóstico com os
--     endereços trocados por <email> ou por endereços .invalid inventados; os domínios citados nos
--     diagnósticos são de exemplo.
--
-- O QUE PROVA
--   A. Unitário (50): os 22 diagnósticos mais frequentes dos 30 dias até 06/11 (os 20 primeiros e os
--      empatados no 20º lugar), cada um com a categoria de contexto-e-decisoes.md (revista no review da
--      1.0: a expiração 5.4.3xx do Exchange do destinatário é outro), mais nulo, texto vazio, Undetermined,
--      MailboxFull e as bordas das regras (nome de domínio ou de endereço que não decide a categoria, IP que
--      não vira código 5.7, expiração sem DNS, DNS/conexão sem expiração, 5.4.3xx x expiração do Resend,
--      relay dentro da expiração, 5.4.310 sem expiração, ordem das regras).
--      Identificadores e domínios dos casos são sintéticos (RFC 2606: .example/.invalid; IPs de teste).
--   B. Propriedades (5): corpo no ar é o publicado (md5 de prosrc), immutable, grants só service_role,
--      security definer + search_path.
--   C. Integração (15): fixture com um envio do motor e um envio de fora do motor (formato antigo do
--      payload), ambos com bounce, mais um bounce fora da janela, um diagnosticCode [null], um bounce no
--      formato antigo cuja categoria depende do diagnosticCode em TEXTO e um evento que não é bounce.
--      Confere campanha, domínio, categoria, caixa, janela [p_desde, p_ate).
--   J. Janela (3): p_desde nulo, p_ate nulo e janela invertida dão erro 22023, não conjunto vazio.
--   D. Contagens independentes (5): total de 7 e 30 dias, envios com campanha e contagem por campanha de
--      7 dias contra consultas diretas em email_events/email_outbox (a D04 resolve a campanha por subconsulta
--      escalar, sem a junção da função); 90 dias sem categoria nula.
--   E. Custo (1): ob_email_bounces(now() - 7 dias) abaixo de 500 ms, A QUENTE. O frio (1ª chamada com as
--      páginas fora do cache) não é forçável dentro da suíte: está medido no cabeçalho do .sql.
--   O placar traz também, só para leitura, as contagens por categoria de 30 e 90 dias e a fração outro.
--
-- COMO RODAR: num único envio pelo execute_sql. Para provar que rodou ESTE arquivo, use o envelope que
--   lê os bytes salvos e devolve o md5 junto do placar (ver alertas_01_bounce_categoria.sql, PROVAS).
-- =============================================================================
do $suite$
declare
  c_total   constant int  := 79;
  c_md5_cat constant text := '0b00db0a56c8a528cb9c69caf87857cb';
  c_md5_bnc constant text := '5ad0a0cb04f6196bcb24e85cf41ecbdd';
  v_n       int := 0;
  v_falhas  text[] := '{}';
  v_got     text;
  r         record;
  -- fixture
  v_sender  uuid; v_caixa_motor text;
  v_camp uuid; v_seq uuid; v_step uuid;
  v_lead uuid := gen_random_uuid(); v_enr uuid := gen_random_uuid();
  v_msg_motor text := 'fx-alertas01-motor-' || gen_random_uuid()::text;
  v_ev1 uuid := gen_random_uuid(); v_ev2 uuid := gen_random_uuid(); v_ev3 uuid := gen_random_uuid();
  v_ev4 uuid := gen_random_uuid(); v_ev5 uuid := gen_random_uuid(); v_ev6 uuid := gen_random_uuid();
  v_ts1 timestamptz := now() - interval '1 hour';
  b1 record; b2 record; b5 record; b6 record;
  v_d7 timestamptz := now() - interval '7 days';
  v_d30 timestamptz := now() - interval '30 days';
  v_a bigint; v_b bigint; v_ja jsonb; v_jb jsonb;
  v_t0 timestamptz; v_ms numeric;
  v_cat30 jsonb; v_cat90 jsonb; v_outro90 numeric;
begin
  -- ============================ A. UNITÁRIO ===================================
  for r in
    select * from (values
      -- os 22 mais frequentes de 30 dias (contagem em 30 dias até 06/11 03h UTC)
      ('C01 [156] expirou + Unable to lookup DNS', 'Transient'::text, 'General'::text,
       'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for morto.example>'::text,
       'invalido_dominio'::text),
      ('C02 [92] expirou + Failed to establish connection', 'Transient', 'General',
       'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.1 Failed to establish connection>',
       'invalido_dominio'),
      ('C03 [47] Permanent 5.4.1 Access denied', 'Permanent', 'General',
       'smtp; 550 5.4.1 Recipient address rejected: Access denied. For more information see https://aka.ms/EXOSmtpErrors [XX0PEPF00000000.namprd00.prod.outlook.com 2026-01-01T00:00:00.000Z 0000000000000000]',
       'invalido_inexistente'),
      ('C04 [43] permanent failure (<email>:blocked)', 'Transient', 'General',
       'smtp; 550 permanent failure for one or more recipients (ana@exemplo.invalid:blocked)',
       'bloqueio'),
      ('C05 [41] Mimecast Blocked Senders', 'Transient', 'General',
       'smtp; 550 Rejected by header based manually Blocked Senders: <email> - https://community.mimecast.com/docs/DOC-1369#550 [AAAAAAAAAAAAAAAAAAAAAA.us00]',
       'bloqueio'),
      ('C06 [32] 5.4.14 Hop count exceeded', 'Transient', 'General',
       'smtp;554 5.4.14 Hop count exceeded - possible mail loop ATTR34 [XX0PEPF00000000.namprd00.prod.outlook.com 2026-01-01T00:00:00.000Z 0000000000000000]',
       'outro'),
      ('C07 [26] Permanent Gmail does not exist (sem código)', 'Permanent', 'General',
       'smtp; The email account that you tried to reach does not exist. Please try double-checking the recipient''s email address for typos or unnecessary spaces. For more information, go to https://support.google.com/mail/?p=NoSuchUser',
       'invalido_inexistente'),
      ('C08 [24] Permanent 550-5.1.1 does not exist', 'Permanent', 'General',
       'smtp; 550-5.1.1 The email account that you tried to reach does not exist. Please try550-5.1.1 double-checking the recipient''s email address for typos or550-5.1.1 unnecessary spaces. For more information, go to550 5.1.1  https://support.google.com/mail/?p=NoSuchUser',
       'invalido_inexistente'),
      ('C09 [24] Permanent 550-5.2.1 inactive', 'Permanent', 'General',
       'smtp; 550-5.2.1 The email account that you tried to reach is inactive. For more550-5.2.1 information, go to550 5.2.1  https://support.google.com/mail/?p=DisabledUser',
       'invalido_inexistente'),
      ('C10 [21] policy that prohibited (sem código)', 'Transient', 'General',
       'smtp; The user or domain that you are sending to (or from) has a policy that prohibited the mail that you sent. Please contact your domain administrator for further details. For more information, go to https://support.google.com/a/answer/172179',
       'bloqueio'),
      ('C11 [19] 5.7.1 TRANSPORT.RULES.RejectMessage', 'Transient', 'General',
       'smtp;550 5.7.1 TRANSPORT.RULES.RejectMessage; the message was rejected by organization policy',
       'bloqueio'),
      ('C12 [16] Permanent 5.1.10 RecipientNotFound', 'Permanent', 'General',
       'smtp;550 5.1.10 RESOLVER.ADR.RecipientNotFound; Recipient <email> not found by SMTP address lookup',
       'invalido_inexistente'),
      ('C13 [15] 5.4.317 Exchange do destinatário: expirou, cannot connect (domínio vivo)', 'Transient', 'General',
       'smtp;550 5.4.317 Message expired, cannot connect to remote server',
       'outro'),
      ('C14 [13] Transient sem diagnóstico', 'Transient', 'General', null,
       'outro'),
      ('C15 [11] Permanent 5.1.1 User Unknown', 'Permanent', 'General',
       'smtp; 550 5.1.1 User Unknown',
       'invalido_inexistente'),
      ('C16 [10] 5.4.12 Hop count exceeded (endereço no texto)', 'Transient', 'General',
       'smtp;554 5.4.12 SMTP; Hop count exceeded - possible mail loop detected on message id <blocked.policy@exemplo.invalid>',
       'outro'),
      ('C17 [9] 5.7.134 SenderNotAuthenticatedForMailbox', 'Transient', 'General',
       'smtp;550 5.7.134 RESOLVER.RST.SenderNotAuthenticatedForMailbox; authentication required; Delivery restriction check failed because the sender was not authenticated when sending to this mailbox',
       'bloqueio'),
      ('C18 [9] Permanent sem diagnóstico', 'Permanent', 'General', null,
       'invalido_inexistente'),
      ('C19 [7] ContentRejected High probability of spam', 'Transient', 'ContentRejected',
       'smtp; 550 High probability of spam',
       'bloqueio'),
      ('C20 [5] 5.7.129 RestrictedToRecipientsPermission', 'Transient', 'General',
       'smtp;550 5.7.129 RESOLVER.RST.RestrictedToRecipientsPermission; not authorized to send to recipient because the sender isn''t on the recipient''s list of senders to accept mail from',
       'bloqueio'),
      ('C21 [5] 550-5.7.1 policy that prohibited', 'Transient', 'General',
       'smtp; 550-5.7.1 The user or domain that you are sending to (or from) has a policy that550-5.7.1 prohibited the mail that you sent. Please contact your domain550-5.7.1 administrator for further details.',
       'bloqueio'),
      ('C22 [5] 5.4.315 Exchange do destinatário: expirou, connection timed out (domínio vivo)', 'Transient', 'General',
       'smtp;550 5.4.315 Message expired, connection timed out',
       'outro'),
      -- obrigatórios da tarefa
      ('E01 tudo nulo', null, null, null, 'outro'),
      ('E02 texto vazio', '', '', '', 'outro'),
      ('E03 Undetermined sem diagnóstico', 'Undetermined', 'Undetermined', null, 'outro'),
      ('E04 MailboxFull 5.2.2', 'Transient', 'MailboxFull',
       'smtp; 552-5.2.2 The recipient''s inbox is out of storage space and inactive. Please552-5.2.2 direct the recipient to552 5.2.2  https://support.google.com/mail/?p=OverQuotaPerm',
       'outro'),
      -- bordas das regras
      ('E05 type em caixa e espaço diferentes', '  PERMANENT ', 'general', 'smtp; 550 5.1.1 User Unknown', 'invalido_inexistente'),
      ('E06 domínio com palavra de bloqueio não vira bloqueio', 'Transient', 'General',
       'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for blocked-spam-policy.example>',
       'invalido_dominio'),
      ('E07 endereço com palavra de bloqueio não vira bloqueio (5.1.1 Transient)', 'Transient', 'General',
       'smtp; 554 5.1.1 <spam.filter@exemplo.invalid>: Recipient address rejected: undeliverable address: Mailbox might be disabled, full, or may not exist on the server. Reason: JFE000000',
       'invalido_inexistente'),
      ('E08 5.4.310 DNS domain does not exist SEM expiração (domínio com entregas)', 'Transient', 'General',
       'smtp;550 5.4.310 DNS domain hybrid.vivo.example does not exist [Message=InfoDomainNonexistent] [LastAttemptedServerName=hybrid.vivo.example] [XX0PEPF00000000.namprd00.prod.outlook.com 2026-01-01T00:00:00.000Z 0000000000000000]',
       'outro'),
      ('E09 expirou + 4.7.1 Relay access denied = bloqueio, não domínio', 'Transient', 'General',
       'smtp; 554 4.4.7 Message expired: unable to deliver in 840 minutes.<454 4.7.1 <ana@exemplo.invalid>: Relay access denied>',
       'bloqueio'),
      ('E10 expirou + Connection closed unexpectedly (servidor respondeu)', 'Transient', 'General',
       'smtp; 554 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.2 Connection closed unexpectedly>',
       'outro'),
      ('E11 expirou + Could not find a mail server (sem MX)', 'Transient', 'General',
       'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<451 4.4.4 Unknown mail server. Could not find a mail server for sem-mx.example>',
       'invalido_dominio'),
      ('E12 expirou + lookup DNS com nome vazio', 'Transient', 'General',
       'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for >',
       'invalido_dominio'),
      ('E13 relay sem 5.7 (SMTP Authentication), com IP de teste', 'Transient', 'General',
       'smtp; 550-Please turn on SMTP Authentication in your mail client. 550-a00-00.smtp-out.amazonses.com [198.51.100.57]:40000 is not permitted to550 relay through this server without authentication.',
       'outro'),
      ('E14 IP 10.5.7.3 não é código 5.7.x', 'Transient', 'General',
       'smtp; 451 Temporary local problem at 10.5.7.3, try later',
       'outro'),
      ('E15 expirou sem motivo (5.4.7 exceeded max time)', 'Transient', 'General',
       'smtp; 554 5.4.7 [internal] exceeded max time without delivery',
       'outro'),
      ('E16 ContentRejected sem diagnóstico', 'Transient', 'ContentRejected', null, 'bloqueio'),
      ('E17 Undetermined com 5.7.1 = bloqueio (regra 5 não exige Transient)', 'Undetermined', 'Undetermined',
       'smtp; 550 5.7.1 blocked', 'bloqueio'),
      ('E18 type nulo + expirou/DNS = outro (regra 4 exige Transient)', null, null,
       'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for exemplo.example>',
       'outro'),
      ('E19 URL listada (invaluement)', 'Transient', 'General',
       'smtp; 550 A URL in this email (resend-clicks-a . com) is listed on https://www.invaluement.com/lookup/?item=resend-clicks-a.com',
       'bloqueio'),
      ('E20 5.7.509 DMARC do remetente', 'Transient', 'General',
       'smtp;550 5.7.509 Access denied, sending domain lubysoftware.com does not pass DMARC verification and has a DMARC policy of reject.',
       'bloqueio'),
      ('E21 Permanent com texto de expiração = inexistente (regra 1 primeiro)', 'Permanent', 'General',
       'smtp; 554 4.4.7 Message expired: unable to deliver in 840 minutes.<451 4.4.4 Mail received as unauthenticated, incoming to a recipient domain configured in a hosted tenant which has no mail-enabled subscriptions.>',
       'invalido_inexistente'),
      ('E22 MailboxFull com 5.7 no texto continua outro (regra 2 antes da 5)', 'Transient', 'MailboxFull',
       'smtp; 552 5.7.1 mailbox full', 'outro'),
      ('E23 5.1.10 sem código vizinho (Transient)', 'Transient', 'General',
       'smtp;550 5.1.10 RESOLVER.ADR.RecipientNotFound; Recipient not found by SMTP address lookup',
       'invalido_inexistente'),
      ('E24 5.1.100 não é 5.1.10', 'Transient', 'General', 'smtp; 550 5.1.100 unknown', 'outro'),
      ('E25 falha de conexão SEM expiração não é domínio (o Resend ainda não desistiu)', 'Transient', 'General',
       'smtp; 421 4.4.1 Failed to establish connection, will retry', 'outro'),
      ('E26 5.4.316 Exchange do destinatário: expirou, connection refused', 'Transient', 'General',
       'smtp;550 5.4.316 Message expired, connection refused', 'outro'),
      ('E27 5.4.312 Exchange do destinatário: expirou, DNS query failed', 'Transient', 'General',
       'smtp;550 5.4.312 Message expired, DNS query failed', 'outro'),
      ('E28 a mesma frase na expiração do Resend continua domínio (connection timed out)', 'Transient', 'General',
       'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.2 Connection timed out>',
       'invalido_dominio')
    ) t(caso, tp, st, diag, esperado)
  loop
    v_n := v_n + 1;
    v_got := public.ob_bounce_categoria(r.tp, r.st, r.diag);
    if v_got is distinct from r.esperado then
      v_falhas := v_falhas || format('%s: deu %s, esperado %s', r.caso, coalesce(v_got, 'NULL'), r.esperado);
    end if;
  end loop;

  -- ============================ B. PROPRIEDADES ===============================
  v_n := v_n + 1;
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_bounce_categoria(text,text,text)'::regprocedure) <> c_md5_cat
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_email_bounces(timestamptz,timestamptz)'::regprocedure) <> c_md5_bnc then
    v_falhas := v_falhas || 'P01 corpo no ar diferente do publicado (md5 de prosrc)'::text;
  end if;
  v_n := v_n + 1;
  if (select provolatile from pg_proc where oid = 'public.ob_bounce_categoria(text,text,text)'::regprocedure) <> 'i' then
    v_falhas := v_falhas || 'P02 ob_bounce_categoria não é immutable'::text;
  end if;
  v_n := v_n + 1;
  if has_function_privilege('anon', 'public.ob_bounce_categoria(text,text,text)', 'execute')
     or has_function_privilege('authenticated', 'public.ob_bounce_categoria(text,text,text)', 'execute')
     or not has_function_privilege('service_role', 'public.ob_bounce_categoria(text,text,text)', 'execute') then
    v_falhas := v_falhas || 'P03 grants de ob_bounce_categoria fora do padrão (só service_role)'::text;
  end if;
  v_n := v_n + 1;
  if has_function_privilege('anon', 'public.ob_email_bounces(timestamptz,timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'public.ob_email_bounces(timestamptz,timestamptz)', 'execute')
     or not has_function_privilege('service_role', 'public.ob_email_bounces(timestamptz,timestamptz)', 'execute') then
    v_falhas := v_falhas || 'P04 grants de ob_email_bounces fora do padrão (só service_role)'::text;
  end if;
  v_n := v_n + 1;
  if not (select prosecdef and provolatile = 's' and proconfig = array['search_path=public']
            from pg_proc where oid = 'public.ob_email_bounces(timestamptz,timestamptz)'::regprocedure) then
    v_falhas := v_falhas || 'P05 ob_email_bounces sem security definer/stable/search_path=public'::text;
  end if;

  -- ============================ C. INTEGRAÇÃO =================================
  -- caixa real só como referência da FK de email_outbox: nada nela é alterado.
  select id, lower(from_email) into v_sender, v_caixa_motor
    from public.email_senders where from_email like '%@%' order by created_at, id limit 1;
  if v_sender is null then raise exception 'SETUP: nenhuma caixa em email_senders para referência'; end if;

  insert into public.ob_campaigns (name, status) values ('_alertas01_fx', 'paused') returning id into v_camp;
  insert into public.ob_sequences (campaign_id) values (v_camp) returning id into v_seq;
  insert into public.ob_steps (sequence_id, type) values (v_seq, 'email') returning id into v_step;
  insert into public.ob_leads (id, first_name, email) values (v_lead, 'Fx', 'fx-motor@alertas01-motor.invalid');
  insert into public.ob_enrollments (id, lead_id, campaign_id, sequence_id, assigned_email_sender_id, status)
  values (v_enr, v_lead, v_camp, v_seq, v_sender, 'completed');
  insert into public.email_outbox (ob_enrollment_id, ob_step_id, lead_id, sender_id, lead_email,
                                   subject_rendered, body_rendered, resend_email_id, status, sent_at)
  values (v_enr, v_step, v_lead, v_sender, 'fx-motor@alertas01-motor.invalid',
          'fx', 'fx', v_msg_motor, 'bounced_soft', now() - interval '3 hours');

  -- ev1: envio do MOTOR, formato atual, destinatário "Nome <End@Dominio>" em maiúsculas, remetente do evento
  --      diferente da caixa (a caixa tem de vir de email_outbox.sender_id).
  insert into public.email_events (id, provider, event_type, provider_message_id, email_to, email_from, payload, created_at)
  values (v_ev1, 'resend', 'email.bounced', v_msg_motor, 'Fulano Teste <FX-Motor@Alertas01-Motor.INVALID>',
          'nao-usar@alertas01-evento.invalid',
          jsonb_build_object('type', 'email.bounced', 'data', jsonb_build_object(
            'to', jsonb_build_array('FX-Motor@Alertas01-Motor.INVALID'),
            'bounce', jsonb_build_object('type', 'Transient', 'subType', 'General',
              'diagnosticCode', jsonb_build_array('smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for alertas01-motor.invalid>'),
              'message', 'fixture'))),
          v_ts1);
  -- ev2: FORA do motor (sem email_outbox), formato ANTIGO (bounce.* na raiz, diagnosticCode em texto),
  --      sem email_to (domínio sai de payload.to).
  insert into public.email_events (id, provider, event_type, provider_message_id, email_to, email_from, payload, created_at)
  values (v_ev2, 'resend', 'email.bounced', 'fx-alertas01-fora-' || gen_random_uuid()::text, null,
          'Equipe <Caixa-Fora@Alertas01-Caixa.INVALID>',
          jsonb_build_object('type', 'email.bounced', 'to', jsonb_build_array('fx-fora@Alertas01-Fora.Invalid'),
            'bounce', jsonb_build_object('type', 'Permanent', 'subType', 'General',
              'diagnosticCode', 'smtp; 550 5.1.1 User Unknown')),
          now() - interval '2 hours');
  -- ev3: fora da janela de 7 dias.
  insert into public.email_events (id, provider, event_type, provider_message_id, email_to, payload, created_at)
  values (v_ev3, 'resend', 'email.bounced', 'fx-alertas01-velho-' || gen_random_uuid()::text, 'fx-velho@alertas01-velho.invalid',
          jsonb_build_object('type', 'email.bounced', 'data', jsonb_build_object('bounce',
            jsonb_build_object('type', 'Transient', 'subType', 'General', 'diagnosticCode', jsonb_build_array('smtp; 550 blocked')))),
          now() - interval '8 days');
  -- ev4: não é bounce.
  insert into public.email_events (id, provider, event_type, provider_message_id, email_to, payload, created_at)
  values (v_ev4, 'resend', 'email.delivered', v_msg_motor, 'fx-motor@alertas01-motor.invalid',
          '{"type":"email.delivered"}'::jsonb, v_ts1);
  -- ev5: diagnosticCode [null] (forma real de 86 bounces).
  insert into public.email_events (id, provider, event_type, provider_message_id, email_to, payload, created_at)
  values (v_ev5, 'resend', 'email.bounced', 'fx-alertas01-nulo-' || gen_random_uuid()::text, 'fx-nulo@alertas01-nulo.invalid',
          jsonb_build_object('type', 'email.bounced', 'data', jsonb_build_object('bounce',
            jsonb_build_object('type', 'Transient', 'subType', 'General', 'diagnosticCode', jsonb_build_array(null)))),
          now() - interval '30 minutes');
  -- ev6: formato ANTIGO com Transient: a categoria só sai certa se o diagnosticCode em TEXTO for lido
  --      (no ev2 a regra 1, Permanent, decide antes de olhar o diagnóstico).
  insert into public.email_events (id, provider, event_type, provider_message_id, email_to, payload, created_at)
  values (v_ev6, 'resend', 'email.bounced', 'fx-alertas01-antigo-' || gen_random_uuid()::text, 'fx-antigo@alertas01-antigo.invalid',
          jsonb_build_object('type', 'email.bounced',
            'bounce', jsonb_build_object('type', 'Transient', 'subType', 'General',
              'diagnosticCode', 'smtp; 550 5.7.1 blocked')),
          now() - interval '45 minutes');

  v_t0 := clock_timestamp();
  select count(*) into v_a from public.ob_email_bounces(v_d7) x where x.event_id in (v_ev1, v_ev2, v_ev3, v_ev4, v_ev5, v_ev6);
  v_ms := round(extract(epoch from clock_timestamp() - v_t0) * 1000, 1);
  v_n := v_n + 1;
  if v_a <> 4 then v_falhas := v_falhas || format('I01 fixture em 7 dias: %s linhas, esperado 4 (ev1, ev2, ev5, ev6)', v_a); end if;

  select * into b1 from public.ob_email_bounces(v_d7) x where x.event_id = v_ev1;
  select * into b2 from public.ob_email_bounces(v_d7) x where x.event_id = v_ev2;
  select * into b5 from public.ob_email_bounces(v_d7) x where x.event_id = v_ev5;
  select * into b6 from public.ob_email_bounces(v_d7) x where x.event_id = v_ev6;
  v_n := v_n + 1;
  if b1.campaign_id is distinct from v_camp then v_falhas := v_falhas || 'I02 ev1 (motor) sem a campanha da fixture'::text; end if;
  v_n := v_n + 1;
  if b1.dominio is distinct from 'alertas01-motor.invalid' then v_falhas := v_falhas || format('I03 ev1 domínio %s', b1.dominio); end if;
  v_n := v_n + 1;
  if b1.categoria is distinct from 'invalido_dominio' then v_falhas := v_falhas || format('I04 ev1 categoria %s', b1.categoria); end if;
  v_n := v_n + 1;
  if b1.caixa is distinct from v_caixa_motor or b1.ts is distinct from v_ts1 then
    v_falhas := v_falhas || 'I05 ev1 caixa não é a de email_outbox.sender_id (ou ts errado)'::text;
  end if;
  v_n := v_n + 1;
  if b2.event_id is null or b2.campaign_id is not null then v_falhas := v_falhas || 'I06 ev2 (fora do motor) ausente ou com campanha'::text; end if;
  v_n := v_n + 1;
  if b2.dominio is distinct from 'alertas01-fora.invalid' then v_falhas := v_falhas || format('I07 ev2 domínio %s (payload.to do formato antigo)', b2.dominio); end if;
  v_n := v_n + 1;
  if b2.categoria is distinct from 'invalido_inexistente' then v_falhas := v_falhas || format('I08 ev2 categoria %s (bounce.* na raiz)', b2.categoria); end if;
  v_n := v_n + 1;
  if b2.caixa is distinct from 'caixa-fora@alertas01-caixa.invalid' then v_falhas := v_falhas || format('I09 ev2 caixa %s (remetente do evento)', b2.caixa); end if;
  v_n := v_n + 1;
  if b5.categoria is distinct from 'outro' or b5.dominio is distinct from 'alertas01-nulo.invalid' then
    v_falhas := v_falhas || format('I10 ev5 diagnosticCode [null]: %s / %s', b5.categoria, b5.dominio);
  end if;
  v_n := v_n + 1;
  if exists (select 1 from public.ob_email_bounces(v_d7) x where x.event_id = v_ev3)
     or not exists (select 1 from public.ob_email_bounces(now() - interval '9 days') x where x.event_id = v_ev3) then
    v_falhas := v_falhas || 'I11 ev3 (8 dias) não respeita p_desde'::text;
  end if;
  v_n := v_n + 1;
  if exists (select 1 from public.ob_email_bounces(v_d7, v_ts1) x where x.event_id = v_ev1)
     or not exists (select 1 from public.ob_email_bounces(v_d7, v_ts1 + interval '1 microsecond') x where x.event_id = v_ev1) then
    v_falhas := v_falhas || 'I12 p_ate não é exclusivo'::text;
  end if;
  v_n := v_n + 1;
  if exists (select 1 from public.ob_email_bounces(v_d7) x where x.event_id = v_ev4) then
    v_falhas := v_falhas || 'I13 evento que não é bounce entrou'::text;
  end if;
  v_n := v_n + 1;
  if exists (select 1 from public.ob_email_bounces(now() - interval '90 days') x
              where x.dominio like '%@%' or x.dominio <> lower(x.dominio) or x.caixa <> lower(x.caixa)) then
    v_falhas := v_falhas || 'I14 domínio com @ ou fora de minúsculas (LGPD: só o domínio)'::text;
  end if;
  v_n := v_n + 1;
  if b6.categoria is distinct from 'bloqueio' or b6.campaign_id is not null then
    v_falhas := v_falhas || format('I15 ev6 (formato antigo, Transient, diagnóstico em texto): %s', b6.categoria);
  end if;

  -- ============================ J. JANELA =====================================
  v_n := v_n + 1;
  begin
    perform 1 from public.ob_email_bounces(null::timestamptz);
    v_falhas := v_falhas || 'J01 p_desde nulo não deu erro (conjunto vazio em silêncio)'::text;
  exception when invalid_parameter_value then
    if sqlerrm not like 'ob_email_bounces: janela inválida%' then v_falhas := v_falhas || format('J01 mensagem: %s', sqlerrm); end if;
  end;
  v_n := v_n + 1;
  begin
    perform 1 from public.ob_email_bounces(v_d7, null::timestamptz);
    v_falhas := v_falhas || 'J02 p_ate nulo não deu erro (conjunto vazio em silêncio)'::text;
  exception when invalid_parameter_value then
    if sqlerrm not like 'ob_email_bounces: janela inválida%' then v_falhas := v_falhas || format('J02 mensagem: %s', sqlerrm); end if;
  end;
  v_n := v_n + 1;
  begin
    perform 1 from public.ob_email_bounces(now(), now() - interval '1 day');
    v_falhas := v_falhas || 'J03 janela invertida não deu erro (conjunto vazio em silêncio)'::text;
  exception when invalid_parameter_value then
    if sqlerrm not like 'ob_email_bounces: janela inválida%' then v_falhas := v_falhas || format('J03 mensagem: %s', sqlerrm); end if;
  end;

  -- ======================= D. CONTAGENS INDEPENDENTES ==========================
  select count(*) into v_a from public.ob_email_bounces(v_d7);
  select count(*) into v_b from public.email_events e
   where e.event_type = 'email.bounced' and e.created_at >= v_d7 and e.created_at < now();
  v_n := v_n + 1;
  if v_a <> v_b then v_falhas := v_falhas || format('D01 total 7 dias: função %s, direto %s', v_a, v_b); end if;

  select count(*) into v_a from public.ob_email_bounces(v_d30);
  select count(*) into v_b from public.email_events e
   where e.event_type = 'email.bounced' and e.created_at >= v_d30 and e.created_at < now();
  v_n := v_n + 1;
  if v_a <> v_b then v_falhas := v_falhas || format('D02 total 30 dias: função %s, direto %s', v_a, v_b); end if;

  select count(*) into v_a from public.ob_email_bounces(v_d7) x where x.campaign_id is not null;
  select count(*) into v_b from public.email_events e
   where e.event_type = 'email.bounced' and e.created_at >= v_d7 and e.created_at < now()
     and exists (select 1 from public.email_outbox o where o.resend_email_id = e.provider_message_id);
  v_n := v_n + 1;
  if v_a <> v_b then v_falhas := v_falhas || format('D03 com campanha 7 dias: função %s, direto %s', v_a, v_b); end if;

  select coalesce(jsonb_object_agg(cid, n), '{}') into v_ja
    from (select x.campaign_id::text cid, count(*) n from public.ob_email_bounces(v_d7) x
           where x.campaign_id is not null group by 1) s;
  -- caminho independente: sem junção; a campanha de cada evento sai de subconsultas escalares (que também
  -- dariam erro se a chave casasse mais de um envio).
  select coalesce(jsonb_object_agg(c.cid, c.n), '{}') into v_jb
    from (select q.cid, count(*) n
            from (select (select en.campaign_id::text
                            from public.ob_enrollments en
                           where en.id = (select o.ob_enrollment_id from public.email_outbox o
                                           where o.resend_email_id = e.provider_message_id)) as cid
                    from public.email_events e
                   where e.event_type = 'email.bounced' and e.created_at >= v_d7 and e.created_at < now()) q
           where q.cid is not null group by 1) c;
  v_n := v_n + 1;
  if v_ja <> v_jb or not (v_ja ? v_camp::text) then
    v_falhas := v_falhas || 'D04 contagem por campanha (7 dias) diferente do caminho por subconsulta escalar'::text;
  end if;

  v_n := v_n + 1;
  if exists (select 1 from public.ob_email_bounces(now() - interval '90 days') x
              where x.categoria is null
                 or x.categoria not in ('invalido_inexistente', 'invalido_dominio', 'bloqueio', 'outro')) then
    v_falhas := v_falhas || 'D05 categoria nula ou fora das 4 em 90 dias'::text;
  end if;

  -- ============================ E. CUSTO ======================================
  v_n := v_n + 1;
  if v_ms >= 500 then v_falhas := v_falhas || format('T01 7 dias a quente em %s ms (limite 500)', v_ms); end if;

  -- ============================ PLACAR ========================================
  select jsonb_object_agg(categoria, n) into v_cat30
    from (select x.categoria, count(*) n from public.ob_email_bounces(v_d30) x
           where x.event_id not in (v_ev1, v_ev2, v_ev5, v_ev6) group by 1) s;
  select jsonb_object_agg(categoria, n), round(100.0 * sum(n) filter (where categoria = 'outro') / sum(n), 2)
    into v_cat90, v_outro90
    from (select x.categoria, count(*) n from public.ob_email_bounces(now() - interval '90 days') x
           where x.event_id not in (v_ev1, v_ev2, v_ev3, v_ev5, v_ev6) group by 1) s;

  raise exception 'PLACAR %', jsonb_build_object(
    'ok', cardinality(v_falhas) = 0 and v_n = c_total,
    'asserts', v_n, 'esperadas', c_total,
    'falhas', to_jsonb(v_falhas),
    'ms_7d_quente', v_ms,
    'categorias_30d', v_cat30,
    'categorias_90d', v_cat90,
    'outro_90d_pct', v_outro90,
    'md5_prosrc', jsonb_build_object('ob_bounce_categoria', c_md5_cat, 'ob_email_bounces', c_md5_bnc),
    'relogio', clock_timestamp());
end
$suite$;
