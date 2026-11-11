-- =============================================================================
-- alertas_06b_sonda_cano_proprio  |  tarefa 6.0 de prd-alertas-acionaveis — ajustes do review (6_task_review.md)
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). Parte do estado publicado pela alertas_06 (20261106210834):
--   ob_email_respostas_mudas e322ef28…, ob_email_respostas_limites 9da026db…, ob_alert_motivo c0489bf4…,
--   ob_email_health_alerts 83fc5bdf… (a guarda confere os 4; a fonte email não muda).
--
-- O QUE MUDA
--   A1  A sonda lia as respostas do email_events, que NÃO é gravado pelo nosso resend-webhook: é um alimentador
--       externo (cliente axios fora do Supabase, rpc ingest_email_event_v1). Em 08/10 foi ELE que parou de ~03h a
--       ~19h UTC; os nossos dois canos (email-inbound → messages_received e resend-webhook → outbound_events)
--       estavam em dia, e o stop-on-reply funcionou. Agora a resposta é a linha de messages_received (canal e-mail),
--       gravada pelo email-inbound via ob_register_inbound com reply_at = now() na inserção (ON CONFLICT DO NOTHING:
--       reply_at é a hora de chegada). É o cano que tira da cadência quem respondeu — o que o ramo 6 antigo vigiava.
--       O 🟢 do ob_alert_motivo lê a mesma tabela. O índice idx_messages_received_reply_at (reply_at desc) já existe
--       (981 linhas na tabela em 06/11): nenhum índice novo.
--   A2  Os envios eram contados no mesmo email_events ('email.sent'): se o alimentador morresse numa sexta à tarde,
--       a janela de envios zerava junto e a sonda nunca abria (139 de 745 mortes simuladas, review). Agora os envios
--       são os do próprio motor: email_outbox.sent_at (4–8 ms para 48 h, contra 22–28 ms em ob_activities).
--   O aviso: "O que fazer" aponta o cano vigiado (o recebimento de e-mails no Resend e o registro da resposta no
--       motor), e os comentários do corpo e dos limites deixam de dar o 08/10 como "o Resend entregou tarde".
--   Limites: os mesmos (24 h, 400 envios em 48 h, seg–sex 14h–23h59 UTC). Só o comentário de ob_email_respostas_limites
--       muda. Mudar valor é decisão da Karime (M1/K2 e K5 do review; números em 6_task.md).
-- ROLLBACK: motor/alertas_06b_rollback.sql (volta e322ef28 / 9da026db / c0489bf4).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: o estado de partida é o da alertas_06
-- -----------------------------------------------------------------------------
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_respostas_mudas(timestamptz, boolean)', 'e322ef28eb2c0a5265bb5d5b7c257a40'),
      ('public.ob_email_respostas_limites()', '9da026db3aecb308f1de961b2b56bc50'),
      ('public.ob_alert_motivo(text, text, timestamptz)', 'c0489bf434a0987beb397713ea71a597'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '83fc5bdffe3994e22f2315292b1a38b4')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_06b: % mudou (esperado %): migração abortada', r.f, r.m;
    end if;
  end loop;
end;
$guarda$;

-- -----------------------------------------------------------------------------
-- 1) Patches âncora-aborta: cada par (de, para) aparece 1 vez antes e depois; prova reversa = md5 de antes
-- -----------------------------------------------------------------------------
create function pg_temp._a06b_patch(p_sig regprocedure, p_md5_antes text, p_trocas text[])
returns text
language plpgsql
as $p$
declare
  v_src  text;
  v_novo text;
  v_rev  text;
  v_def  text;
  v_attr text;
  v_i    int;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p where p.oid = p_sig;
  if md5(v_src) is distinct from p_md5_antes then
    raise exception '%: mudou (md5 % <> %): patch abortado', p_sig, md5(v_src), p_md5_antes;
  end if;
  v_novo := v_src;
  for v_i in 1 .. array_length(p_trocas, 1) / 2 loop
    if (length(v_novo) - length(replace(v_novo, p_trocas[2 * v_i - 1], ''))) / length(p_trocas[2 * v_i - 1]) <> 1 then
      raise exception '%: âncora % não aparece exatamente 1 vez: patch abortado', p_sig, v_i;
    end if;
    v_novo := replace(v_novo, p_trocas[2 * v_i - 1], p_trocas[2 * v_i]);
  end loop;
  v_rev := v_novo;
  for v_i in reverse array_length(p_trocas, 1) / 2 .. 1 loop
    if (length(v_rev) - length(replace(v_rev, p_trocas[2 * v_i], ''))) / length(p_trocas[2 * v_i]) <> 1 then
      raise exception '%: trecho novo % não aparece exatamente 1 vez: patch abortado', p_sig, v_i;
    end if;
    v_rev := replace(v_rev, p_trocas[2 * v_i], p_trocas[2 * v_i - 1]);
  end loop;
  if md5(v_rev) <> p_md5_antes then
    raise exception '%: prova reversa falhou: patch abortado', p_sig;
  end if;
  v_def := pg_get_functiondef(p_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception '%: corpo não encontrado 1 vez na definição: patch abortado', p_sig;
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = p_sig) <> md5(v_novo) then
    raise exception '%: o corpo gravado não é o corpo novo', p_sig;
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = p_sig) <> v_attr then
    raise exception '%: atributos ou grants mudaram', p_sig;
  end if;
  return md5(v_novo);
