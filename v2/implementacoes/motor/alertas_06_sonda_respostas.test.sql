-- =============================================================================
-- alertas_06_sonda_respostas · SUÍTE (tarefa 6.0 de prd-alertas-acionaveis)
--
-- Um `do $suite$` só, que termina SEMPRE em raise exception 'PLACAR …' → a transação volta inteira, com zero
-- resíduo. Sem DELETE. Antes de publicar, roda depois do texto da migração na MESMA transação (runner dos
-- mutantes, M0); depois, sozinha.
--
-- Fixtures de e-mail em 2032: respostas em messages_received (canal e-mail, reply_key 'zzt-a06-…'), envios em
-- email_outbox (sent_at, numa matrícula de teste de uma campanha '[TESTE 6.0]' pausada) e, nos cenários do review
-- (A1/A2), eventos do alimentador externo em email_events ('zzt-a06-…', '@dominio-a06.invalid'). Nada real cai nessas
-- janelas, então a sonda lê só a fixture. Cenários uma semana separados uns dos outros. Fixture do warm-up
-- (warmup_log 'zzt-a06') AGORA, que faria os ramos 6 e 9 antigos dispararem: o detector novo não pode emitir as duas.
-- Desde a alertas_06b (06/11, review A1/A2): a sonda lê messages_received e email_outbox, não o email_events.
-- =============================================================================
do $suite$
declare
  v_r     record;
  v_x     text;
  v_n     int;
  v_txt   text;
  v_real  jsonb;
  v_atual jsonb;
  v_corpo text;
  v_pecas text[];
  v_falhas text[] := '{}';
  v_total int := 0;
  c_esperado constant int := 48;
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
  -- cenários (UTC): S1 qua 03/03, S2 qua 10/03, S3 qua 17/03, S4 sex–seg 26–29/03, S5 qua 07/04, S6 qua 14/04
  t1 constant timestamptz := '2032-03-03 15:00:00+00';
  t2 constant timestamptz := '2032-03-10 15:00:00+00';
  t5 constant timestamptz := '2032-04-07 15:00:00+00';
  t6 constant timestamptz := '2032-04-14 15:00:00+00';
