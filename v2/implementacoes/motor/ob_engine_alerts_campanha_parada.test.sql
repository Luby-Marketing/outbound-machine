-- =============================================================================
-- ⚠️ HISTÓRICA desde 06/11/2026 — NÃO É MAIS RÉGUA DE REGRESSÃO.
-- Testa a regra de setembro do ramo 14 (campaign_starved abria na abertura da janela, sem horas de envio,
-- e recuperava quando a janela fechava). A tarefa 5.0 de prd-alertas-acionaveis trocou essa regra
-- (alertas_05 e alertas_05b), então esta suíte FALHA POR CONSTRUÇÃO: não leia a falha como regressão.
-- A régua dos ramos 5, 8 e 14 é motor/alertas_05_calendario_campanha_parada.test.sql (64 asserções).
-- =============================================================================

-- =============================================================================
-- ob_engine_alerts_campanha_parada.test.sql — testes da Tarefa 4.0
--   (prd-fila-justa-tick / motor): condicao 14 `campaign_starved` do detector.
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO (o placar). E o unico jeito de o
-- execute_sql mostrar o resultado (raise notice nao volta pelo MCP) e o `raise`
-- ABORTA a transacao — entao NADA que este bloco escreve fica gravado. Como o
-- cenario cria campanha/sender/matriculas de teste, essa aborto e tambem a
-- garantia de seguranca contra a producao. Se voce nao viu o numero, nao rodou.
--
-- >>> RECUSA IMPRIMIR O PLACAR se nao rodarem exatamente c_total asercoes.
--
-- >>> JANELA DETERMINISTICA SEM RELOGIO FALSO. O detector chama ob_in_window(),
-- que le now() — nao da para injetar hora. Como a suite da 8.0, escolhemos o FUSO
-- em funcao da hora UTC atual, de modo que a hora LOCAL da campanha sintetica seja
-- SEMPRE 14h, e active_days = [o dow local de agora]. Com start_hour=9/end_hour=18,
-- "dentro da janela" vale a qualquer hora e dia em que a suite rodar.
--
-- >>> 100% SINTETICO: campanhas, sequences, senders (li + email), leads e
-- matriculas proprios. Nenhuma linha de producao e lida como entrada nem alterada.
--
-- >>> BLOCO RECONCILE: chama ob_alert_reconcile('engine'), que mexe em
-- ob_alert_state de TODO o motor. Roda nesta transacao e volta atras no `raise`
-- final; as asercoes olham SO a nossa chave. A limpeza de ob_alert_log e recortada
-- por `alert_key` (nunca por `transition`, que e multi-subsistema — bounce_watch,
-- ciclo de vida do engajamento).
-- =============================================================================
do $suite$
declare
  c_total constant int := 14;
  c_li    constant text := '_camp_starved_li';   -- conta LinkedIn sintetica, com folga
  c_name  constant text := '_camp_starved_C1';    -- campanha LinkedIn (nome = sem PII)
  c_nmail constant text := '_camp_starved_MAIL';   -- campanha e-mail
  v_tz    text; v_off int; v_dow int;
  v_camp  uuid; v_seq uuid;
  v_cmail uuid; v_smail uuid; v_email_id uuid;
  l1 uuid := gen_random_uuid(); l2 uuid := gen_random_uuid(); l3 uuid := gen_random_uuid();
  l4 uuid := gen_random_uuid();
  e1 uuid;
  v_n int; v_st int; v_txt text;
  v_pass int := 0; v_fail int := 0; v_msgs text;
  v_key text; v_kmail text;
