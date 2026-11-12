-- =============================================================================
-- alertas_06_rollback  |  desfaz a alertas_06_sonda_respostas (tarefa 6.0 de prd-alertas-acionaveis)
--
-- Volta, cada um com âncora-aborta no md5 publicado pela 6.0 e conferência do md5 de chegada:
--   ob_engine_alerts       85efb7fe… → 4274e8ef… (reinsere os ramos 6 e 9 nas posições deles)
--   ob_alert_motivo        c0489bf4… → 7a857716…
--   ob_email_health_alerts 83fc5bdf… → 08bcde6d… (a fonte email deixa de chamar a sonda)
--   cron 'warmup_health_alert' reagendado com o agendamento e o comando de antes (jobid novo).
-- As funções novas (ob_email_respostas_limites, ob_email_respostas_mudas) ficam no banco, sem chamador.
-- ⚠️ Se a chave email_respostas_mudas estiver aberta, a primeira rodada depois do rollback a fecha (⚪, "a condição
--    deixou de aparecer"). E os ramos 6 e 9 voltam a ler o warmup_log parado: não abrem (sem warm-up enviando).
-- Testado numa transação desfeita em 06/11 (ver 6_task.md).
-- =============================================================================
do $rollback$
declare
  c_sep constant text := E'\n  union all\n';
  c_r6 constant text := $r6$  -- 6) Webhook inbound e-mail mudo - NOTIFICA
  select 'webhook_silent:email_inbound', 'error', 'Webhook de inbound (e-mail) mudo',
         'warm-up enviando mas 0 respostas processadas há 2h (Resend Receiving/email-inbound?)', true
  from (select max(sent_at) filter (where direction='open' and status='sent')  as last_open,
               max(sent_at) filter (where direction='reply') as last_reply from warmup_log) w
  where extract(isodow from now()) between 1 and 5
    and extract(hour from now() at time zone 'UTC') between 13 and 23
    and w.last_open  > now() - interval '45 minutes'
    and (w.last_reply is null or w.last_reply < now() - interval '2 hours')$r6$;
  c_r9 constant text := $r9$  -- 9) Resend / envio de e-mail com falha - NOTIFICA
  select 'resend_down', 'error', 'Resend / envio de e-mail com falha',
         'falhas de envio de warm-up (Resend) em 30min: ' || count(*)
           || coalesce(' · ex: ' || left(max(error),120), ''), true
  from warmup_log
  where direction='open' and status='failed' and sent_at > now() - interval '30 minutes'
  having count(*) >= 2$r9$;
  c_email_de   constant text := $de$    from public.ob_email_higiene_vigia(p_agora) v;
$de$;
  c_email_para constant text := $para$    from public.ob_email_higiene_vigia(p_agora) v;

  -- tarefa 6.0 (RF-25): respostas de e-mail pararam de chegar; retenção pela chave já aberta (v_abertos, o mesmo
  -- estado da histerese). Avaliável em qualquer p_agora (reprodução histórica).
  return query
  select m.alert_key, m.severity, m.title, m.detail, m.notify
    from public.ob_email_respostas_mudas(p_agora, v_abertos ? 'email_respostas_mudas') m;
$para$;
  c_mot_de   constant text := $de$
    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then$de$;
  c_mot_para constant text := $para$

    -- tarefa 6.0 (RF-25): a sonda só some quando chega resposta (retenção no detector); 🟢 com a resposta lida
    elsif p_alert_key = 'email_respostas_mudas' then
      select min(ev.created_at) into v_quando
        from email_events ev
       where ev.event_type = 'email.received'
         and ev.created_at > p_opened_at;
      if v_quando is not null then
        classe := 'resolvido';
        motivo := 'As respostas de e-mail voltaram a chegar (a primeira em '
                  || to_char(v_quando at time zone 'UTC', 'DD/MM "às" HH24:MI') || ' UTC).';
      else
        classe := 'encerrado';
        motivo := 'Encerrado sem prova de solução: nenhuma resposta de e-mail chegou desde o aviso.';
      end if;

    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then$para$;
  c_mot_de2   constant text := $de2$
  v_taxa         numeric;
begin$de2$;
  c_mot_para2 constant text := $para2$
  v_taxa         numeric;
  v_quando       timestamptz;
begin$para2$;
  r      record;
  v_src  text;
  v_novo text;
  v_def  text;
  v_p    text[];
begin
  for r in
    select * from (values
      ('public.ob_engine_alerts()'::regprocedure, '85efb7fe788471b59bcbeeb408e77154', '4274e8ef1a53cdb82778795690e891f6'),
      ('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure, 'c0489bf434a0987beb397713ea71a597', '7a8577167bb18d7e0004a45dbfc735c6'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)'::regprocedure, '83fc5bdffe3994e22f2315292b1a38b4', '08bcde6da9c8e6be2e6dd50a3be066ef')) v(f, depois, antes)
  loop
    select p.prosrc into v_src from pg_proc p where p.oid = r.f;
    if md5(v_src) <> r.depois then
      raise exception 'rollback 6.0: % não está no corpo da 6.0 (md5 % <> %): abortado', r.f, md5(v_src), r.depois;
    end if;
    if r.f = 'public.ob_engine_alerts()'::regprocedure then
      v_p := regexp_split_to_array(v_src, c_sep);
      if cardinality(v_p) <> 17 then
        raise exception 'rollback 6.0: detector com % peças (esperado 17)', cardinality(v_p);
      end if;
      v_novo := array_to_string(v_p[1:5] || array[c_r6] || v_p[6:7] || array[c_r9] || v_p[8:17], c_sep);
    elsif r.f = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure then
      v_novo := replace(replace(v_src, c_mot_para2, c_mot_de2), c_mot_para, c_mot_de);
    else
      v_novo := replace(v_src, c_email_para, c_email_de);
    end if;
    if md5(v_novo) <> r.antes then
      raise exception 'rollback 6.0: % não volta ao corpo de antes (md5 % <> %): abortado', r.f, md5(v_novo), r.antes;
    end if;
    v_def := pg_get_functiondef(r.f);
    execute replace(v_def, v_src, v_novo);
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f) <> r.antes then
      raise exception 'rollback 6.0: % gravado com md5 inesperado', r.f;
    end if;
  end loop;

  if not exists (select 1 from cron.job where jobname = 'warmup_health_alert') then
    perform cron.schedule('warmup_health_alert', '0 14,16,18,20,22 * * 1-5', $cmd$
  select net.http_post(
    url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/warmup-alert',
    headers := jsonb_build_object('Content-Type','application/json','x-li-secret',
               (select decrypted_secret from vault.decrypted_secrets where name='LI_PUSH_SECRET')),
    body := '{}'::jsonb,
    timeout_milliseconds := 60000);
$cmd$);
  end if;
end;
$rollback$;
