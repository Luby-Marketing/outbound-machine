-- =============================================================================
-- alertas_06_sonda_respostas  |  tarefa 6.0 de prd-alertas-acionaveis — sonda de respostas de e-mail e
--   aposentadoria do warm-up (RF-25, RF-26 e o resto do RF-31)
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). Parte do estado deixado pela 5.0 (alertas_05b_review_ajustes):
--   ob_engine_alerts 4274e8ef…, ob_alert_motivo 7a857716…, ob_email_health_alerts 08bcde6d… (a guarda confere).
--
-- O QUE MUDA
--   1) Funções novas (só leitura):
--      ob_email_respostas_limites()   ÚNICO lugar dos limites da sonda: 24 h sem resposta, 400 envios nas 48 h
--                                      anteriores, dias úteis (isodow 1–5) das 14h às 23h59 UTC. São os valores
--                                      iniciais da techspec; a reprodução de 60 dias (6.1, ver 6_task.md) deu 1
--                                      abertura, verdadeira (07–08/10: o Resend entregou as respostas com até 28 h
--                                      de atraso), e 0 falsas — a meta (≤ 1 falsa por mês) fecha sem mexer neles.
--      ob_email_respostas_mudas(p_agora, p_aberta)
--                                      a chave email_respostas_mudas (🔴 ação). Abre quando, em p_agora, nenhuma
--                                      resposta (email_events 'email.received', pela hora de CHEGADA) entrou em
--                                      [p_agora − 24 h, p_agora), houve ≥ 400 'email.sent' em
--                                      [p_agora − 72 h, p_agora − 24 h) e p_agora é dia útil entre 14h e 23h59 UTC.
--                                      RETENÇÃO: com a chave já aberta (p_aberta), continua emitida enquanto não
--                                      chegar resposta, fora do horário, no fim de semana e sem volume. Só fecha
--                                      quando chega uma resposta — por isso o fechamento é 🟢 com prova.
--   2) ob_email_health_alerts (fonte email): patch âncora-aborta que acrescenta a sonda no fim, com a retenção
--      lida do mesmo estado da histerese (v_abertos). O resto do corpo fica igual (prova reversa).
--   3) ob_alert_motivo: email_respostas_mudas 🟢 "As respostas de e-mail voltaram a chegar" quando há
--      'email.received' depois de opened_at; senão ⚪ sem prova de solução.
--   4) ob_engine_alerts: remove os ramos 6 (webhook_silent:email_inbound) e 9 (resend_down), que liam o
--      warmup_log, parado desde 28/09. Os outros 17 ficam byte a byte (md5 de cada peça conferido) e a prova
--      reversa (reinserir os dois trechos nas posições 6 e 9) devolve 4274e8ef. Os comentários numerados dos
--      ramos não foram renumerados (renumerar mudaria o md5 das peças): o detector pula do 5 para o 7 e do 8 para
--      o 10.
--   5) cron.unschedule('warmup_health_alert') (jobid 37, aprovado pela Karime). A função warmup_health_alerts e a
--      edge warmup-alert ficam, sem agendamento. DEPOIS do unschedule (review B5 da 2.0), o estado legado da fonte
--      'warmup' é limpo pelo reconcile v2 da fonte aposentada (notify=false; a migração aborta se algo avisaria).
-- ROLLBACK: motor/alertas_06_rollback.sql (detector 4274e8ef, motivo 7a857716, fonte email 08bcde6d, cron 37).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: o estado de partida é o da 5.0
-- -----------------------------------------------------------------------------
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_engine_alerts()', '4274e8ef1a53cdb82778795690e891f6'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '7a8577167bb18d7e0004a45dbfc735c6'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '08bcde6da9c8e6be2e6dd50a3be066ef'),
      ('public.ob_alert_reconcile_v2(text)', '10357d91ae8b5f1f643e004e30cdfbba')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_06: % mudou (esperado %): migração abortada', r.f, r.m;
    end if;
  end loop;
  if (select count(*) from cron.job where jobname = 'warmup_health_alert') <> 1 then
    raise exception 'alertas_06: o cron warmup_health_alert não está agendado 1 vez: conferir antes';
  end if;
end;
$guarda$;

-- -----------------------------------------------------------------------------
-- 1) Funções novas
-- -----------------------------------------------------------------------------
create function public.ob_email_respostas_limites()
returns table (horas_sem_resposta integer, envios_minimos integer, horas_envios integer,
               hora_ini integer, hora_fim integer, dias integer[])