begin
  create temporary table if not exists _cs_res(name text, ok boolean, detail text) on commit drop;
  delete from _cs_res;

  -- ============================ SETUP =====================================
  -- fuso escolhido para a hora local ser 14h agora (ver cabecalho); active_days
  -- recebe o dow local, entao a janela vale em qualquer dia da semana.
  v_off := 14 - extract(hour from now() at time zone 'UTC')::int;
  v_tz  := case when v_off = 0 then 'UTC'
                when v_off > 0 then 'Etc/GMT-' || v_off::text
                else 'Etc/GMT+' || (-v_off)::text end;
  if extract(hour from now() at time zone v_tz)::int <> 14 then
    raise exception 'SETUP: o fuso % nao da hora local 14 (deu %)',
      v_tz, extract(hour from now() at time zone v_tz);
  end if;
  v_dow := extract(dow from now() at time zone v_tz)::int;

  -- campanha LinkedIn: ativa, janela aberta (9..18, hora local 14), fuso sintetico.
  insert into public.ob_campaigns (name, status, active_days, start_hour, end_hour, timezone)
  values (c_name, 'active', array[v_dow], 9, 18, v_tz) returning id into v_camp;
  insert into public.ob_sequences (campaign_id) values (v_camp) returning id into v_seq;
  v_key := 'campaign_starved:' || v_camp::text;

  -- sender LinkedIn com FOLGA real (ob_li_budget: cap - enviados hoje).
  insert into public.li_senders (unipile_account_id, display_name, market, active,
                                 daily_invite_cap, weekly_invite_cap)
  values (c_li, 'CS LI', '_cs_mkt', true, 25, 100);

  insert into public.ob_leads (id, first_name, last_name, email, company, linkedin_url, created_at)
  select x.id, x.fn, 'CStarved', x.id::text || '@cstarved.invalid', 'CS Corp',
         'https://www.linkedin.com/in/cs-' || x.id::text, now() - interval '20 days'
    from (values (l1,'Ana'),(l2,'Bruno'),(l3,'Carla'),(l4,'Duda')) x(id, fn);

  -- 3 matriculas VENCIDAS ha 4h (overdue_15m=3, next_run_soonest = now()-4h),
  -- SEM nenhuma atividade de envio real (last_dispatch_at = null).
  insert into public.ob_enrollments (id, lead_id, campaign_id, sequence_id,
                                      assigned_linkedin_account, status, next_run_at)
  values (gen_random_uuid(), l1, v_camp, v_seq, c_li, 'active',  now() - interval '4 hours'),
         (gen_random_uuid(), l2, v_camp, v_seq, c_li, 'active',  now() - interval '4 hours'),
         (gen_random_uuid(), l3, v_camp, v_seq, c_li, 'waiting', now() - interval '4 hours');
  select id into e1 from public.ob_enrollments where campaign_id = v_camp limit 1;

  -- ================ BLOCO 1 — a condicao ABRE e o texto ===================
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key;
  insert into _cs_res values ('01 campanha ativa, em janela, fila vencida 4h, caps livres, 0 envio: ABRE',
    v_n = 1, v_n::text);

  select detail into v_txt from public.ob_engine_alerts() where alert_key = v_key;
  insert into _cs_res values ('02 detail pt-BR: "PARADA ha 4h", contagens, nome, e SEM PII (sem @)',
    v_txt like '%PARADA ha 4h%'
    and v_txt like '%3 matricula(s) vencida(s)%'
    and v_txt like '%limite disponivel%'
    and v_txt like '%0 envios na janela%'
    and v_txt like '%' || c_name || '%'
    and position('@' in v_txt) = 0, v_txt);

  -- ================ BLOCO 2 — os negativos (cada um erra para MENOS) ======
  -- (03) FORA DA JANELA: fecha a janela por hora (0..1 exclui a hora local 14).
  update public.ob_campaigns set start_hour = 0, end_hour = 1 where id = v_camp;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key;
  insert into _cs_res values ('03 fora da janela da campanha NAO abre (ob_in_window)', v_n = 0, v_n::text);
  update public.ob_campaigns set start_hour = 9, end_hour = 18 where id = v_camp;

  -- (04) SENDER NO TETO: daily_invite_cap=0 -> left_today=0 -> cap_reached.
  update public.li_senders set daily_invite_cap = 0 where unipile_account_id = c_li;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key;
  insert into _cs_res values ('04 sender no teto (cap_reached) NAO abre: paceada, nao parada', v_n = 0, v_n::text);
  update public.li_senders set daily_invite_cap = 25 where unipile_account_id = c_li;

  -- (05) TODA 1o GRAU: o ob_tick pula o convite e AVANCA/COMPLETA a matricula
  -- (linhas ~637-654 do ob_tick). O estado terminal de uma audiencia toda 1o grau
  -- e matricula 'completed' — sem fila viva, logo sem alerta. NAO precisa de guarda
  -- explicita de grau: o combo overdue+3h so ve o que ficou REALMENTE preso.
  update public.ob_enrollments set status = 'completed', next_run_at = null where campaign_id = v_camp;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key;
  insert into _cs_res values ('05 audiencia toda 1o grau (matriculas concluidas) NAO abre', v_n = 0, v_n::text);
  update public.ob_enrollments set status = case when lead_id = l3 then 'waiting' else 'active' end,
                                   next_run_at = now() - interval '4 hours' where campaign_id = v_camp;

  -- (06) CAMPANHA PAUSADA: o guard de status cobre paused/archived/completed.
  update public.ob_campaigns set status = 'paused' where id = v_camp;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key;
  insert into _cs_res values ('06 campanha pausada NAO abre (guard de status)', v_n = 0, v_n::text);
  update public.ob_campaigns set status = 'active' where id = v_camp;

  -- (07) BACKLOG FRESCO (<3h): vencido ha 30min. Vencido, sim; mas a fila ainda nao
  -- envelheceu 3h -> a ancora next_run_soonest impede o "PARADA ha 3h" no susto de
  -- uma campanha recem-ativada.
  update public.ob_enrollments set next_run_at = now() - interval '30 minutes' where campaign_id = v_camp;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key;
  insert into _cs_res values ('07 fila vencida ha so 30min NAO abre (ancora de 3h do backlog)', v_n = 0, v_n::text);
  update public.ob_enrollments set next_run_at = now() - interval '4 hours' where campaign_id = v_camp;

  -- (08) ENVIO REAL RECENTE (<3h): 1 li_invite_sent ha 1h -> last_dispatch_at=1h.
  insert into public.ob_activities (enrollment_id, lead_id, campaign_id, event_type, created_at)
  values (e1, l1, v_camp, 'li_invite_sent', now() - interval '1 hour');
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key;
  insert into _cs_res values ('08 envio real ha 1h NAO abre (mede envio REAL, nao o dispatched do tick)', v_n = 0, v_n::text);
  delete from public.ob_activities where campaign_id = v_camp;

  -- (09) FILA NAO VENCIDA (<15min): vencida ha 10min nao conta como overdue_15m.
  update public.ob_enrollments set next_run_at = now() - interval '10 minutes' where campaign_id = v_camp;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key;
  insert into _cs_res values ('09 fila due ha 10min (nao vencida) NAO abre (overdue_15m=0)', v_n = 0, v_n::text);
  update public.ob_enrollments set next_run_at = now() - interval '4 hours' where campaign_id = v_camp;

  -- (10) SENDER INATIVO: sem sender com folga -> sem caps disponiveis.
  update public.li_senders set active = false where unipile_account_id = c_li;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key;
  insert into _cs_res values ('10 unico sender da fila inativo NAO abre (sem caps disponiveis)', v_n = 0, v_n::text);
  update public.li_senders set active = true where unipile_account_id = c_li;

  -- ================ BLOCO 3 — canal E-MAIL (o outro lado do exists) =======
  -- Mesma logica, sender de e-mail: prova que a condicao vale para os DOIS canais.
  insert into public.email_senders (id, display_name, from_email, reply_to_email, resend_domain, status, daily_limit)
  values (gen_random_uuid(), 'CS Mail', 'cs-mail@cstarved.invalid', 'cs-mail@cstarved.invalid',
          'cstarved.invalid', 'active', 50) returning id into v_email_id;
  insert into public.ob_campaigns (name, status, active_days, start_hour, end_hour, timezone)
  values (c_nmail, 'active', array[v_dow], 9, 18, v_tz) returning id into v_cmail;
  insert into public.ob_sequences (campaign_id) values (v_cmail) returning id into v_smail;
  v_kmail := 'campaign_starved:' || v_cmail::text;
  insert into public.ob_enrollments (id, lead_id, campaign_id, sequence_id,
                                      assigned_email_sender_id, status, next_run_at)
  values (gen_random_uuid(), l4, v_cmail, v_smail, v_email_id, 'active', now() - interval '4 hours');

  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_kmail;
  insert into _cs_res values ('11 campanha de E-MAIL parada tambem abre (caps via email_senders)', v_n = 1, v_n::text);

  -- some com a campanha de e-mail para o bloco reconcile ver so a do LinkedIn.
  delete from public.ob_enrollments where campaign_id = v_cmail;
  delete from public.ob_sequences   where id = v_smail;
  delete from public.ob_campaigns   where id = v_cmail;
  delete from public.email_senders  where id = v_email_id;

  -- ================ BLOCO 4 — "caiu -> voltou" pelo reconcile =============
  -- reset canonico do cenario LinkedIn para o estado que ABRE (blindagem: caso algum
  -- negativo acima nao tenha sido restaurado).
  update public.ob_campaigns  set status='active', start_hour=9, end_hour=18 where id = v_camp;
  update public.li_senders    set active=true, daily_invite_cap=25, weekly_invite_cap=100 where unipile_account_id = c_li;
  update public.ob_enrollments set status = case when lead_id=l3 then 'waiting' else 'active' end,
                                   next_run_at = now() - interval '4 hours' where campaign_id = v_camp;
  delete from public.ob_activities where campaign_id = v_camp;

  select count(*) into v_n from public.ob_alert_reconcile('engine')
   where alert_key = v_key and transition = 'open';
  select count(*) into v_st from public.ob_alert_state
   where alert_key = v_key and source = 'engine' and notify;
  insert into _cs_res values ('12 reconcile ABRE campaign_starved e guarda em ob_alert_state',
    v_n = 1 and v_st = 1, format('open=%s state=%s', v_n, v_st));

  select count(*) into v_n from public.ob_alert_reconcile('engine') where alert_key = v_key;
  insert into _cs_res values ('13 segundo ciclo nao repete a transicao (sem spam por ciclo)', v_n = 0, v_n::text);

  -- a campanha volta a enviar (li_invite_sent agora) -> a condicao desaparece.
  insert into public.ob_activities (enrollment_id, lead_id, campaign_id, event_type, created_at)
  values (e1, l1, v_camp, 'li_invite_sent', now());
  select count(*) into v_n from public.ob_alert_reconcile('engine')
   where alert_key = v_key and transition = 'recover';
  select count(*) into v_st from public.ob_alert_state where alert_key = v_key;
  insert into _cs_res values ('14 campanha volta a enviar: reconcile RECUPERA ("voltou") e limpa o estado',
    v_n = 1 and v_st = 0, format('recover=%s state=%s', v_n, v_st));

  -- ============================ LIMPEZA ===================================
  -- recortada por alert_key (nunca por transition — multi-subsistema).
  delete from public.ob_alert_state where alert_key in (v_key, v_kmail);
  delete from public.ob_alert_log   where alert_key in (v_key, v_kmail);
  delete from public.ob_activities  where campaign_id = v_camp;
  delete from public.ob_enrollments where campaign_id = v_camp;
  delete from public.ob_sequences   where campaign_id = v_camp;
  delete from public.ob_campaigns   where id = v_camp;
  delete from public.li_senders     where unipile_account_id = c_li;
  delete from public.ob_leads       where email like '%@cstarved.invalid';

  -- ===================== PLACAR, com guarda ===============================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _cs_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass+v_fail, c_total, v_pass;
  end if;

  select count(*) into v_n from public.ob_engine_alerts() where alert_key like 'campaign_starved:%'
     and alert_key in (v_key, v_kmail);
  if v_n <> 0 then raise exception 'RESIDUO: detector ainda ve % campaign_starved sintetico', v_n; end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n') into v_msgs from _cs_res where not ok;
  raise exception E'PLACAR 4.0 (campaign_starved): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
