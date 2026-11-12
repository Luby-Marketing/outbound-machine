-- =============================================================================
-- alertas_05_calendario_campanha_parada · SUÍTE (tarefa 5.0 de prd-alertas-acionaveis, com os ajustes do review)
--
-- Um `do $suite$` só, que termina SEMPRE em raise exception 'PLACAR …' → a transação volta inteira, com zero
-- resíduo (fixtures `[TESTE 5.0] …`, leads `zzt50-…@example.invalid`, contas `zzt50_…`, mercados `zzt50_m…`).
-- Sem DELETE. Antes de publicar, roda depois do texto da migração na MESMA transação (runner); depois, sozinha.
--
-- Fixtures usam um fuso Etc/GMT±N escolhido para a hora local ser 12h, e janelas em volta disso; as contas de
-- LinkedIn das fixtures ficam em mercados de teste com a MESMA janela da campanha (no LinkedIn conta a janela do
-- mercado). Rodar entre 04h e 23h UTC. As asserções que dependem de o tick rodar HOJE (dia UTC em
-- ob_motor_dias_envio) trocam o esperado quando ele não roda (fim de semana).
-- 06/11 (tarefa 6.0 e decisão K1): o detector tem 17 ramos (o 6 e o 9 saíram; os ramos 8/13/14 da 5.0 são agora as
-- posições 7/11/12 do split) e o limite do ramo 8 é uma janela + 1 h (asserções 17, 30, 59 e 65).
-- =============================================================================
do $suite$
declare
  v_h     int := extract(hour from now() at time zone 'UTC')::int;
  v_off   int;
  v_tz    text;
  v_tick  boolean;
  v_r     record;
  v_x     text;
  v_arr   int[];
  v_es    record;
  v_corpo text;
  v_st_e  uuid; v_st_end uuid; v_st_inv uuid; v_st_msg uuid; v_st_msgd uuid; v_st_invd uuid; v_st_msg0 uuid;
  c1 uuid; c2 uuid; c3 uuid; c4 uuid; c5 uuid; c6 uuid; c7 uuid; c8 uuid; c9 uuid; c9b uuid; c9c uuid; c9d uuid;
  c10 uuid; c11 uuid; c12 uuid; c13 uuid; c14 uuid; cd uuid; cm uuid; ca uuid; cb uuid; ce uuid;
  cq1 uuid; cq2 uuid; cq3 uuid; cq4 uuid; cl uuid;
  v_enr   uuid;
  v_hh    numeric;
  v_i     int := 0;
  v_falhas text[] := '{}';
  v_total int := 0;
  c_esperado constant int := 65;