end;
$p$;

-- 1a) ob_email_respostas_mudas: respostas de messages_received, envios de email_outbox, "O que fazer" e comentário
select pg_temp._a06b_patch('public.ob_email_respostas_mudas(timestamptz, boolean)'::regprocedure,
  'e322ef28eb2c0a5265bb5d5b7c257a40',
  array[
$a1$  -- Resposta = email_events 'email.received' pela hora em que CHEGOU (created_at): um atraso do Resend na entrega
  -- das respostas conta como silêncio, que é o que se quer ver (07–08/10: até 28 h de atraso).
$a1$,
$b1$  -- Resposta = linha de messages_received do canal e-mail, gravada pelo email-inbound (ob_register_inbound, que
  -- também tira a pessoa da cadência) com reply_at = now() na inserção: é a hora de CHEGADA ao motor. Envio = linha
  -- de email_outbox com sent_at (o próprio motor). Nenhuma das duas depende do alimentador externo do email_events
  -- (review A1/A2 da 6.0, 06/11).
$b1$,
$a2$  select max(e.created_at) into v_ultima
    from email_events e
   where e.event_type = 'email.received'
     and e.created_at < p_agora;
$a2$,
$b2$  select max(m.reply_at) into v_ultima
    from messages_received m
   where m.channel = 'email'
     and m.reply_at < p_agora;
$b2$,
$a3$  select count(*)::integer into v_env
    from email_events e
   where e.event_type = 'email.sent'
     and e.created_at >= p_agora - make_interval(hours => l.horas_sem_resposta + l.horas_envios)
     and e.created_at <  p_agora - make_interval(hours => l.horas_sem_resposta);
$a3$,
$b3$  select count(*)::integer into v_env
    from email_outbox o
   where o.sent_at >= p_agora - make_interval(hours => l.horas_sem_resposta + l.horas_envios)
     and o.sent_at <  p_agora - make_interval(hours => l.horas_sem_resposta);
$b3$,
$a4$'O que fazer: conferir se o recebimento de respostas está funcionando (o recebimento de e-mails no Resend e os domínios de resposta). Enquanto ele estiver parado, quem responde não sai da cadência e pode receber o próximo e-mail.'$a4$,
$b4$'O que fazer: conferir no Resend o recebimento de e-mails dos domínios de resposta e se o motor está registrando as respostas que chegam. É esse registro que tira da cadência quem respondeu: enquanto ele estiver parado, quem responde pode receber o próximo e-mail.'$b4$
  ]);

-- 1b) ob_email_respostas_limites: só o comentário (os valores ficam)
select pg_temp._a06b_patch('public.ob_email_respostas_limites()'::regprocedure,
  '9da026db3aecb308f1de961b2b56bc50',
  array[
$c1$  -- mantidos pela reprodução de 60 dias de 06/11 (1 abertura, verdadeira; ver 6_task.md):
$c1$,
$d1$  -- mantidos pela reprodução de 60 dias de 06/11 com as fontes próprias (messages_received e email_outbox):
  -- 0 aberturas; ver 6_task.md, que traz também os números de 1.000/1.200 envios e de 12/16 h (decisão da Karime):
$d1$
  ]);

-- 1c) ob_alert_motivo: o 🟢 lê a resposta em messages_received
select pg_temp._a06b_patch('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure,
  'c0489bf434a0987beb397713ea71a597',
  array[
$e1$      select min(ev.created_at) into v_quando
        from email_events ev
       where ev.event_type = 'email.received'
         and ev.created_at > p_opened_at;
$e1$,
$f1$      select min(m.reply_at) into v_quando
        from messages_received m
       where m.channel = 'email'
         and m.reply_at > p_opened_at;
$f1$
  ]);

comment on function public.ob_email_respostas_mudas(timestamptz, boolean) is
  'Tarefa 6.0 (prd-alertas-acionaveis): chave email_respostas_mudas da fonte email; respostas de messages_received (canal e-mail), envios de email_outbox; p_aberta = retenção até chegar resposta.';

-- -----------------------------------------------------------------------------
-- 2) Conferência: a fonte email não mudou; a sonda não lê mais o email_events
-- -----------------------------------------------------------------------------
do $confere$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_email_health_alerts(timestamptz, jsonb, jsonb)'::regprocedure)
     <> '83fc5bdffe3994e22f2315292b1a38b4' then
    raise exception 'alertas_06b: a fonte email mudou';
  end if;
  if position('email_events' in (select prosrc from pg_proc where oid = 'public.ob_email_respostas_mudas(timestamptz, boolean)'::regprocedure)) > 0
     and position('from email_events' in (select prosrc from pg_proc where oid = 'public.ob_email_respostas_mudas(timestamptz, boolean)'::regprocedure)) > 0 then
    raise exception 'alertas_06b: a sonda ainda lê o email_events';
  end if;
end;
$confere$;
