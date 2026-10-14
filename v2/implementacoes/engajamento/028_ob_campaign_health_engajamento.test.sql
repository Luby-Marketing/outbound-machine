-- =============================================================================
-- 028_ob_campaign_health_engajamento.test.sql — Tarefa 5.0 (prd-comentarios-linkedin)
-- A ob_campaign_health contando os passos de engajamento concluidos, e o detector vivo
-- (campaign_stale, campaign_starved) sobre uma cadencia so de engajamento.
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48); `ok` NULL conta como falha.
-- >>> Campanhas, conta, leads e matriculas sinteticos. As linhas reais so sao LIDAS, na
-- >>> comparacao com a definicao antiga.
--
-- IGUAL LINHA A LINHA (03): a definicao de antes vira uma view em pg_temp, provada pelo md5
-- do pg_get_viewdef (02), e as duas sao comparadas com `except all` nos dois sentidos NUM
-- STATEMENT SO (mesmo snapshot e o mesmo now()), antes de existir qualquer linha sintetica.
-- A 04 e o canario: com um evento de passo concluido o comparador TEM de ver diferenca.
--
-- JANELA DETERMINISTICA (06-08): como a suite do campaign_starved, o fuso da campanha
-- sintetica e escolhido para a hora local ser 14h agora, e active_days = o dia local.
-- =============================================================================
do $suite$
declare
  c_total   constant int  := 9;
  c_new_md5 constant text := '1baf6c76fda96c59f4c718f5174c16bf';
  c_old_md5 constant text := '5358ad6baa0ceaf3626c06baf25c008e';
  c_li      constant text := '_t28_conta';
  v_tz text; v_off int; v_dow int;
  v_camp uuid; v_camp2 uuid; v_seq uuid; v_seq2 uuid;
  v_lead uuid; v_lead2 uuid; v_enr uuid; v_enr2 uuid;
  v_key text; v_key2 text;
  v_n int; v_n2 int; v_camps int; v_camps_real int; v_txt text; v_ts timestamptz;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t28_res(name text, ok boolean, detail text) on commit drop;
  delete from _t28_res;

  if exists (select 1 from public.ob_campaigns where name like '\_t28%') then
    raise exception 'SETUP: ha campanha _t28 no banco (residuo de execucao anterior)';
  end if;

  -- ======================== 01-04: a definicao e a igualdade ================
  select string_agg(a.attname || ':' || format_type(a.atttypid, a.atttypmod), ',' order by a.attnum) into v_txt
    from pg_attribute a where a.attrelid = 'public.ob_campaign_health'::regclass and a.attnum > 0 and not a.attisdropped;
  insert into _t28_res values ('01 definicao viva = a da 028; trocar a lista nova pela antiga devolve a de antes; colunas e grants iguais',
    md5(pg_get_viewdef('public.ob_campaign_health'::regclass, true)) = c_new_md5
    and md5(replace(pg_get_viewdef('public.ob_campaign_health'::regclass, true),
          $l$ARRAY['li_invite_sent'::text, 'li_message_sent'::text, 'email_sent'::text, 'li_profile_visited'::text, 'li_post_liked'::text, 'li_post_commented'::text]$l$,
          $l$ARRAY['li_invite_sent'::text, 'li_message_sent'::text, 'email_sent'::text]$l$)) = c_old_md5
    and v_txt = 'campaign_id:uuid,campaign_name:text,campaign_status:text,live:bigint,due_now:bigint,overdue_15m:bigint,waiting:bigint,error:bigint,paused_sender:bigint,expired:bigint,next_run_soonest:timestamp with time zone,last_activity_at:timestamp with time zone,last_dispatch_at:timestamp with time zone,flow_flag:text'
    and (select relacl::text from pg_class where oid = 'public.ob_campaign_health'::regclass)
        = '{postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres}'
    and not has_table_privilege('anon', 'public.ob_campaign_health', 'select')
    and not has_table_privilege('authenticated', 'public.ob_campaign_health', 'select'),
    md5(pg_get_viewdef('public.ob_campaign_health'::regclass, true)));

  -- a definicao de ANTES, congelada (texto de ../fase2/ob_metrics_health_views.sql, secao 2)
  create temp view _t28_antes as
  SELECT
    c.id AS campaign_id, c.name AS campaign_name, c.status AS campaign_status,
    h.live, h.due_now, h.overdue_15m, h.waiting, h.error, h.paused_sender, h.expired,
    h.next_run_soonest, act.last_activity_at, act.last_dispatch_at,
    CASE WHEN c.status <> 'active'                                THEN c.status
         WHEN h.live = 0                                          THEN 'idle'
         WHEN act.last_dispatch_at IS NULL                        THEN 'never_dispatched'
         WHEN act.last_dispatch_at < now() - interval '26 hours'  THEN 'stale_gt_26h'
         WHEN h.overdue_15m > 0                                   THEN 'backlog'
         ELSE 'ok' END AS flow_flag
  FROM public.ob_campaigns c
  LEFT JOIN LATERAL (
    SELECT
      count(*) FILTER (WHERE status IN ('active','waiting'))                                  live,
      count(*) FILTER (WHERE status IN ('active','waiting') AND next_run_at <= now())          due_now,
      count(*) FILTER (WHERE status IN ('active','waiting') AND next_run_at <= now()-interval '15 minutes') overdue_15m,
      count(*) FILTER (WHERE status='waiting')                                                 waiting,
      count(*) FILTER (WHERE status='error')                                                   error,
      count(*) FILTER (WHERE status='paused_sender')                                           paused_sender,
      count(*) FILTER (WHERE status='expired')                                                 expired,
      min(next_run_at) FILTER (WHERE status IN ('active','waiting'))                           next_run_soonest
    FROM public.ob_enrollments e WHERE e.campaign_id=c.id
  ) h ON true
  LEFT JOIN LATERAL (
    SELECT max(created_at) last_activity_at,
           max(created_at) FILTER (WHERE event_type IN ('li_invite_sent','li_message_sent','email_sent')) last_dispatch_at
    FROM public.ob_activities a WHERE a.campaign_id=c.id
  ) act ON true;

  insert into _t28_res values ('02 a copia congelada e a definicao de antes (md5 do pg_get_viewdef = 5358ad6b...)',
    md5(pg_get_viewdef('pg_temp._t28_antes'::regclass, true)) = c_old_md5,
    md5(pg_get_viewdef('pg_temp._t28_antes'::regclass, true)));

  select
    (select count(*) from (select * from public.ob_campaign_health except all select * from pg_temp._t28_antes) d1),
    (select count(*) from (select * from pg_temp._t28_antes except all select * from public.ob_campaign_health) d2),
    (select count(*) from public.ob_campaign_health),
    (select count(*) from public.ob_campaigns)
    into v_n, v_n2, v_camps, v_camps_real;
  insert into _t28_res values ('03 para as campanhas de hoje a view nova devolve EXATAMENTE as mesmas linhas (dois sentidos, um statement)',
    v_n = 0 and v_n2 = 0 and v_camps > 0 and v_camps = v_camps_real,
    format('so_na_nova=%s so_na_antiga=%s campanhas=%s', v_n, v_n2, v_camps));

  -- ======================== cenario sintetico ================================
  v_off := 14 - extract(hour from now() at time zone 'UTC')::int;
  v_tz  := case when v_off = 0 then 'UTC' when v_off > 0 then 'Etc/GMT-' || v_off::text
                else 'Etc/GMT+' || (-v_off)::text end;
  if extract(hour from now() at time zone v_tz)::int <> 14 then
    raise exception 'SETUP: o fuso % nao da hora local 14', v_tz;
  end if;
  v_dow := extract(dow from now() at time zone v_tz)::int;

  insert into public.li_senders (unipile_account_id, display_name, market, active, daily_invite_cap, weekly_invite_cap)
  values (c_li, '_t28 conta', '_t28_mkt', true, 25, 100);

  insert into public.ob_campaigns (name, status, active_days, start_hour, end_hour, timezone)
  values ('_t28 so engajamento', 'active', array[v_dow], 9, 18, v_tz) returning id into v_camp;
  insert into public.ob_sequences (campaign_id) values (v_camp) returning id into v_seq;
  insert into public.ob_leads (first_name, last_name, linkedin_url) values ('_t28', 'lead1', 'https://www.linkedin.com/in/t28-1')
  returning id into v_lead;
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, assigned_linkedin_account, status, next_run_at)
  values (v_lead, v_camp, v_seq, c_li, 'active', now() + interval '1 hour') returning id into v_enr;
  v_key  := 'campaign_starved:' || v_camp::text;

  -- ======================== 04-05: o que conta como envio ====================
  insert into public.ob_activities (enrollment_id, lead_id, campaign_id, channel, event_type, created_at)
  values (v_enr, v_lead, v_camp, 'linkedin', 'li_profile_visited', now() - interval '3 hours');
  select count(*) into v_n from (
    select * from public.ob_campaign_health where campaign_id = v_camp
    except all
    select * from pg_temp._t28_antes where campaign_id = v_camp) d;
  insert into _t28_res values ('04 canario: com um passo concluido o comparador VE a diferenca (a igualdade da 03 nao e cega)',
    v_n = 1, v_n::text);

  insert into public.ob_activities (enrollment_id, lead_id, campaign_id, channel, event_type, created_at)
  values (v_enr, v_lead, v_camp, 'linkedin', 'li_post_liked',        now() - interval '2 hours'),
         (v_enr, v_lead, v_camp, 'linkedin', 'li_post_commented',    now() - interval '1 hour'),
         (v_enr, v_lead, v_camp, 'linkedin', 'li_comment_uncertain', now()),
         (v_enr, v_lead, v_camp, 'linkedin', 'li_engage_failed',     now()),
         (v_enr, v_lead, v_camp, 'linkedin', 'li_engage_deferred',   now());
  select last_dispatch_at into v_ts from public.ob_campaign_health where campaign_id = v_camp;
  insert into _t28_res values ('05 visita, curtida e comentario CONCLUIDOS contam como envio; incerto, falha e adiamento nao',
    v_ts = now() - interval '1 hour'
    and (select last_activity_at from public.ob_campaign_health where campaign_id = v_camp) = now()
    and (select last_dispatch_at from pg_temp._t28_antes where campaign_id = v_camp) is null,
    coalesce(v_ts::text, '(null)'));

  -- ======================== 06-07: campaign_starved ==========================
  -- fila vencida ha 4h, sender com folga, dentro da janela: so o ultimo passo concluido decide.
  -- O fixture e de FILA SEM TICK (next_run_at de 4h atras). Um passo de engajamento girando
  -- no tick (preparo em no-op, reagendado a cada 2-15 min) nunca chega nesse estado, e o
  -- campaign_starved nao o ve: limite registrado no #150 (review M2 e m5), para a 8.0.
  update public.ob_enrollments set next_run_at = now() - interval '4 hours' where id = v_enr;
  delete from public.ob_activities where campaign_id = v_camp;
  insert into public.ob_activities (enrollment_id, lead_id, campaign_id, channel, event_type, created_at)
  values (v_enr, v_lead, v_camp, 'linkedin', 'li_post_liked', now() - interval '4 hours');
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key;
  insert into _t28_res values ('06 controle positivo: cadencia so de engajamento PARADA (ultimo passo ha 4h, fila vencida) abre campaign_starved',
    v_n = 1, v_n::text);

  insert into public.ob_activities (enrollment_id, lead_id, campaign_id, channel, event_type, created_at)
  values (v_enr, v_lead, v_camp, 'linkedin', 'li_post_commented', now() - interval '1 hour');
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key;
  select count(*) into v_n2 from pg_temp._t28_antes where campaign_id = v_camp and last_dispatch_at is null;
  insert into _t28_res values ('07 cadencia so de engajamento que comentou ha 1h NAO abre campaign_starved (pela view antiga, 0 envio)',
    v_n = 0 and v_n2 = 1, format('alertas=%s antiga_sem_envio=%s', v_n, v_n2));

  -- ======================== 08: campaign_stale ===============================
  -- A 08 fixa uma TROCA consciente (review m5): numa cadencia mista, visitas recentes mantem
  -- last_dispatch_at fresco mesmo com o convite parado. Registrada no #148.
  insert into public.ob_campaigns (name, status, active_days, start_hour, end_hour, timezone)
  values ('_t28 convite e visitas', 'active', array[v_dow], 9, 18, v_tz) returning id into v_camp2;
  insert into public.ob_sequences (campaign_id) values (v_camp2) returning id into v_seq2;
  insert into public.ob_leads (first_name, last_name, linkedin_url) values ('_t28', 'lead2', 'https://www.linkedin.com/in/t28-2')
  returning id into v_lead2;
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, assigned_linkedin_account, status, next_run_at)
  values (v_lead2, v_camp2, v_seq2, c_li, 'waiting', now() + interval '1 day') returning id into v_enr2;
  v_key2 := 'campaign_stale:' || v_camp2::text;
  insert into public.ob_activities (enrollment_id, lead_id, campaign_id, channel, event_type, created_at)
  values (v_enr2, v_lead2, v_camp2, 'linkedin', 'li_invite_sent',     now() - interval '30 hours'),
         (v_enr2, v_lead2, v_camp2, 'linkedin', 'li_profile_visited', now() - interval '1 hour');
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = v_key2;
  delete from public.ob_activities where campaign_id = v_camp2 and event_type = 'li_profile_visited';
  select count(*) into v_n2 from public.ob_engine_alerts() where alert_key = v_key2;
  insert into _t28_res values ('08 convite ha 30h e visita ha 1h NAO abre campaign_stale; sem a visita, abre (controle positivo)',
    v_n = 0 and v_n2 = 1, format('com_visita=%s sem_visita=%s', v_n, v_n2));

  -- ======================== limpeza e residuo ================================
  delete from public.ob_activities  where campaign_id in (v_camp, v_camp2);
  delete from public.ob_enrollments where campaign_id in (v_camp, v_camp2);
  delete from public.ob_sequences   where campaign_id in (v_camp, v_camp2);
  delete from public.ob_campaigns   where id in (v_camp, v_camp2);
  delete from public.ob_leads       where id in (v_lead, v_lead2);
  delete from public.li_senders     where unipile_account_id = c_li;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key in (v_key, v_key2);
  insert into _t28_res values ('09 sem residuo: o detector nao ve mais as chaves sinteticas',
    v_n = 0, v_n::text);

  -- ===================== PLACAR, com guarda (#48) ============================
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail from _t28_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;
  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t28_res where ok is not true;
  raise exception E'PLACAR 028 (ob_campaign_health e detector): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