begin
  create temp table _t60 (n text, ok boolean, msg text) on commit drop;
  create function pg_temp._ok(p_n text, p_ok boolean, p_msg text) returns void language sql as
    $f$ insert into pg_temp._t60 values (p_n, coalesce(p_ok, false), p_msg) $f$;
  -- n eventos do tipo, a partir de p_ts, um por segundo
  create function pg_temp._ev(p_tipo text, p_ts timestamptz, p_n int) returns void language sql as $f$
    insert into email_events (provider, event_type, provider_message_id, email_to, payload, created_at)
    select 'resend', p_tipo, 'zzt-a06-' || gen_random_uuid(), 'zzt-a06-' || i || '@dominio-a06.invalid',
           jsonb_build_object('type', p_tipo), p_ts + (i - 1) * interval '1 second'
      from generate_series(1, p_n) i
  $f$;
  -- resposta que chegou ao motor (o email-inbound grava messages_received com reply_at = hora de chegada)
  create function pg_temp._resp(p_ts timestamptz, p_n int) returns void language sql as $f$
    insert into messages_received (reply_key, channel, reply_at, updated_at, reply_subject)
    select 'zzt-a06-' || gen_random_uuid(), 'email', p_ts + (i - 1) * interval '1 second',
           p_ts + (i - 1) * interval '1 second', 'zzt-a06'
      from generate_series(1, p_n) i
  $f$;
  -- envio do próprio motor (email_outbox.sent_at), numa matrícula de teste
  create temp table _fx (enr uuid, step uuid, sender uuid) on commit drop;
  with c as (insert into ob_campaigns (name, status, active_days, start_hour, end_hour, timezone, invite_note_mode)
             values ('[TESTE 6.0] envios', 'paused', array[1,2,3,4,5], 9, 18, 'UTC', 'none') returning id),
       s as (insert into ob_sequences (campaign_id, name, version, is_active) select c.id, 'zzt60', 'A', true from c returning id, campaign_id),
       st as (insert into ob_steps (sequence_id, sort_order, type, content, is_active)
              select s.id, 1, 'email', '{"language":"en-US"}', true from s returning id, sequence_id),
       l as (insert into ob_leads (first_name, email) values ('Teste', 'zzt60-' || gen_random_uuid() || '@example.invalid') returning id),
       e as (insert into ob_enrollments (lead_id, campaign_id, sequence_id, status, current_step_id, next_step_id, next_run_at)
             select l.id, s.campaign_id, s.id, 'waiting', st.id, st.id, '2099-01-01'::timestamptz from l, s, st returning id, next_step_id)
  insert into _fx select e.id, e.next_step_id, (select es.id from email_senders es order by es.id limit 1) from e;
  create function pg_temp._env(p_ts timestamptz, p_n int) returns void language sql as $f$
    insert into email_outbox (ob_enrollment_id, ob_step_id, sender_id, lead_email, status, sent_at)
    select x.enr, x.step, x.sender, 'zzt60-' || i || '@example.invalid', 'sent', p_ts + (i - 1) * interval '1 second'
      from pg_temp._fx x, generate_series(1, p_n) i
  $f$;
  -- a sonda em p_agora: 1 se emitiu a chave, 0 se não
  create function pg_temp._s(p_agora timestamptz, p_aberta boolean default false) returns int language sql as $f$
    select count(*)::int from public.ob_email_respostas_mudas(p_agora, p_aberta) where alert_key = 'email_respostas_mudas'
  $f$;

  -- ---------------------------------------------------------------- limites
  select * into v_r from public.ob_email_respostas_limites();
  perform pg_temp._ok('01', (v_r.horas_sem_resposta, v_r.envios_minimos, v_r.horas_envios, v_r.hora_ini, v_r.hora_fim, v_r.dias)
                          = (24, 400, 48, 14, 23, array[1,2,3,4,5]), 'limites: 24 h, 400 envios em 48 h, seg–sex 14h–23h59 UTC');
  begin
    perform public.ob_email_respostas_mudas(null);
    perform pg_temp._ok('02', false, 'p_agora nulo foi aceito');
  exception when sqlstate '22023' then
    perform pg_temp._ok('02', true, 'p_agora nulo recusado (22023)');
  end;

  -- ---------------------------------------------------------------- S1: borda das 24 h
  perform pg_temp._env('2032-03-01 03:00:00+00', 400);        -- dentro de [t1-72h, t1-24h)
  perform pg_temp._resp(t1 - interval '24 hours 1 second', 1);
  select * into v_r from public.ob_email_respostas_mudas(t1);
  perform pg_temp._ok('03', v_r.alert_key = 'email_respostas_mudas' and v_r.severity = 'error' and v_r.notify
                        and v_r.title = 'Respostas de e-mail pararam de chegar',
                      'abre: 24 h e 1 s sem resposta, 400 envios, quarta 15h');
  perform pg_temp._ok('04', v_r.detail like 'Nenhuma resposta de e-mail chegou nas últimas 24 horas (a última chegou em 02/03 às 14:59 UTC), e saíram 400 e-mails nas 48 horas anteriores.%'
                        and v_r.detail like '%O que fazer: conferir no Resend o recebimento de e-mails dos domínios de resposta e se o motor está registrando as respostas que chegam.%' and v_r.detail like '%O aviso fecha quando chegar uma resposta.'
                        and position('@' in v_r.detail) = 0,
                      'detalhe: horas, última resposta, envios, o que fazer; sem endereço');
  perform pg_temp._ok('05', pg_temp._s(t1 - interval '1 second') = 0,
                      'resposta exatamente 24 h antes ainda conta: não abre');

  -- ---------------------------------------------------------------- S2: borda dos envios
  perform pg_temp._resp(t2 - interval '30 hours', 1);
  perform pg_temp._env('2032-03-08 03:00:00+00', 399);
  perform pg_temp._ok('06', pg_temp._s(t2) = 0, '399 envios: não abre');
  perform pg_temp._env(t2 - interval '24 hours', 1);
  perform pg_temp._ok('07', pg_temp._s(t2) = 0, 'envio na hora do silêncio (t − 24 h) não conta: não abre');
  perform pg_temp._env(t2 - interval '72 hours', 1);
  perform pg_temp._ok('08', pg_temp._s(t2) = 1, 'envio em t − 72 h conta: 400, abre');

  -- ---------------------------------------------------------------- S3: horário (resposta ter 16/03 10h, envios seg 15/03 12h)
  perform pg_temp._resp('2032-03-16 10:00:00+00', 1);
  perform pg_temp._env('2032-03-15 12:00:00+00', 400);
  perform pg_temp._ok('09', pg_temp._s('2032-03-17 13:45:00+00') = 0, 'quarta 13h45 (27 h sem resposta): fora do horário, não abre');
  perform pg_temp._ok('10', pg_temp._s('2032-03-17 14:00:00+00') = 1, 'quarta 14h00: abre');
  perform pg_temp._ok('11', pg_temp._s('2032-03-17 23:45:00+00') = 1, 'quarta 23h45: abre');
  perform pg_temp._ok('12', pg_temp._s('2032-03-18 00:00:00+00') = 0, 'quinta 00h00 sem a chave aberta: não abre');
  perform pg_temp._ok('13', pg_temp._s('2032-03-18 00:00:00+00', true) = 1, 'quinta 00h00 com a chave aberta: retém');

  -- ---------------------------------------------------------------- S4: fim de semana (resposta sex 26/03 10h, envios qui 25/03 12h)
  perform pg_temp._resp('2032-03-26 10:00:00+00', 1);
  perform pg_temp._env('2032-03-25 12:00:00+00', 400);
  perform pg_temp._ok('14', pg_temp._s('2032-03-27 15:00:00+00') = 0, 'sábado 15h (29 h, 400 envios): não abre');
  perform pg_temp._ok('15', pg_temp._s('2032-03-28 15:00:00+00') = 0, 'domingo 15h: não abre');
  perform pg_temp._ok('16', pg_temp._s('2032-03-27 15:00:00+00', true) = 1, 'sábado com a chave aberta: retém');
  perform pg_temp._ok('17', pg_temp._s('2032-03-29 15:00:00+00') = 0, 'segunda 15h depois de fim de semana sem envio do motor: não abre (0 envios próprios em sex 15h–dom 15h; a irmã é a 46)');
  perform pg_temp._ok('18', pg_temp._s('2032-03-26 15:00:00+00') = 0 and pg_temp._s('2032-03-26 15:00:00+00', true) = 0,
                      'sexta 15h, 5 h depois da resposta: nem abre nem retém');

  -- ---------------------------------------------------------------- S5: retenção acaba com resposta; motivo
  perform pg_temp._env('2032-04-05 12:00:00+00', 400);
  perform pg_temp._resp(t5 - interval '1 hour', 1);
  perform pg_temp._ok('19', pg_temp._s(t5, true) = 0, 'chave aberta e resposta 1 h antes: some (fecha)');
  select * into v_r from public.ob_alert_motivo('email_respostas_mudas', 'email', t5 - interval '2 hours');
  perform pg_temp._ok('20', v_r.classe = 'resolvido' and v_r.motivo = 'As respostas de e-mail voltaram a chegar (a primeira em 07/04 às 14:00 UTC).',
                      'motivo 🟢 com a resposta lida depois da abertura');
  select * into v_r from public.ob_alert_motivo('email_respostas_mudas', 'email', '2033-01-01 00:00:00+00');
  perform pg_temp._ok('21', v_r.classe = 'encerrado' and v_r.motivo = 'Encerrado sem prova de solução: nenhuma resposta de e-mail chegou desde o aviso.',
                      'motivo ⚪ sem resposta depois da abertura');
  select * into v_r from public.ob_alert_motivo('webhook_silent:email_inbound', 'warmup', now());
  perform pg_temp._ok('22', v_r.classe = 'encerrado' and v_r.motivo = 'O alerta do warm-up foi desligado.',
                      'fonte warmup fecha ⚪ "o alerta do warm-up foi desligado"');

  -- ---------------------------------------------------------------- detector da fonte email
  perform pg_temp._ok('23', exists (select 1 from public.ob_email_health_alerts(t1, '{}'::jsonb, null) a
                                     where a.alert_key = 'email_respostas_mudas' and a.severity = 'error' and a.notify
                                       and a.detail = (select m.detail from public.ob_email_respostas_mudas(t1) m)),
                      'ob_email_health_alerts emite a sonda (mesmo texto)');
  perform pg_temp._ok('24', exists (select 1 from public.ob_email_health_alerts('2032-03-27 15:00:00+00', '{"email_respostas_mudas": "error"}'::jsonb, null) a
                                     where a.alert_key = 'email_respostas_mudas'),
                      'retenção pelo estado (p_abertos) no sábado');
  perform pg_temp._ok('25', not exists (select 1 from public.ob_email_health_alerts('2032-03-27 15:00:00+00', '{"bounce_invalido:x": "warn"}'::jsonb, null) a
                                     where a.alert_key = 'email_respostas_mudas'),
                      'sem a chave no estado, sábado não emite');
  perform pg_temp._ok('26', (select count(*) from public.ob_email_health_alerts(t1, '{}'::jsonb, null) a
                              where a.alert_key = 'email_respostas_mudas') = 1,
                      'uma linha da chave (ob_alert_state.alert_key é PK)');

  -- ---------------------------------------------------------------- S6: reconcile de ponta a ponta (abre 🔴, fecha 🟢)
  perform pg_temp._env('2032-04-12 12:00:00+00', 400);
  perform pg_temp._resp('2032-04-13 10:00:00+00', 1);
  select coalesce(jsonb_agg(to_jsonb(a)) filter (where a.alert_key <> 'email_respostas_mudas'), '[]'::jsonb)
    into v_real from public.ob_email_health_alerts(now()) a;
  select v_real || coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) into v_atual
    from public.ob_email_health_alerts(t6, null, null) a where a.alert_key = 'email_respostas_mudas';
  select * into v_r from public.ob_alert_reconcile_v2_aplicar('email', v_atual) t where t.alert_key = 'email_respostas_mudas';
  perform pg_temp._ok('27', v_r.transition = 'open' and v_r.severity = 'error' and v_r.notify,
                      'reconcile: open 🔴 com notify');
  perform pg_temp._ok('28', exists (select 1 from ob_alert_state s where s.alert_key = 'email_respostas_mudas' and s.source = 'email'),
                      'estado da fonte email com a chave');
  perform pg_temp._ok('29', exists (select 1 from public.ob_email_health_alerts('2032-04-17 15:00:00+00') a
                                     where a.alert_key = 'email_respostas_mudas'),
                      'aberta no estado: sábado 17/04 continua emitida (p_abertos nulo lê ob_alert_state)');
  -- M2 do review: a prova do 🟢 tem de ser a resposta DEPOIS da abertura; o reconcile grava opened_at = now() (2026)
  update ob_alert_state set opened_at = t6 where alert_key = 'email_respostas_mudas';
  perform pg_temp._resp('2032-04-14 16:00:00+00', 1);
  select v_real || coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) into v_atual
    from public.ob_email_health_alerts('2032-04-14 16:15:00+00', null, null) a where a.alert_key = 'email_respostas_mudas';
  select * into v_r from public.ob_alert_reconcile_v2_aplicar('email', v_atual) t where t.alert_key = 'email_respostas_mudas';
  perform pg_temp._ok('30', v_r.transition = 'recover' and v_r.motivo_classe = 'resolvido'
                        and v_r.motivo = 'As respostas de e-mail voltaram a chegar (a primeira em 14/04 às 16:00 UTC).',
                      'reconcile: recover 🟢 com a resposta de 14/04 16:00, a primeira depois da abertura (t6)');
  perform pg_temp._ok('31', not exists (select 1 from ob_alert_state s where s.alert_key = 'email_respostas_mudas'),
                      'estado limpo depois do fechamento');

  -- ---------------------------------------------------------------- review A1/A2 (janeiro de 2032, antes de todos os outros)
  -- S7 (A2): o alimentador do email_events morre na sexta 09/01 com as respostas; o motor segue enviando na segunda
  perform pg_temp._resp('2032-01-09 10:00:00+00', 1);
  perform pg_temp._env('2032-01-12 12:00:00+00', 400);
  perform pg_temp._ok('45', pg_temp._s('2032-01-12 15:00:00+00') = 0, 'A2: segunda 15h, janela sex 15h–dom 15h sem envio próprio: ainda não abre');
  perform pg_temp._ok('46', pg_temp._s('2032-01-13 15:00:00+00') = 1,
                      'A2: terça 15h abre pelos envios do próprio motor, sem nenhum email.sent no email_events');
  -- S8 (A1): o cano certo (messages_received) mudo e o alimentador do email_events normal (respostas e envios)
  perform pg_temp._resp('2032-01-19 10:00:00+00', 1);
  perform pg_temp._env('2032-01-19 12:00:00+00', 400);
  perform pg_temp._ev('email.sent', '2032-01-19 12:00:00+00', 400);
  for v_n in 0 .. 26 loop
    perform pg_temp._ev('email.received', '2032-01-19 10:00:00+00'::timestamptz + v_n * interval '2 hours', 1);
  end loop;
  perform pg_temp._ok('47', pg_temp._s('2032-01-21 15:00:00+00') = 1,
                      'A1: 53 h sem resposta no motor abre mesmo com o email_events recebendo email.received a cada 2 h');
  -- S9 (A1, inverso): respostas chegando ao motor e o email_events mudo há 7 dias
  perform pg_temp._resp('2032-01-27 10:00:00+00', 1);
  perform pg_temp._resp('2032-01-28 14:00:00+00', 1);
  perform pg_temp._env('2032-01-26 12:00:00+00', 400);
  perform pg_temp._ok('48', pg_temp._s('2032-01-28 15:00:00+00') = 0,
                      'A1: resposta no motor há 1 h, email_events mudo: não abre');

  -- ---------------------------------------------------------------- detector do motor sem os ramos 6 e 9
  insert into warmup_log (warmup_id, from_addr, to_addr, direction, status, sent_at, error)
  select gen_random_uuid(), 'zzt-a06@dominio-a06.invalid', 'zzt-a06-' || i || '@dominio-a06.invalid', 'open', s,
         now() - interval '5 minutes', 'zzt-a06'
    from generate_series(1, 3) i, lateral (select case when i = 1 then 'sent' else 'failed' end as s) x;
  execute 'select count(*) from (' || c_r9 || E'\n) x' into v_n;
  perform pg_temp._ok('32', v_n = 1, 'fixture viva: o ramo 9 antigo emitiria resend_down agora');
  execute 'select count(*) from (' || c_r6 || E'\n) x' into v_n;
  perform pg_temp._ok('33', v_n = case when extract(isodow from now()) between 1 and 5
                                        and extract(hour from now() at time zone 'UTC') between 13 and 23 then 1 else 0 end,
                      'fixture viva: o ramo 6 antigo emitiria webhook_silent:email_inbound no horário dele');
  create temp table _t60_det on commit drop as select * from public.ob_engine_alerts();
  perform pg_temp._ok('34', not exists (select 1 from _t60_det where alert_key in ('resend_down', 'webhook_silent:email_inbound')),
                      'detector novo não emite resend_down nem webhook_silent:email_inbound');
  perform pg_temp._ok('35', not exists (select alert_key from _t60_det group by alert_key having count(*) > 1),
                      'uma linha por chave no detector do motor');
  select prosrc into v_corpo from pg_proc where oid = 'public.ob_engine_alerts()'::regprocedure;
  v_pecas := regexp_split_to_array(v_corpo, c_sep);
  select array_agg(md5(x) order by n) into v_x from unnest(v_pecas) with ordinality t(x, n);
  perform pg_temp._ok('36', cardinality(v_pecas) = 17
                        and v_x = '{ca6373c903a71c5217c842158a786b7a,840910c3425e32cc01c43dfefd488414,03f0525955f7c10e457894a2488a06df,b47af131a43ea78a6847f9d4e27d3d1c,b64ea6bc228d565605f84b2e3345c4bb,700fa68c6fd19e344fe55d1c18e9e120,075ea0b1f431b04c8ac888a2be2c6d47,5fe98c30b816665bceedecec6fe9031d,7a1ccc3ff5671914662d71ff4999fca3,abd85cec74b117b8f9a09e5527a51424,e869847c7085a8765f68b5a54f6dfd71,1575b8aedefdd10e3124d182b0e7580b,46e494549cf164ee5c4c5d3b0b95a3b6,9f00c075b993b88884b713ae39da67fb,194b6434284198d0ac0355d4d4c0617c,b8d9857bd26fd5dc39476f33077917b6,fd262020e8bb9647c9428155b078e79f}',
                      '17 ramos, cada um com o md5 de antes (só o 6 e o 9 saíram)');
  perform pg_temp._ok('37', md5(array_to_string(v_pecas[1:5] || array[c_r6] || v_pecas[6:7] || array[c_r9] || v_pecas[8:17], c_sep))
                             = '4274e8ef1a53cdb82778795690e891f6'
                        and md5(c_r6) = 'bc7aeb51324927a421db8cdc732c53eb' and md5(c_r9) = 'ab6705f858c6e8208f4ce8c518c1b7b5',
                      'prova reversa: reinserir os ramos 6 e 9 dá o corpo da 5.0 (4274e8ef)');
  perform pg_temp._ok('38', position('warmup_log' in v_corpo) = 0, 'o detector do motor não lê mais o warmup_log');

  -- ---------------------------------------------------------------- corpos, atributos, agendamentos
  select string_agg(p.oid::regprocedure::text || '=' || left(md5(p.prosrc), 8), ',' order by p.oid::regprocedure::text collate "C") into v_x
    from pg_proc p
   where p.oid in ('public.ob_engine_alerts()'::regprocedure, 'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure,
                   'public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure,
                   'public.ob_email_respostas_limites()'::regprocedure,
                   'public.ob_email_respostas_mudas(timestamptz,boolean)'::regprocedure,
                   'public.ob_tick(boolean,integer,boolean,text[])'::regprocedure,
                   'public.warmup_health_alerts()'::regprocedure);
  -- 09/11 (tarefa 8.0): motivo 87067e8b e fonte email 561c2823 (chave email_events_parado)