language sql
immutable
parallel safe
set search_path = ''
as $f$
  -- Sonda de respostas de e-mail (tarefa 6.0, RF-25): ÚNICO lugar dos limites. Valores iniciais da techspec,
  -- mantidos pela reprodução de 60 dias de 06/11 (1 abertura, verdadeira; ver 6_task.md):
  --   horas_sem_resposta 24 · envios_minimos 400 nas horas_envios 48 anteriores a essas 24 h ·
  --   dias úteis em UTC (isodow 1–5) · hora UTC de hora_ini a hora_fim (14h00 a 23h59).
  -- Mudar um limite é trocar este corpo (decisão da Karime).
  select 24, 400, 48, 14, 23, array[1, 2, 3, 4, 5]
$f$;

create function public.ob_email_respostas_mudas(p_agora timestamptz, p_aberta boolean default false)
returns table (alert_key text, severity text, title text, detail text, notify boolean)
language plpgsql
stable
set search_path = public
as $f$
declare
  l        record;
  v_ultima timestamptz;
  v_env    integer;
begin
  -- Chave email_respostas_mudas da fonte email (tarefa 6.0, RF-25/RF-26; substitui as sondas do warm-up).
  -- Resposta = email_events 'email.received' pela hora em que CHEGOU (created_at): um atraso do Resend na entrega
  -- das respostas conta como silêncio, que é o que se quer ver (07–08/10: até 28 h de atraso).
  -- Abre: nenhuma resposta em [p_agora − H, p_agora), ≥ N envios em [p_agora − H − 48 h, p_agora − H), dia útil e
  -- hora UTC dentro da faixa (ob_email_respostas_limites). Retenção (p_aberta): continua emitida enquanto não
  -- chegar resposta, em qualquer dia e hora e com qualquer volume — só fecha com resposta nova.
  -- LGPD: só contagens e horários; nenhum endereço.
  if p_agora is null then
    raise exception 'ob_email_respostas_mudas: p_agora é obrigatório' using errcode = 'invalid_parameter_value';
  end if;
  select * into l from public.ob_email_respostas_limites();

  select max(e.created_at) into v_ultima
    from email_events e
   where e.event_type = 'email.received'
     and e.created_at < p_agora;
  if v_ultima >= p_agora - make_interval(hours => l.horas_sem_resposta) then
    return;
  end if;

  select count(*)::integer into v_env
    from email_events e
   where e.event_type = 'email.sent'
     and e.created_at >= p_agora - make_interval(hours => l.horas_sem_resposta + l.horas_envios)
     and e.created_at <  p_agora - make_interval(hours => l.horas_sem_resposta);

  if not coalesce(p_aberta, false)
     and not (    extract(isodow from p_agora at time zone 'UTC')::integer = any (l.dias)
              and extract(hour from p_agora at time zone 'UTC')::integer between l.hora_ini and l.hora_fim
              and v_env >= l.envios_minimos) then
    return;
  end if;

  return query
  select 'email_respostas_mudas'::text,
         'error'::text,
         'Respostas de e-mail pararam de chegar'::text,
         format('Nenhuma resposta de e-mail chegou nas últimas %s horas (%s), e saíram %s e-mails nas %s horas anteriores. Com esse volume, o normal é chegar alguma resposta todo dia útil.',
                l.horas_sem_resposta,
                case when v_ultima is null then 'nenhuma registrada antes'
                     else 'a última chegou em ' || to_char(v_ultima at time zone 'UTC', 'DD/MM "às" HH24:MI') || ' UTC' end,
                public.ob_alert_num_texto(v_env), l.horas_envios)
         || E'\n' || 'O que fazer: conferir se o recebimento de respostas está funcionando (o recebimento de e-mails no Resend e os domínios de resposta). Enquanto ele estiver parado, quem responde não sai da cadência e pode receber o próximo e-mail.'
         || E'\n' || 'O aviso fecha quando chegar uma resposta.',
         true;
end;
$f$;

comment on function public.ob_email_respostas_limites() is
  'Tarefa 6.0 (prd-alertas-acionaveis): único lugar dos limites da sonda de respostas de e-mail (24 h, 400 envios em 48 h, dias úteis 14h–23h59 UTC).';
comment on function public.ob_email_respostas_mudas(timestamptz, boolean) is
  'Tarefa 6.0 (prd-alertas-acionaveis): chave email_respostas_mudas da fonte email; p_aberta = retenção até chegar resposta.';

revoke all on function public.ob_email_respostas_limites() from public, anon, authenticated;
revoke all on function public.ob_email_respostas_mudas(timestamptz, boolean) from public, anon, authenticated;
grant execute on function public.ob_email_respostas_limites() to service_role;
grant execute on function public.ob_email_respostas_mudas(timestamptz, boolean) to service_role;

-- -----------------------------------------------------------------------------
-- 2) ob_email_health_alerts: a sonda entra no fim (patch âncora-aborta, prova reversa)
-- -----------------------------------------------------------------------------
do $email$
declare
  c_md5_antes constant text := '08bcde6da9c8e6be2e6dd50a3be066ef';
  c_de   constant text := $de$    from public.ob_email_higiene_vigia(p_agora) v;