begin
  if v_h < 4 then
    raise exception 'PLACAR alertas_05: rodar entre 04h e 23h UTC (agora % h)', v_h;
  end if;
  v_off := v_h - 12;
  v_tz  := case when v_off > 0 then 'Etc/GMT+' || v_off when v_off < 0 then 'Etc/GMT' || v_off else 'Etc/GMT' end;
  v_tick := extract(dow from now() at time zone 'UTC')::int = any(public.ob_motor_dias_envio('email'))
        and extract(dow from now() at time zone 'UTC')::int = any(public.ob_motor_dias_envio('linkedin'));

  create temp table _t50 (n text, ok boolean, msg text) on commit drop;
  create function pg_temp._ok(p_n text, p_ok boolean, p_msg text) returns void language sql as
    $f$ insert into pg_temp._t50 values (p_n, coalesce(p_ok, false), p_msg) $f$;
  create function pg_temp._camp(p_nome text, p_status text, p_dias int[], p_ini int, p_fim int, p_tz text)
    returns uuid language plpgsql as $f$
    declare v uuid;
    begin
      insert into ob_campaigns (name, status, active_days, start_hour, end_hour, timezone, invite_note_mode)
      values ('[TESTE 5.0] ' || p_nome, p_status, p_dias, p_ini, p_fim, p_tz, 'none') returning id into v;
      insert into ob_sequences (campaign_id, name, version, is_active) values (v, 'zzt50', 'A', true);
      return v;
    end $f$;
  create function pg_temp._passo(p_camp uuid, p_tipo text, p_ordem int, p_conteudo jsonb) returns uuid
    language plpgsql as $f$
    declare v uuid;
    begin
      insert into ob_steps (sequence_id, sort_order, type, content, is_active)
      select s.id, p_ordem, p_tipo, p_conteudo, true from ob_sequences s where s.campaign_id = p_camp
      returning id into v;
      return v;
    end $f$;
  create function pg_temp._mat(p_camp uuid, p_status text, p_prox uuid, p_venc timestamptz, p_conta text,
                               p_caixa uuid default null)
    returns uuid language plpgsql as $f$
    declare v_l uuid; v uuid;
    begin
      insert into ob_leads (first_name, email) values ('Teste', 'zzt50-' || gen_random_uuid() || '@example.invalid')
      returning id into v_l;
      insert into ob_enrollments (lead_id, campaign_id, sequence_id, status, current_step_id, next_step_id,
                                  next_run_at, assigned_linkedin_account, assigned_email_sender_id)
      select v_l, p_camp, s.id, p_status, p_prox, p_prox, p_venc, p_conta, p_caixa
        from ob_sequences s where s.campaign_id = p_camp
      returning id into v;
      return v;
    end $f$;
  create function pg_temp._envio(p_camp uuid, p_quando timestamptz, p_evento text default 'email_sent')
    returns void language sql as $f$
    insert into ob_activities (enrollment_id, lead_id, campaign_id, channel, event_type, created_at)
    select e.id, e.lead_id, e.campaign_id, case when p_evento like 'li\_%' then 'linkedin' else 'email' end,
           p_evento, p_quando
      from ob_enrollments e where e.campaign_id = p_camp limit 1
  $f$;
  create function pg_temp._visto(p_camp uuid, p_desde timestamptz) returns void language sql as $f$
    insert into ob_campaign_status_visto (campaign_id, status, desde, visto_em)
    select c.id, c.status, p_desde, now() from ob_campaigns c where c.id = p_camp
    on conflict on constraint ob_campaign_status_visto_pkey do update set status = excluded.status, desde = excluded.desde
  $f$;
  create function pg_temp._aberto(p_chave text, p_desde timestamptz, p_detalhe text) returns void language sql as $f$
    insert into ob_alert_state (alert_key, severity, title, detail, opened_at, last_seen_at, notify, source, nivel_avisado)
    values (p_chave, 'error', 'teste', p_detalhe, p_desde, now(), true, 'engine', 2)
  $f$;

  -- ---------------------------------------------------------------- unidade: dias do cron
  perform pg_temp._ok('01', public.ob_motor_dias_cron('*/2 * * * 1-5') = array[1,2,3,4,5], 'dias_cron */2 1-5');
  perform pg_temp._ok('02', public.ob_motor_dias_cron('1-59/2 * * * 1-5') = array[1,2,3,4,5]
                        and public.ob_motor_dias_cron('0 12 * * *') = array[0,1,2,3,4,5,6], 'dias_cron 1-59/2 e *');
  perform pg_temp._ok('03', public.ob_motor_dias_cron('0 9 * * 0,6') = array[0,6]
                        and public.ob_motor_dias_cron('0 9 * * 7') = array[0]
                        and public.ob_motor_dias_cron('0 9 * * 1-3,5') = array[1,2,3,5]
                        and public.ob_motor_dias_cron('0 9 * * */2') = array[0,2,4,6], 'dias_cron listas, 7=dom, passo');
  perform pg_temp._ok('04', public.ob_motor_dias_cron('0 9 * * MON-FRI') is null
                        and public.ob_motor_dias_cron('30 seconds') is null
                        and public.ob_motor_dias_cron('0 9 * * 5-1') is null
                        and public.ob_motor_dias_cron('0 9 * *') is null
                        and public.ob_motor_dias_cron(null) is null, 'dias_cron recusa o que não entende');
  perform pg_temp._ok('05', public.ob_motor_dias_envio('email')
                          = public.ob_motor_dias_cron((select schedule from cron.job where jobname = 'ob_tick_email'))
                        and public.ob_motor_dias_envio('linkedin')
                          = public.ob_motor_dias_cron((select schedule from cron.job where jobname = 'ob_tick_linkedin'))
                        and public.ob_motor_dias_envio('email') = array[1,2,3,4,5], 'dias_envio lê o cron.job (hoje 1-5)');
  begin
    perform public.ob_motor_dias_envio('sms');
    perform pg_temp._ok('06', false, 'dias_envio aceitou canal desconhecido');
  exception when sqlstate '22023' then
    perform pg_temp._ok('06', true, 'dias_envio recusa canal desconhecido');
  end;
  -- B2: o caminho de falha numa cópia do corpo vivo que lê pg_temp._job no lugar de cron.job
  select prosrc into v_corpo from pg_proc where oid = 'public.ob_motor_dias_envio(text)'::regprocedure;
  if (length(v_corpo) - length(replace(v_corpo, 'from cron.job j', ''))) / length('from cron.job j') <> 1 then
    raise exception 'PLACAR alertas_05: o corpo de ob_motor_dias_envio não lê "from cron.job j" 1 vez';
  end if;
  create temp table _job (id serial, jobname text, schedule text, active boolean) on commit drop;
  execute format('create function pg_temp._dias(p_canal text) returns integer[] language plpgsql as %L',
                 replace(v_corpo, 'from cron.job j', 'from pg_temp._job j'));
  execute format('create function pg_temp._dias_falha(p_canal text) returns integer[] language plpgsql as %L',
                 replace(v_corpo, 'from cron.job j', 'from pg_temp._job_que_nao_existe j'));
  insert into _job (jobname, schedule, active) values ('ob_tick_email', '0 9 * * 0,6', true);
  v_arr := pg_temp._dias('email');
  perform pg_temp._ok('07', v_arr = array[0,6], 'cópia lê a tabela de teste (0,6)');
  perform pg_temp._ok('08', pg_temp._dias('linkedin') = array[1,2,3,4,5], 'agendamento ausente: seg–sex');
  insert into _job (jobname, schedule, active) values ('ob_tick_email', '0 9 * * 0,6', true);
  perform pg_temp._ok('09', pg_temp._dias('email') = array[1,2,3,4,5]
                        and pg_temp._dias_falha('email') = array[1,2,3,4,5], 'duplicado e falha de leitura: seg–sex');
  update _job set jobname = 'outro' where id = 1;
  update _job set schedule = '0 9 * * MON-FRI' where id = 2;
  perform pg_temp._ok('10', pg_temp._dias('email') = array[1,2,3,4,5], 'formato que não entende: seg–sex');
  update _job set schedule = '0 9 * * 0,6', active = false where id = 2;
  perform pg_temp._ok('11', pg_temp._dias('email') = array[1,2,3,4,5], 'tick desligado: seg–sex');

  -- ---------------------------------------------------------------- unidade: horas de envio
  perform pg_temp._ok('12', public.ob_motor_horas_janela('America/New_York', array[0,1,2,3,4,5,6], 7, 22, array[1,2,3,4,5],
                        '2026-11-06 21:00Z', '2026-11-09 03:00Z') = 6,
                      'sexta 16h-19h NY conta; sexta 19h-22h NY (sábado UTC) e sábado não; domingo 19h-22h NY (segunda UTC) conta');
  perform pg_temp._ok('13', public.ob_motor_horas_janela('America/New_York', array[1,2,3,4,5], 9, 18, array[1,2,3,4,5],
                        '2026-11-06 21:00Z', '2026-11-09 03:00Z') = 2, 'campanha de 5 dias no mesmo intervalo: só sexta 16h-18h');
  perform pg_temp._ok('14', public.ob_motor_horas_janela('America/New_York', array[0,1,2,3,4,5,6], 9, 18, array[1,2,3,4,5],
                        '2026-11-07 03:00Z', '2026-11-09 00:00Z') = 0, 'sábado e domingo de campanha de 7 dias: zero');
  perform pg_temp._ok('15', public.ob_motor_horas_janela('America/New_York', array[1,2,3,4,5], 9, 18, array[1,2,3,4,5],
                        '2026-10-30 13:30Z', '2026-10-30 22:30Z') = 8.5
                        and public.ob_motor_horas_janela('America/New_York', array[1,2,3,4,5], 9, 18, array[1,2,3,4,5],
                        '2026-11-02 13:30Z', '2026-11-02 23:30Z') = 9
                        and public.ob_motor_horas_janela('America/New_York', array[1,2,3,4,5], 9, 18, array[1,2,3,4,5],
                        '2026-10-30 00:00Z', '2026-11-03 00:00Z') = 18, 'horário de verão: 13-22 UTC (EDT), 14-23 UTC (EST)');
  perform pg_temp._ok('16', public.ob_motor_horas_janela('America/New_York', array[1,2,3,4,5], 9, 18, array[1,2,3,4,5],
                        '2026-09-01 00:00Z', '2026-11-06 20:00Z') = 44
                        and public.ob_motor_horas_janela('America/New_York', array[1,2,3,4,5], 9, 18, array[1,2,3,4,5],
                        null, '2026-11-06 20:00Z') = 44
                        and public.ob_motor_horas_janela('America/New_York', array[1,2,3,4,5], 9, 18, array[1,2,3,4,5],
                        '2026-11-06 20:00Z', '2026-11-06 19:00Z') = 0
                        and public.ob_motor_horas_janela('America/New_York', array[1,2,3,4,5], 9, 18, array[]::int[],
                        null, '2026-11-06 20:00Z') = 0, 'lookback de 7 dias (44h), desde nulo, desde > até, tick sem dia');
  perform pg_temp._ok('17', public.ob_motor_limite_sem_envio(9) = 10, 'K1 (Karime, 06/11): limite do ramo 8 = uma janela + 1 h');
  perform pg_temp._ok('18', (select md5(prosrc) from pg_proc where proname = 'ob_tick') = '066a986c4aecb2dc61daae7a534b951c',
                      'o ob_tick mudou: reveja ob_motor_pendentes_por_tipo (gate de aceite, prazo em dias, 1º grau, janela)');

  -- ---------------------------------------------------------------- fixtures: mercados e contas
  insert into li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values ('zzt50_m0', v_tz, 0, 23, false, true), ('zzt50_m8', v_tz, 8, 20, false, true),
         ('zzt50_m11', v_tz, 11, 20, false, true), ('zzt50_m14', v_tz, 14, 20, false, true),
         ('zzt50_mny', 'America/New_York', 9, 19, true, true);
  insert into li_senders (unipile_account_id, display_name, market, active, daily_invite_cap, daily_message_cap, weekly_invite_cap)
  values ('zzt50_ok', 'Teste 5.0 ok', 'zzt50_m0', true, 20, 20, 100),
         ('zzt50_ok8', 'Teste 5.0 ok8', 'zzt50_m8', true, 20, 20, 100),
         ('zzt50_ok11', 'Teste 5.0 ok11', 'zzt50_m11', true, 20, 20, 100),
         ('zzt50_ok14', 'Teste 5.0 ok14', 'zzt50_m14', true, 20, 20, 100),
         ('zzt50_ny', 'Teste 5.0 ny', 'zzt50_mny', true, 20, 20, 100),
         ('zzt50_off', 'Teste 5.0 off', 'zzt50_m0', false, 20, 20, 100),
         ('zzt50_off2', 'Teste 5.0 off2', 'zzt50_m0', false, 20, 20, 100),
         ('zzt50_off3', 'Teste 5.0 off3', 'zzt50_m0', false, 20, 20, 100);
  perform pg_temp._ok('19', (select count(*) from ob_sender_health where channel = 'linkedin' and flag = 'ok'
                               and account in ('zzt50_ok', 'zzt50_ok8', 'zzt50_ok11', 'zzt50_ok14')) = 4,
                      'pré-condição: contas de teste com folga (flag ok)');

  -- ---------------------------------------------------------------- fixtures do ramo 8 e da pendência
  -- C1 laço de reagendamento (Auto Lenders): e-mail vencendo em 2 min, sem envio há 8 dias, janela 0-23 todo dia
  c1 := pg_temp._camp('laco', 'active', array[0,1,2,3,4,5,6], 0, 23, v_tz);
  v_st_e := pg_temp._passo(c1, 'email', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c1, 'active', v_st_e, now() + interval '2 minutes', null);
  perform pg_temp._envio(c1, now() - interval '8 days');
  perform pg_temp._visto(c1, now() - interval '30 days');
  -- C2 TP email: todo mundo esperando o passo end
  c2 := pg_temp._camp('espera end', 'active', array[0,1,2,3,4,5,6], 0, 23, v_tz);
  v_st_end := pg_temp._passo(c2, 'end', 2, '{}');
  perform pg_temp._passo(c2, 'email', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c2, 'waiting', v_st_end, now() - interval '1 hour', null);
  perform pg_temp._envio(c2, now() - interval '8 days');
  perform pg_temp._visto(c2, now() - interval '30 days');
  -- C3 cadência esperando prazo: próximo e-mail daqui a 2 dias
  c3 := pg_temp._camp('espera prazo', 'active', array[0,1,2,3,4,5,6], 0, 23, v_tz);
  v_st_e := pg_temp._passo(c3, 'email', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c3, 'waiting', v_st_e, now() + interval '2 days', null);
  perform pg_temp._envio(c3, now() - interval '8 days');
  perform pg_temp._visto(c3, now() - interval '30 days');
  -- C4 reativada há 1 h
  c4 := pg_temp._camp('reativada', 'active', array[0,1,2,3,4,5,6], 0, 23, v_tz);
  v_st_e := pg_temp._passo(c4, 'email', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c4, 'active', v_st_e, now() - interval '20 hours', null);
  perform pg_temp._envio(c4, now() - interval '8 days');
  perform pg_temp._visto(c4, now() - interval '1 hour');
  -- C5 janela fechada agora (14-23 local, são 12h): e-mail estacionado na próxima abertura
  c5 := pg_temp._camp('janela fechada', 'active', array[0,1,2,3,4,5,6], 14, 23, v_tz);
  v_st_e := pg_temp._passo(c5, 'email', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c5, 'active', v_st_e, public.ob_next_sending_day(0, array[0,1,2,3,4,5,6], 14, v_tz), null);
  perform pg_temp._envio(c5, now() - interval '8 days');
  perform pg_temp._visto(c5, now() - interval '30 days');
  -- CL LinkedIn só esperando aceite e prazo D+3
  cl := pg_temp._camp('espera aceite', 'active', array[0,1,2,3,4,5,6], 0, 23, v_tz);
  v_st_inv := pg_temp._passo(cl, 'linkedin_invite', 1, '{"language":"en-US"}');
  v_st_msg := pg_temp._passo(cl, 'linkedin_message', 2, '{"language":"en-US"}');
  v_st_msgd := pg_temp._passo(cl, 'linkedin_message', 3, '{"language":"en-US","days":3}');
  v_enr := pg_temp._mat(cl, 'waiting', v_st_msg, now() + interval '5 minutes', 'zzt50_ok');
  insert into li_outbox (unipile_account_id, ob_enrollment_id, connection_sent_at, connection_accepted_at)
  values ('zzt50_ok', v_enr, now() - interval '2 days', null);
  v_enr := pg_temp._mat(cl, 'waiting', v_st_msgd, now() + interval '5 minutes', 'zzt50_ok');
  insert into li_outbox (unipile_account_id, ob_enrollment_id, connection_sent_at, connection_accepted_at)
  values ('zzt50_ok', v_enr, now() - interval '3 days', now() - interval '1 day');
  perform pg_temp._envio(cl, now() - interval '8 days', 'li_message_sent');
  perform pg_temp._visto(cl, now() - interval '30 days');
  -- C12 laço de CONVITE com uma MENSAGEM enviada há 10 min (Talent Pool US offer, 06/11 19:45)
  c12 := pg_temp._camp('laco convite', 'active', array[0,1,2,3,4,5,6], 0, 23, v_tz);
  v_st_inv := pg_temp._passo(c12, 'linkedin_invite', 1, '{"language":"en-US"}');
  perform pg_temp._passo(c12, 'linkedin_message', 2, '{"language":"en-US"}');
  perform pg_temp._mat(c12, 'active', v_st_inv, now() + interval '2 minutes', 'zzt50_ok');
  perform pg_temp._mat(c12, 'active', v_st_inv, now() + interval '30 minutes', 'zzt50_ok');   -- sondagem de 45 min
  perform pg_temp._envio(c12, now() - interval '8 days', 'li_invite_sent');
  perform pg_temp._envio(c12, now() - interval '10 minutes', 'li_message_sent');
  perform pg_temp._visto(c12, now() - interval '30 days');
  -- C13 multicanal: e-mail parado há 8 dias, convite enviado há 5 min
  c13 := pg_temp._camp('multicanal', 'active', array[0,1,2,3,4,5,6], 0, 23, v_tz);
  v_st_e := pg_temp._passo(c13, 'email', 1, '{"language":"en-US"}');
  v_st_inv := pg_temp._passo(c13, 'linkedin_invite', 2, '{"language":"en-US"}');
  perform pg_temp._mat(c13, 'active', v_st_e, now() + interval '2 minutes', null);
  perform pg_temp._mat(c13, 'active', v_st_inv, now() + interval '2 minutes', 'zzt50_ok');
  perform pg_temp._envio(c13, now() - interval '8 days', 'email_sent');
  perform pg_temp._envio(c13, now() - interval '5 minutes', 'li_invite_sent');
  perform pg_temp._visto(c13, now() - interval '30 days');
  -- CD pendência × ob_tick (M2): DISTANCE_1 e FIRST são 1º grau; prazo só em mensagem; sem li_outbox
  cd := pg_temp._camp('pendencia tick', 'active', array[0,1,2,3,4,5,6], 0, 23, v_tz);
  v_st_msgd := pg_temp._passo(cd, 'linkedin_message', 1, '{"language":"en-US","days":3}');
  v_st_invd := pg_temp._passo(cd, 'linkedin_invite', 2, '{"language":"en-US","days":3}');
  v_st_msg0 := pg_temp._passo(cd, 'linkedin_message', 3, '{"language":"en-US"}');
  v_enr := pg_temp._mat(cd, 'waiting', v_st_msgd, now() + interval '5 minutes', 'zzt50_ok');
  insert into li_outbox (unipile_account_id, ob_enrollment_id, connection_sent_at, connection_accepted_at, network_distance)
  values ('zzt50_ok', v_enr, now() - interval '3 days', now() - interval '1 day', 'DISTANCE_1');
  v_enr := pg_temp._mat(cd, 'waiting', v_st_msgd, now() + interval '5 minutes', 'zzt50_ok');
  insert into li_outbox (unipile_account_id, ob_enrollment_id, connection_sent_at, connection_accepted_at, network_distance)
  values ('zzt50_ok', v_enr, now() - interval '3 days', now() - interval '1 day', 'FIRST_DEGREE');
  v_enr := pg_temp._mat(cd, 'active', v_st_invd, now() + interval '2 minutes', 'zzt50_ok');
  insert into li_outbox (unipile_account_id, ob_enrollment_id, created_at) values ('zzt50_ok', v_enr, now() - interval '1 day');
  perform pg_temp._mat(cd, 'active', v_st_msgd, now() + interval '2 minutes', 'zzt50_ok');   -- sem li_outbox, prazo 3: segura
  perform pg_temp._mat(cd, 'active', v_st_msg0, now() + interval '2 minutes', 'zzt50_ok');   -- sem li_outbox, sem prazo: pendente
  -- CM janela do mercado (NY 9-19 seg-sex) × janela da campanha (NY 9-18)
  cm := pg_temp._camp('janela do mercado', 'paused', array[1,2,3,4,5], 9, 18, 'America/New_York');
  v_st_inv := pg_temp._passo(cm, 'linkedin_invite', 1, '{"language":"en-US"}');
  v_st_e := pg_temp._passo(cm, 'email', 2, '{"language":"en-US"}');
  perform pg_temp._mat(cm, 'active', v_st_inv, now() + interval '1 day', 'zzt50_ny');

  perform pg_temp._ok('20', public.ob_motor_canais_campanha(c1) = array['email']
                        and public.ob_motor_canais_campanha(cl) = array['linkedin']
                        and public.ob_motor_canais_campanha(gen_random_uuid()) = array['email','linkedin'],
                      'canais pela sequência ativa; sem passo de envio, os dois');
  perform pg_temp._ok('21', public.ob_motor_horas_envio(c1, '2026-10-30 20:00Z', '2026-11-06 20:00Z')
                          = public.ob_motor_horas_janela(v_tz, array[0,1,2,3,4,5,6], 0, 23,
                              public.ob_motor_dias_envio('email'), '2026-10-30 20:00Z', '2026-11-06 20:00Z')
                        and public.ob_motor_horas_envio(gen_random_uuid(), null, now()) is null,
                      'horas_envio = janela da campanha × dias do tick (e-mail); campanha inexistente = nulo');
  select * into v_r from public.ob_motor_horas_envio_canal(cm, 'linkedin', '2026-11-02 14:00Z', '2026-11-03 14:00Z');
  perform pg_temp._ok('22', v_r.horas = 10 and v_r.janela = 10
                        and (select h.horas from public.ob_motor_horas_envio_canal(cm, 'email', '2026-11-02 14:00Z',
                                                                                  '2026-11-03 14:00Z') h) = 9,
                      'LinkedIn na janela do mercado (9-19 NY = 10h), e-mail na da campanha (9-18 = 9h)');
  perform pg_temp._ok('23', public.ob_motor_pendente_ate(c1) = now() + interval '15 minutes'
                        and public.ob_motor_pendente_ate(c5)
                            = public.ob_next_sending_day(0, array[0,1,2,3,4,5,6], 14, v_tz) + interval '15 minutes',
                      'pendente_ate: agora + 15 min; janela fechada, próxima abertura + 15 min');
  perform pg_temp._ok('24', public.ob_motor_envios_pendentes(c1) = 1 and public.ob_motor_envios_pendentes(c5) = 1,
                      'pendente: laço vencendo em 2 min; e-mail estacionado na próxima abertura');
  perform pg_temp._ok('25', public.ob_motor_envios_pendentes(c2) = 0 and public.ob_motor_envios_pendentes(c3) = 0,
                      'não pendente: esperando end; esperando prazo de 2 dias');
  perform pg_temp._ok('26', public.ob_motor_envios_pendentes(cl) = 0,
                      'não pendente: mensagem esperando aceite; mensagem D+3 aceita ontem');
  update li_outbox set connection_accepted_at = now() - interval '5 days' where ob_enrollment_id in
    (select e.id from ob_enrollments e where e.campaign_id = cl);
  perform pg_temp._ok('27', public.ob_motor_envios_pendentes(cl) = 2, 'aceite e prazo vencido: 2 pendentes');
  update li_outbox set connection_accepted_at = null where ob_enrollment_id in
    (select e.id from ob_enrollments e where e.campaign_id = cl and e.next_step_id = v_st_msg);
  update li_outbox set connection_accepted_at = now() - interval '1 day' where ob_enrollment_id in
    (select e.id from ob_enrollments e where e.campaign_id = cl and e.next_step_id = (select s.id from ob_steps s
      join ob_sequences q on q.id = s.sequence_id where q.campaign_id = cl and s.sort_order = 3));
  perform pg_temp._ok('28', (select jsonb_object_agg(p.familia, p.n) from public.ob_motor_pendentes_por_tipo(cd) p)
                             = '{"linkedin_invite": 1, "linkedin_message": 3}'::jsonb,
                      'pendência = ob_tick: DISTANCE_1 e FIRST são 1º grau, prazo só em mensagem, sem li_outbox segura o prazo');
  perform pg_temp._ok('29', (select jsonb_object_agg(p.familia, p.n) from public.ob_motor_pendentes_por_tipo(c13) p)
                             = '{"email": 1, "linkedin_invite": 1}'::jsonb, 'pendência por tipo (multicanal)');

  -- ---------------------------------------------------------------- fixtures do ramo 14
  c6 := pg_temp._camp('janela abriu', 'active', array[0,1,2,3,4,5,6], 11, 20, v_tz);
  v_st_inv := pg_temp._passo(c6, 'linkedin_invite', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c6, 'active', v_st_inv, now() - interval '4 hours', 'zzt50_ok11');
  perform pg_temp._envio(c6, now() - interval '20 hours', 'li_invite_sent');
  perform pg_temp._visto(c6, now() - interval '30 days');
  c7 := pg_temp._camp('parada de verdade', 'active', array[0,1,2,3,4,5,6], 8, 20, v_tz);
  v_st_inv := pg_temp._passo(c7, 'linkedin_invite', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c7, 'active', v_st_inv, now() - interval '4 hours', 'zzt50_ok8');
  perform pg_temp._envio(c7, now() - interval '20 hours', 'li_invite_sent');
  perform pg_temp._visto(c7, now() - interval '30 days');
  c8 := pg_temp._camp('reativada 14', 'active', array[0,1,2,3,4,5,6], 8, 20, v_tz);
  v_st_inv := pg_temp._passo(c8, 'linkedin_invite', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c8, 'active', v_st_inv, now() - interval '4 hours', 'zzt50_ok8');
  perform pg_temp._envio(c8, now() - interval '20 hours', 'li_invite_sent');
  perform pg_temp._visto(c8, now() - interval '1 hour');
  c9 := pg_temp._camp('retencao fechada', 'active', array[0,1,2,3,4,5,6], 14, 20, v_tz);
  v_st_inv := pg_temp._passo(c9, 'linkedin_invite', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c9, 'active', v_st_inv, now() - interval '4 hours', 'zzt50_ok14');
  perform pg_temp._envio(c9, now() - interval '20 hours', 'li_invite_sent');
  perform pg_temp._visto(c9, now() - interval '30 days');
  perform pg_temp._aberto('campaign_starved:' || c9, now() - interval '2 hours', '[TESTE] · envio parado: convites · x');
  c9b := pg_temp._camp('retencao abriu', 'active', array[0,1,2,3,4,5,6], 11, 20, v_tz);
  v_st_inv := pg_temp._passo(c9b, 'linkedin_invite', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c9b, 'active', v_st_inv, now() - interval '4 hours', 'zzt50_ok11');
  perform pg_temp._envio(c9b, now() - interval '20 hours', 'li_invite_sent');
  perform pg_temp._visto(c9b, now() - interval '30 days');
  perform pg_temp._aberto('campaign_starved:' || c9b, now() - interval '20 hours', '[TESTE] · envio parado: convites · x');
  c9c := pg_temp._camp('retencao avaliavel', 'active', array[0,1,2,3,4,5,6], 8, 20, v_tz);
  v_st_inv := pg_temp._passo(c9c, 'linkedin_invite', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c9c, 'active', v_st_inv, now() + interval '1 day', 'zzt50_ok8');
  perform pg_temp._envio(c9c, now() - interval '20 hours', 'li_invite_sent');
  perform pg_temp._visto(c9c, now() - interval '30 days');
  perform pg_temp._aberto('campaign_starved:' || c9c, now() - interval '5 hours', '[TESTE] · envio parado: convites · x');
  -- C9d retenção com envio de OUTRO tipo (mensagem) depois da abertura: segue retida
  c9d := pg_temp._camp('retencao outro tipo', 'active', array[0,1,2,3,4,5,6], 14, 20, v_tz);
  v_st_inv := pg_temp._passo(c9d, 'linkedin_invite', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c9d, 'active', v_st_inv, now() - interval '4 hours', 'zzt50_ok14');
  perform pg_temp._envio(c9d, now() - interval '20 hours', 'li_invite_sent');
  perform pg_temp._envio(c9d, now() - interval '10 minutes', 'li_message_sent');
  perform pg_temp._visto(c9d, now() - interval '30 days');
  perform pg_temp._aberto('campaign_starved:' || c9d, now() - interval '2 hours', '[TESTE] · envio parado: convites · x');
  c10 := pg_temp._camp('retencao enviou', 'active', array[0,1,2,3,4,5,6], 14, 20, v_tz);
  v_st_inv := pg_temp._passo(c10, 'linkedin_invite', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c10, 'active', v_st_inv, now() - interval '4 hours', 'zzt50_ok14');
  perform pg_temp._envio(c10, now() - interval '30 minutes', 'li_invite_sent');
  perform pg_temp._visto(c10, now() - interval '30 days');
  perform pg_temp._aberto('campaign_starved:' || c10, now() - interval '2 hours', '[TESTE] · envio parado: convites · x');
  c11 := pg_temp._camp('retencao pausada', 'paused', array[0,1,2,3,4,5,6], 14, 20, v_tz);
  v_st_inv := pg_temp._passo(c11, 'linkedin_invite', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c11, 'active', v_st_inv, now() - interval '4 hours', 'zzt50_ok14');
  perform pg_temp._envio(c11, now() - interval '20 hours', 'li_invite_sent');
  perform pg_temp._aberto('campaign_starved:' || c11, now() - interval '2 hours', '[TESTE] · envio parado: convites · x');

  -- ---------------------------------------------------------------- fixtures do ramo 5
  ca := pg_temp._camp('remetente A', 'active', array[1,2,3,4,5], 9, 18, v_tz);
  v_st_end := pg_temp._passo(ca, 'end', 1, '{}');
  cb := pg_temp._camp('remetente B pausada', 'paused', array[1,2,3,4,5], 9, 18, v_tz);
  perform pg_temp._passo(cb, 'end', 1, '{}');
  for v_i in 1..2 loop perform pg_temp._mat(ca, 'waiting', v_st_end, now() + interval '3 days', 'zzt50_off'); end loop;
  for v_i in 1..5 loop perform pg_temp._mat(cb, 'waiting', null, now() + interval '3 days', 'zzt50_off'); end loop;
  for v_i in 1..3 loop perform pg_temp._mat(cb, 'active', null, now() + interval '3 days', 'zzt50_off2'); end loop;
  cq1 := pg_temp._camp('remetente Q1', 'active', array[1,2,3,4,5], 9, 18, v_tz);
  cq2 := pg_temp._camp('remetente Q2', 'active', array[1,2,3,4,5], 9, 18, v_tz);
  cq3 := pg_temp._camp('remetente Q3', 'active', array[1,2,3,4,5], 9, 18, v_tz);
  cq4 := pg_temp._camp('remetente Q4', 'active', array[1,2,3,4,5], 9, 18, v_tz);
  for v_i in 1..4 loop perform pg_temp._mat(cq1, 'waiting', null, now() + interval '3 days', 'zzt50_off3'); end loop;
  for v_i in 1..3 loop perform pg_temp._mat(cq2, 'waiting', null, now() + interval '3 days', 'zzt50_off3'); end loop;
  for v_i in 1..2 loop perform pg_temp._mat(cq3, 'waiting', null, now() + interval '3 days', 'zzt50_off3'); end loop;
  perform pg_temp._mat(cq4, 'waiting', null, now() + interval '3 days', 'zzt50_off3');
  -- B3: caixa de e-mail inativa (uma pausada real; só referência por FK, nada nela muda)
  select es.id, es.from_email into v_es from email_senders es where es.status <> 'active' order by es.id limit 1;
  ce := pg_temp._camp('remetente E', 'active', array[1,2,3,4,5], 9, 18, v_tz);
  perform pg_temp._passo(ce, 'end', 1, '{}');
  for v_i in 1..2 loop perform pg_temp._mat(ce, 'waiting', null, now() + interval '3 days', null, v_es.id); end loop;

  -- ---------------------------------------------------------------- o detector
  -- C14 borda do K1 (06/11, "uma janela + 1 h"): janela 0-23 (23 h), último e-mail há 24 h 30 min = ~23,5 h de envio
  -- (de terça a sexta UTC): abriria com "uma janela" e não abre com "+ 1 h"
  c14 := pg_temp._camp('limite mais 1h', 'active', array[0,1,2,3,4,5,6], 0, 23, v_tz);
  v_st_e := pg_temp._passo(c14, 'email', 1, '{"language":"en-US"}');
  perform pg_temp._mat(c14, 'active', v_st_e, now() + interval '2 minutes', null);
  perform pg_temp._envio(c14, now() - interval '24 hours 30 minutes');
  perform pg_temp._visto(c14, now() - interval '30 days');
  select h.horas into v_hh from public.ob_motor_horas_envio_canal(c14, 'email', now() - interval '24 hours 30 minutes', now()) h;

  create temp table _t50_det on commit drop as select * from public.ob_engine_alerts();

  perform pg_temp._ok('30', exists (select 1 from _t50_det where alert_key = 'campaign_stale:' || c1
                                      and title = 'Campanha sem envio'
                                      and detail like '%envio parado: e-mails (1 pendente(s), %h de janela de envio sem enviar, limite 24h, último em %'),
                      'ramo 8 abre no laço de reagendamento (verdadeiro positivo, Auto Lenders)');
  perform pg_temp._ok('31', not exists (select 1 from _t50_det where alert_key = 'campaign_stale:' || c2),
                      'ramo 8 não abre com todos esperando o end (TP email)');
  perform pg_temp._ok('32', not exists (select 1 from _t50_det where alert_key = 'campaign_stale:' || c3),
                      'ramo 8 não abre com a cadência esperando prazo');
  perform pg_temp._ok('33', not exists (select 1 from _t50_det where alert_key = 'campaign_stale:' || c4),
                      'ramo 8 não abre logo depois da reativação');
  perform pg_temp._ok('34', exists (select 1 from _t50_det where alert_key = 'campaign_stale:' || c5),
                      'ramo 8 segue aberto com a janela fechada (e-mail estacionado na próxima abertura)');
  perform pg_temp._ok('35', not exists (select 1 from _t50_det where alert_key = 'campaign_stale:' || cl),
                      'ramo 8 não abre com o LinkedIn só esperando aceite e prazo');
  select detail into v_x from _t50_det where alert_key = 'campaign_stale:' || c12;
  perform pg_temp._ok('36', v_x like '%envio parado: convites (2 pendente(s)%' and v_x not like '%mensagens (%',
                      'A1: laço de convites segue aberto com uma mensagem enviada há 10 min');
  select detail into v_x from _t50_det where alert_key = 'campaign_stale:' || c13;
  perform pg_temp._ok('37', v_x like '%envio parado: e-mails (1 pendente(s)%' and v_x not like '%convites (%',
                      'A1: multicanal — e-mail parado não fica escondido pelo LinkedIn que envia');
  perform pg_temp._ok('65', not exists (select 1 from _t50_det where alert_key = 'campaign_stale:' || c14)
                        and (extract(isodow from now() at time zone 'UTC') not between 2 and 5 or (v_hh >= 23 and v_hh < 24)),
                      'K1: ' || coalesce(trim_scale(round(v_hh, 2))::text, '?') || ' h de envio, entre uma janela (23) e uma janela + 1 h (24): não abre');

  perform pg_temp._ok('38', not exists (select 1 from _t50_det where alert_key = 'campaign_starved:' || c6),
                      'ramo 14 não abre com a janela aberta há 1 h (Partner Network às 10h)');
  perform pg_temp._ok('39', exists (select 1 from _t50_det where alert_key = 'campaign_starved:' || c7
                                      and detail like '%envio parado: convites · PARADA há %h de janela de envio:%') = v_tick,
                      'ramo 14 abre com 3+ horas de envio paradas (só se o tick roda hoje)');
  perform pg_temp._ok('40', not exists (select 1 from _t50_det where alert_key = 'campaign_starved:' || c8),
                      'ramo 14 não abre logo depois da reativação');
  perform pg_temp._ok('41', exists (select 1 from _t50_det where alert_key = 'campaign_starved:' || c9
                                      and detail like '%envio parado: convites · fora do horário de envio%'),
                      'retenção: janela fechada mantém a chave aberta, sem "recuperado"');
  perform pg_temp._ok('42', exists (select 1 from _t50_det where alert_key = 'campaign_starved:' || c9b),
                      'retenção: nas 3 primeiras horas da janela seguinte a chave segue aberta');
  perform pg_temp._ok('43', exists (select 1 from _t50_det where alert_key = 'campaign_starved:' || c9c) = not v_tick,
                      'retenção acaba quando a regra volta a ser avaliável (fila não vencida: fecha)');
  perform pg_temp._ok('44', exists (select 1 from _t50_det where alert_key = 'campaign_starved:' || c9d),
                      'A1: retenção NÃO acaba com envio de outro tipo (mensagem com convites parados)');
  perform pg_temp._ok('45', not exists (select 1 from _t50_det where alert_key = 'campaign_starved:' || c10),
                      'retenção acaba com envio do tipo parado depois da abertura');
  perform pg_temp._ok('46', not exists (select 1 from _t50_det where alert_key = 'campaign_starved:' || c11),
                      'retenção acaba com a campanha pausada');

  select detail into v_x from _t50_det where alert_key = 'sender_stuck:linkedin:zzt50_off';
  perform pg_temp._ok('47', v_x like '% · 2 pessoa(s) parada(s) em campanha ativa: [TESTE 5.0] remetente A'
                        and v_x not like '%remetente B%', 'ramo 5 conta só campanha ativa e nomeia a campanha');
  perform pg_temp._ok('48', not exists (select 1 from _t50_det where alert_key = 'sender_stuck:linkedin:zzt50_off2'),
                      'ramo 5 não abre com fila só de campanha pausada (Daniel, 05/11)');
  select detail into v_x from _t50_det where alert_key = 'sender_stuck:linkedin:zzt50_off3';
  perform pg_temp._ok('49', v_x = 'linkedin · Teste 5.0 off3 · 10 pessoa(s) parada(s) em campanha ativa: '
                                 || '[TESTE 5.0] remetente Q1, [TESTE 5.0] remetente Q2, [TESTE 5.0] remetente Q3'
                                 || ' e mais 1 campanha(s)', 'ramo 5 nomeia até 3 campanhas, da maior fila para a menor');
  perform pg_temp._ok('50', exists (select 1 from _t50_det where alert_key = 'sender_stuck:email:' || v_es.from_email
                                      and detail like 'email · %[TESTE 5.0] remetente E%'),
                      'ramo 5 de e-mail: caixa inativa com fila de campanha ativa (chave pela caixa)');

  -- ---------------------------------------------------------------- motivo do fechamento
  select * into v_r from public.ob_alert_motivo('campaign_stale:' || c2, 'engine', now() - interval '1 hour');
  perform pg_temp._ok('51', v_r.classe = 'encerrado' and v_r.motivo like 'Sem envio pendente:%um aceite%',
                      'motivo: TP email esperando end = sem envio pendente');
  select * into v_r from public.ob_alert_motivo('campaign_stale:' || c3, 'engine', now() - interval '1 hour');
  perform pg_temp._ok('52', v_r.classe = 'encerrado' and v_r.motivo like 'Sem envio pendente:%',
                      'motivo: esperando prazo = sem envio pendente');
  select * into v_r from public.ob_alert_motivo('campaign_starved:' || c10, 'engine', now() - interval '2 hours');
  perform pg_temp._ok('53', v_r.classe = 'resolvido' and v_r.motivo = 'A campanha voltou a enviar o que estava parado.',
                      'motivo: envio do tipo parado depois da abertura = resolvido');
  select * into v_r from public.ob_alert_motivo('campaign_starved:' || c11, 'engine', now() - interval '2 hours');
  perform pg_temp._ok('54', v_r.classe = 'encerrado' and v_r.motivo = 'A campanha foi pausada, sem envio desde o aviso.',
                      'motivo: campanha pausada = encerrado');
  select * into v_r from public.ob_alert_motivo('sender_stuck:linkedin:zzt50_off2', 'engine', now() - interval '1 hour');
  perform pg_temp._ok('55', v_r.classe = 'encerrado' and v_r.motivo like 'As campanhas com fila neste remetente estão pausadas%',
                      'motivo: remetente com fila só de campanha pausada');
  -- A1: o aviso do laço de convites (detalhe do detector), aberto há 1 h; a mensagem de 10 min atrás não é prova
  perform pg_temp._aberto('campaign_stale:' || c12, now() - interval '1 hour',
                          (select d.detail from _t50_det d where d.alert_key = 'campaign_stale:' || c12));
  select * into v_r from public.ob_alert_motivo('campaign_stale:' || c12, 'engine', now() - interval '1 hour');
  perform pg_temp._ok('56', v_r.classe is distinct from 'resolvido',
                      'A1: mensagem de outro tipo não fecha 🟢 o laço de convites');
  perform pg_temp._envio(c12, now() - interval '1 minute', 'li_invite_sent');
  select * into v_r from public.ob_alert_motivo('campaign_stale:' || c12, 'engine', now() - interval '1 hour');
  perform pg_temp._ok('57', v_r.classe = 'resolvido', 'A1: convite enviado depois do aviso = resolvido');
  perform pg_temp._ok('58', not public.ob_motor_envio_parado_voltou('campaign_stale:sem-estado', c12, now() - interval '1 day')
                        and not public.ob_motor_envio_parado_voltou('campaign_starved:' || c2, c2, now() - interval '9 days'),
                      'sem estado ou sem tipo legível: sem prova de solução');

  -- ---------------------------------------------------------------- forma do detector
  select array_agg(md5(x) order by n) into v_x
    from regexp_split_to_table((select prosrc from pg_proc where oid = 'public.ob_engine_alerts()'::regprocedure),
                               E'\n  union all\n') with ordinality t(x, n)
   where n not in (5, 7, 11, 12);
  perform pg_temp._ok('59', v_x = '{ca6373c903a71c5217c842158a786b7a,840910c3425e32cc01c43dfefd488414,03f0525955f7c10e457894a2488a06df,b47af131a43ea78a6847f9d4e27d3d1c,700fa68c6fd19e344fe55d1c18e9e120,5fe98c30b816665bceedecec6fe9031d,7a1ccc3ff5671914662d71ff4999fca3,abd85cec74b117b8f9a09e5527a51424,46e494549cf164ee5c4c5d3b0b95a3b6,9f00c075b993b88884b713ae39da67fb,194b6434284198d0ac0355d4d4c0617c,b8d9857bd26fd5dc39476f33077917b6,fd262020e8bb9647c9428155b078e79f}'
                        and (select count(*) from regexp_split_to_table((select prosrc from pg_proc
                               where oid = 'public.ob_engine_alerts()'::regprocedure), E'\n  union all\n')) = 17,
                      '17 ramos (a 6.0 tirou o 6 e o 9); os 13 que a 5.0 não tocou com o md5 de antes da 5.0');
  perform pg_temp._ok('60', (select md5(x) from regexp_split_to_table((select prosrc from pg_proc
                               where oid = 'public.ob_engine_alerts()'::regprocedure), E'\n  union all\n')
                               with ordinality t(x, n) where n = 5) = 'b64ea6bc228d565605f84b2e3345c4bb',
                      'ramo 5 = o da alertas_05 (o ajuste do review não o tocou)');
  perform pg_temp._ok('61', not exists (select alert_key from _t50_det group by alert_key having count(*) > 1),
                      'uma linha por chave (ob_alert_state.alert_key é PK)');
  perform pg_temp._ok('62', (select bool_and(not has_function_privilege('anon', p.oid, 'execute')
                                         and not has_function_privilege('authenticated', p.oid, 'execute')
                                         and has_function_privilege('service_role', p.oid, 'execute'))
                               from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'ob\_motor\_%')
                        and (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
                               and p.proname like 'ob\_motor\_%') = 12,
                      'as 12 ob_motor_* só para service_role');
  perform pg_temp._ok('63', (select md5(prosrc) from pg_proc where oid = 'public.ob_motor_dias_cron(text)'::regprocedure)
                             = '51b56a884735231ceee1cdd021b8429d'
                        and (select md5(prosrc) from pg_proc where oid = 'public.ob_motor_horas_janela(text,integer[],integer,integer,integer[],timestamptz,timestamptz)'::regprocedure)
                             = 'ccacf008ac7ca64488448ce4a3861525',
                      'calendário puro (dias_cron, horas_janela) intocado pelo ajuste');
  perform pg_temp._ok('64', (select count(*) from _t50 where n <> '64') = c_esperado - 1, 'contagem de asserções');

  -- ---------------------------------------------------------------- placar
  select count(*), coalesce(array_agg(n || ' ' || msg order by n) filter (where not ok), '{}')
    into v_total, v_falhas from _t50;
  raise exception 'PLACAR alertas_05: %/% ok (esperado %) · tick hoje: % · fuso % %', v_total - cardinality(v_falhas), v_total,
    c_esperado, v_tick, v_tz,
    case when cardinality(v_falhas) > 0 then E' · FALHAS:\n' || array_to_string(v_falhas, E'\n') else '' end;
end;
$suite$;