-- 11/11 (tarefa 10.0): fonte email 0ad45f1c e motivo 30d968d5 (chave resend_webhook_parado, 10 + 10b)
-- 12/11 (tarefa 11.0): motivo 87741e39 (lado C e fechamento N de M; a fonte email não muda)
  -- 09/11 (tarefa 8.0b): motivo 2fd40e72 (a fonte email não muda)
  perform pg_temp._ok('39', v_x = 'ob_alert_motivo(text,text,timestamp with time zone)=87741e39,ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)=0ad45f1c,ob_email_respostas_limites()=449fc410,ob_email_respostas_mudas(timestamp with time zone,boolean)=7a813236,ob_engine_alerts()=85efb7fe,ob_tick(boolean,integer,boolean,text[])=066a986c,warmup_health_alerts()=fda57e4e', 'md5 dos corpos (ob_tick e warmup_health_alerts intocados): ' || v_x);
  perform pg_temp._ok('40', (select bool_and(not has_function_privilege('anon', p.oid, 'execute')
                                         and not has_function_privilege('authenticated', p.oid, 'execute')
                                         and has_function_privilege('service_role', p.oid, 'execute')
                                         and not p.prosecdef
                                         and p.proconfig = case p.proname when 'ob_email_respostas_limites'
                                                                then array['search_path=""']
                                                                else array['search_path=public'] end)
                               from pg_proc p where p.proname in ('ob_email_respostas_limites', 'ob_email_respostas_mudas'))
                        and (select count(*) from pg_proc p where p.proname in ('ob_email_respostas_limites', 'ob_email_respostas_mudas')) = 2,
                      'as 2 funções novas: só service_role, sem security definer, search_path fixo');
  perform pg_temp._ok('41', (select p.prosecdef and p.proconfig = '{search_path=public}'
                                and not has_function_privilege('anon', p.oid, 'execute')
                               from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure)
                        and (select p.prosecdef and not has_function_privilege('anon', p.oid, 'execute')
                               from pg_proc p where p.oid = 'public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure),
                      'detectores seguem security definer, search_path=public, fechados para anon');
  perform pg_temp._ok('42', not exists (select 1 from cron.job where jobname = 'warmup_health_alert' or command like '%warmup-alert%')
                        and (select count(*) from cron.job where active and jobname in
                               ('ob_engine_alert', 'ob_alert_digest', 'ob_email_higiene', 'ob_tick_email', 'ob_tick_linkedin')) = 5,
                      'nenhum cron do alerta do warm-up; 38, 80, higiene e os 2 ticks ativos');
  perform pg_temp._ok('43', not exists (select 1 from ob_alert_state where source = 'warmup'), 'nenhuma linha da fonte warmup em ob_alert_state');
  perform pg_temp._ok('44', (select count(*) from _t60 where n <> '44') = c_esperado - 1, 'contagem de asserções');

  -- ---------------------------------------------------------------- placar
  select count(*), coalesce(array_agg(n || ' ' || msg order by n) filter (where not ok), '{}')
    into v_total, v_falhas from _t60;
  raise exception 'PLACAR alertas_06: %/% ok (esperado %)%', v_total - cardinality(v_falhas), v_total, c_esperado,
    case when cardinality(v_falhas) > 0 then E' · FALHAS:\n' || array_to_string(v_falhas, E'\n') else '' end;
end;
$suite$;