$de$;
  c_para constant text := $para$    from public.ob_email_higiene_vigia(p_agora) v;

  -- tarefa 6.0 (RF-25): respostas de e-mail pararam de chegar; retenção pela chave já aberta (v_abertos, o mesmo
  -- estado da histerese). Avaliável em qualquer p_agora (reprodução histórica).
  return query
  select m.alert_key, m.severity, m.title, m.detail, m.notify
    from public.ob_email_respostas_mudas(p_agora, v_abertos ? 'email_respostas_mudas') m;
$para$;
  v_src  text;
  v_novo text;
  v_def  text;
  v_attr text;
  c_sig  constant regprocedure := 'public.ob_email_health_alerts(timestamptz, jsonb, jsonb)'::regprocedure;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p where p.oid = c_sig;
  if md5(v_src) <> c_md5_antes then
    raise exception 'ob_email_health_alerts mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if (length(v_src) - length(replace(v_src, c_de, ''))) / length(c_de) <> 1 then
    raise exception 'ob_email_health_alerts: âncora não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_de, c_para);
  if (length(v_novo) - length(replace(v_novo, c_para, ''))) / length(c_para) <> 1
     or md5(replace(v_novo, c_para, c_de)) <> c_md5_antes then
    raise exception 'ob_email_health_alerts: prova reversa falhou: patch abortado';
  end if;
  v_def := pg_get_functiondef(c_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'ob_email_health_alerts: corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> md5(v_novo) then
    raise exception 'ob_email_health_alerts: o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_sig) <> v_attr then
    raise exception 'ob_email_health_alerts: atributos ou grants mudaram';
  end if;
end;
$email$;

-- -----------------------------------------------------------------------------
-- 3) ob_alert_motivo: email_respostas_mudas (patch âncora-aborta, prova reversa)
-- -----------------------------------------------------------------------------
do $motivo$
declare
  c_md5_antes constant text := '7a8577167bb18d7e0004a45dbfc735c6';
  c_de   constant text := $de$
    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then$de$;
  c_para constant text := $para$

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
  c_de2   constant text := $de2$
  v_taxa         numeric;
begin$de2$;
  c_para2 constant text := $para2$
  v_taxa         numeric;
  v_quando       timestamptz;
begin$para2$;
  v_src  text;
  v_novo text;
  v_def  text;
  v_attr text;
  c_sig  constant regprocedure := 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p where p.oid = c_sig;
  if md5(v_src) <> c_md5_antes then
    raise exception 'ob_alert_motivo mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if (length(v_src) - length(replace(v_src, c_de, ''))) / length(c_de) <> 1
     or (length(v_src) - length(replace(v_src, c_de2, ''))) / length(c_de2) <> 1 then
    raise exception 'ob_alert_motivo: âncora não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(replace(v_src, c_de, c_para), c_de2, c_para2);
  if (length(v_novo) - length(replace(v_novo, c_para, ''))) / length(c_para) <> 1
     or (length(v_novo) - length(replace(v_novo, c_para2, ''))) / length(c_para2) <> 1
     or md5(replace(replace(v_novo, c_para2, c_de2), c_para, c_de)) <> c_md5_antes then
    raise exception 'ob_alert_motivo: prova reversa falhou: patch abortado';
  end if;
  v_def := pg_get_functiondef(c_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'ob_alert_motivo: corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> md5(v_novo) then
    raise exception 'ob_alert_motivo: o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_sig) <> v_attr then
    raise exception 'ob_alert_motivo: atributos ou grants mudaram';
  end if;
end;
$motivo$;

-- -----------------------------------------------------------------------------
-- 4) ob_engine_alerts: sem os ramos 6 (webhook_silent:email_inbound) e 9 (resend_down)
-- -----------------------------------------------------------------------------
do $patch$
declare
  c_md5_antes constant text := '4274e8ef1a53cdb82778795690e891f6';
  -- md5 das 19 peças do corpo 4274e8ef (split em E'\n  union all\n'); as 6 e 9 saem
  c_pecas constant text[] := array[
    'ca6373c903a71c5217c842158a786b7a', '840910c3425e32cc01c43dfefd488414', '03f0525955f7c10e457894a2488a06df',
    'b47af131a43ea78a6847f9d4e27d3d1c', 'b64ea6bc228d565605f84b2e3345c4bb', 'bc7aeb51324927a421db8cdc732c53eb',
    '700fa68c6fd19e344fe55d1c18e9e120', '075ea0b1f431b04c8ac888a2be2c6d47', 'ab6705f858c6e8208f4ce8c518c1b7b5',
    '5fe98c30b816665bceedecec6fe9031d', '7a1ccc3ff5671914662d71ff4999fca3', 'abd85cec74b117b8f9a09e5527a51424',
    'e869847c7085a8765f68b5a54f6dfd71', '1575b8aedefdd10e3124d182b0e7580b', '46e494549cf164ee5c4c5d3b0b95a3b6',
    '9f00c075b993b88884b713ae39da67fb', '194b6434284198d0ac0355d4d4c0617c', 'b8d9857bd26fd5dc39476f33077917b6',
    'fd262020e8bb9647c9428155b078e79f'];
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
  c_sep constant text := E'\n  union all\n';
  v_src   text;
  v_attr  text;
  v_def   text;
  v_novo  text;
  v_pecas text[];
  v_nova  text[];
  v_i     int;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p
   where p.oid = 'public.ob_engine_alerts()'::regprocedure;
  if md5(v_src) <> c_md5_antes then
    raise exception 'ob_engine_alerts mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  v_pecas := regexp_split_to_array(v_src, c_sep);
  if cardinality(v_pecas) <> 19 then
    raise exception 'ob_engine_alerts: % peças no corpo de partida (esperado 19): patch abortado', cardinality(v_pecas);
  end if;
  for v_i in 1..19 loop
    if md5(v_pecas[v_i]) <> c_pecas[v_i] then
      raise exception 'ob_engine_alerts: peça % com md5 % (esperado %): patch abortado', v_i, md5(v_pecas[v_i]), c_pecas[v_i];
    end if;
  end loop;
  if v_pecas[6] <> c_r6 or v_pecas[9] <> c_r9 then
    raise exception 'ob_engine_alerts: os trechos 6 e 9 da migração não são os do corpo vivo: patch abortado';
  end if;

  v_novo := array_to_string(v_pecas[1:5] || v_pecas[7:8] || v_pecas[10:19], c_sep);

  -- forma: 17 peças, cada uma com o md5 de antes (as 6 e 9 fora, na ordem)
  v_nova := regexp_split_to_array(v_novo, c_sep);
  if cardinality(v_nova) <> 17 then
    raise exception 'ob_engine_alerts: % peças depois do patch (esperado 17): patch abortado', cardinality(v_nova);
  end if;
  for v_i in 1..17 loop
    if md5(v_nova[v_i]) <> c_pecas[case when v_i <= 5 then v_i when v_i <= 7 then v_i + 1 else v_i + 2 end] then
      raise exception 'ob_engine_alerts: peça nova % mudou: patch abortado', v_i;
    end if;
  end loop;
  -- prova reversa: reinserir os dois trechos nas posições 6 e 9 devolve o corpo de partida
  if md5(array_to_string(v_nova[1:5] || array[c_r6] || v_nova[6:7] || array[c_r9] || v_nova[8:17], c_sep))
     <> c_md5_antes then
    raise exception 'ob_engine_alerts: prova reversa falhou: patch abortado';
  end if;
  if position('warmup_log' in v_novo) > 0 or position('webhook_silent:email_inbound' in v_novo) > 0
     or position('resend_down' in v_novo) > 0 then
    raise exception 'ob_engine_alerts: o corpo novo ainda cita o warm-up: patch abortado';
  end if;

  v_def := pg_get_functiondef('public.ob_engine_alerts()'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'ob_engine_alerts: corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);

  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure) <> md5(v_novo) then
    raise exception 'ob_engine_alerts: o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure) <> v_attr then
    raise exception 'ob_engine_alerts: atributos ou grants mudaram';
  end if;
end;
$patch$;

-- -----------------------------------------------------------------------------
-- 5) Fim do alerta do warm-up: desagenda o cron 37 e DEPOIS limpa o estado da fonte 'warmup' (review B5 da 2.0)
-- -----------------------------------------------------------------------------
do $warmup$
declare
  v_avisa int;
  v_resto int;
begin
  perform cron.unschedule('warmup_health_alert');
  if exists (select 1 from cron.job where jobname = 'warmup_health_alert' or command like '%functions/v1/warmup-alert%') then
    raise exception 'alertas_06: o alerta do warm-up continua agendado';
  end if;
  select count(*) filter (where t.notify) into v_avisa from public.ob_alert_reconcile_v2('warmup') t;
  if v_avisa > 0 then
    raise exception 'alertas_06: a limpeza da fonte warmup devolveu % transição(ões) com notify', v_avisa;
  end if;
  select count(*) into v_resto from ob_alert_state where source = 'warmup';
  if v_resto > 0 then
    raise exception 'alertas_06: sobraram % linha(s) da fonte warmup em ob_alert_state', v_resto;
  end if;
end;
$warmup$;
