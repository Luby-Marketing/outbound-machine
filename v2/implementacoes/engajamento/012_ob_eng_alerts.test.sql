-- =============================================================================
-- 012_ob_eng_alerts.test.sql — testes da tarefa 8.0 (alertas: saude/erro + ciclo de vida)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO (o placar). E o unico jeito de o
-- execute_sql mostrar o resultado — `raise notice` nao volta pelo MCP — e o `raise`
-- aborta a transacao, entao NADA do que este bloco escreve fica gravado. Se voce
-- nao viu o numero, voce nao rodou a suite (licao da 4.0).
--
-- >>> RECUSA IMPRIMIR O PLACAR se nao rodarem exatamente c_total asercoes (#48).
--
-- >>> JANELA DETERMINISTICA SEM RELOGIO FALSO. O detector chama ob_li_in_window(),
-- que le now() — nao da para injetar hora. Em vez de aceitar um teste que passa de
-- tarde e falha de madrugada, a suite escolhe o FUSO em funcao da hora UTC atual,
-- de modo que a hora local do mercado sintetico seja SEMPRE 14h. Com hour_start=9,
-- "janela aberta ha 5h" vale a qualquer hora do dia em que a suite rodar.
--
-- >>> O CENARIO E 100% SINTETICO: tres mercados proprios, seis contas proprias,
-- leads proprios — e as linhas de li_outbox/li_outbox_steps que fabricam uma conta
-- "desconectada". Nenhuma linha de producao e lida como entrada nem alterada.
--
-- >>> ATENCAO, BLOCO 6: chama ob_alert_reconcile('engine'), que mexe em
-- ob_alert_state de TODO o motor. Roda dentro desta transacao e volta atras no
-- `raise` final. Se o cron jobid 38 disparar no meio, ele espera o fim desta
-- transacao e segue normal — nenhuma das asercoes olha chave que nao seja a nossa.
--
-- >>> A LIMPEZA DO ob_alert_log E RECORTADA POR ROTINA (contrato da 7.0): um
-- `delete ... where alert_key like 'eng_lifecycle:%'` apagaria o evento de
-- encerramento que o ob_eng_tick grava em producao.
-- =============================================================================
do $suite$
declare
  c_total constant int := 60;
  c_a     constant text := '_eng8_a';      -- conta viva, janela aberta ha 5h
  c_off   constant text := '_eng8_off';    -- conta PAUSADA em li_senders
  c_disc  constant text := '_eng8_disc';   -- conta viva, mas DESCONECTADA nas 24h
  c_nb    constant text := '_eng8_nb';     -- conta sem balde de leitura (#61)
  v_tz    text;
  v_off   int;
  v_hoje  date;
  v_ra uuid; v_rb uuid; v_rc uuid; v_rd uuid;
  v_todas uuid[];
  l1 uuid := gen_random_uuid(); l2 uuid := gen_random_uuid(); l3 uuid := gen_random_uuid();
  l4 uuid := gen_random_uuid(); l5 uuid := gen_random_uuid();
  t1 uuid; t2 uuid; t3 uuid; t4 uuid; t5 uuid;
  v_ob uuid;
  v_id1 bigint; v_id2 bigint; v_id3 bigint; v_id_outro bigint;
  v_n int; v_n2 int; v_txt text; v_txt2 text; v_ts timestamptz;
  v_ids bigint[];
  v_fila0 int;     -- tamanho da fila do pg_net ANTES do primeiro gesto (medicao por delta)
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _eng8_res(name text, ok boolean, detail text) on commit drop;
  delete from _eng8_res;

  -- Contrato #60: rotina de verdade no ar mudaria o que o detector enxerga.
  select count(*) into v_n from public.ob_eng_routines where status = 'active';
  if v_n <> 0 then
    raise exception 'AMBIENTE IMPROPRIO: % rotina(s) ATIVAS.', v_n;
  end if;

  -- ============================ SETUP =====================================
  -- fuso escolhido para a hora local ser 14h agora (ver cabecalho).
  v_off := 14 - extract(hour from now() at time zone 'UTC')::int;
  v_tz  := case when v_off = 0 then 'UTC'
                when v_off > 0 then 'Etc/GMT-' || v_off::text
                else 'Etc/GMT+' || (-v_off)::text end;
  if extract(hour from now() at time zone v_tz)::int <> 14 then
    raise exception 'SETUP: o fuso % nao da hora local 14 (deu %)',
      v_tz, extract(hour from now() at time zone v_tz);
  end if;
  v_hoje := (now() at time zone v_tz)::date;

  -- tres mercados, MESMO fuso, janelas diferentes: aberta ha 5h, aberta ha 1h, fechada.
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values ('_eng8open', v_tz,  9, 18, false, true),
         ('_eng8new',  v_tz, 13, 18, false, true),
         ('_eng8shut', v_tz,  0,  1, false, true);

  insert into public.li_senders (unipile_account_id, display_name, market, active, daily_react_cap)
  values (c_a,   'ENG8 A',    '_eng8open', true,  80),
         (c_off, 'ENG8 Off',  '_eng8open', false, 80),
         (c_disc,'ENG8 Disc', '_eng8open', true,  80),
         (c_nb,  'ENG8 NoBkt','_eng8open', true,  80);
  -- #61: sender sem read_tokens semeado nunca varre. c_nb fica NULL de proposito.
  update public.li_senders set read_tokens = 20, read_tokens_max = 20, read_tokens_refilled_at = now()
   where unipile_account_id in (c_a, c_off, c_disc);

  -- a conta "desconectada": li_senders.active = true, mas com passo recente falhando
  -- por disconnected_account — e assim que o ob_sender_health deriva o flag.
  insert into public.li_outbox (unipile_account_id) values (c_disc) returning id into v_ob;
  insert into public.li_outbox_steps (outbox_id, step_no, action, status, error_reason, updated_at)
  values (v_ob, 1, 'invite', 'failed', 'unipile 403 disconnected_account', now() - interval '1 hour');

  insert into public.ob_leads (id, first_name, last_name, email, company, linkedin_url, created_at)
  select x.id, x.fn, 'Eng8', x.id::text || '@eng8.invalid', 'ENG8 Corp',
         'https://www.linkedin.com/in/eng8-' || x.id::text, now() - interval '10 days'
    from (values (l1,'Ana'),(l2,'Bruno'),(l3,'Carla'),(l4,'Dora'),(l5,'Elis')) x(id, fn);

  -- RA — a rotina do eng_stale e do eng_error: ativa ha 5h, conta viva, janela aberta.
  insert into public.ob_eng_routines
    (name,status,market,duration_days,starts_at,max_per_lead,max_per_lead_per_day,screen_enabled)
  values ('_eng8_RA','active','_eng8open',7, now() - interval '5 hours', 3, 1, true)
  returning id into v_ra;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_ra, c_a);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_ra,l1,c_a) returning id into t1;
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_ra,l2,c_a) returning id into t2;

  -- RB — a rotina do eng_account_down: a conta dela esta pausada.
  insert into public.ob_eng_routines
    (name,status,market,duration_days,starts_at,max_per_lead,max_per_lead_per_day)
  values ('_eng8_RB','active','_eng8open',7, now() - interval '5 hours', 3, 1)
  returning id into v_rb;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_rb, c_off);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_rb,l3,c_off) returning id into t3;

  -- RC — rotina PAUSADA com a mesma conta pausada: nao pode abrir nada.
  insert into public.ob_eng_routines
    (name,status,market,duration_days,max_per_lead,max_per_lead_per_day)
  values ('_eng8_RC','paused','_eng8open',7,3,1) returning id into v_rc;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_rc, c_off);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_rc,l4,c_off) returning id into t4;

  -- RD — rotina da conta desconectada.
  insert into public.ob_eng_routines
    (name,status,market,duration_days,starts_at,max_per_lead,max_per_lead_per_day)
  values ('_eng8_RD','active','_eng8open',7, now() - interval '5 hours',3,1)
  returning id into v_rd;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_rd, c_disc);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_rd,l5,c_disc) returning id into t5;

  v_todas := array[v_ra, v_rb, v_rc, v_rd];

  -- linha de base da fila do pg_net, para a asercao 06 medir DELTA.
  select count(*) into v_fila0 from net.http_request_queue
   where url like '%/functions/v1/ob-engine-alert'
     and convert_from(body, 'UTF8')::jsonb = jsonb_build_object('mode','event');

  -- ================ BLOCO 1 — whitelist e ob_eng_lifecycle_log =============
  insert into _eng8_res values ('01 notifiable cobre os quatro gestos da 8.3',
    public.ob_eng_lifecycle_notifiable('activated')
    and public.ob_eng_lifecycle_notifiable('paused')
    and public.ob_eng_lifecycle_notifiable('stopped')
    and public.ob_eng_lifecycle_notifiable('completed'), null);

  insert into _eng8_res values ('02 notifiable recusa `edited` e desconhecido (contrato #74)',
    not public.ob_eng_lifecycle_notifiable('edited')
    and not public.ob_eng_lifecycle_notifiable('qualquer_coisa')
    and not coalesce(public.ob_eng_lifecycle_notifiable(null), false), null);

  v_id1 := public.ob_eng_lifecycle_log(v_ra, 'activated', 'Rotina ativada', 'detalhe A');
  select transition, severity into v_txt, v_txt2 from public.ob_alert_log where id = v_id1;
  select count(*) into v_n from public.ob_alert_log
   where id = v_id1 and alert_key = 'eng_lifecycle:activated:' || v_ra::text and source = 'ob_eng_ops';
  insert into _eng8_res values ('03 lifecycle_log grava fired/info/chave/source e devolve o id',
    v_id1 is not null and v_txt = 'fired' and v_txt2 = 'info' and v_n = 1,
    format('%s/%s/%s', v_txt, v_txt2, v_n));

  select posted_at into v_ts from public.ob_alert_log where id = v_id1;
  insert into _eng8_res values ('04 a linha nasce PENDENTE (posted_at null)', v_ts is null, v_ts::text);

  v_id2 := public.ob_eng_lifecycle_log(v_rb, 'completed', 'Rotina encerrada', 'detalhe B', 'ob_eng_tick');
  select source into v_txt from public.ob_alert_log where id = v_id2;
  insert into _eng8_res values ('05 p_source permite o tick usar o MESMO escritor (#49)',
    v_txt = 'ob_eng_tick', v_txt);

  -- net.http_post e transacional (#51): a linha da fila existe aqui e volta atras no
  -- fim. O filtro pelo CORPO isola esta contagem do cron jobid 38, que bate na MESMA
  -- url a cada 15 min — com corpo '{}'. E a medicao e por DELTA, nao por valor
  -- absoluto: no dia em que existir rotina de producao, um gesto de verdade pode ter
  -- enfileirado um aviso identico, e um `= 2` reprovaria a suite por isso.
  select count(*) into v_n from net.http_request_queue
   where url like '%/functions/v1/ob-engine-alert'
     and convert_from(body, 'UTF8')::jsonb = jsonb_build_object('mode','event');
  insert into _eng8_res values ('06 evento notificavel avisa a edge (fila do pg_net, mode=event)',
    v_n - v_fila0 = 2, format('%s - %s', v_n, v_fila0));

  v_id3 := public.ob_eng_lifecycle_log(v_ra, 'edited', 'Rotina editada', 'mexeu na duracao');
  select count(*) into v_n2 from net.http_request_queue
   where url like '%/functions/v1/ob-engine-alert'
     and convert_from(body, 'UTF8')::jsonb = jsonb_build_object('mode','event');
  insert into _eng8_res values ('07 `edited` grava a auditoria e NAO chama a edge',
    v_id3 is not null and v_n2 = v_n, format('%s vs %s', v_n2, v_n));

  select prosrc into v_txt from pg_proc
   where oid = 'public.ob_eng_tick(boolean,integer,boolean)'::regprocedure;
  insert into _eng8_res values ('08 o tick nao tem mais INSERT proprio em ob_alert_log (um escritor so)',
    position('ob_eng_lifecycle_log' in v_txt) > 0
    and position('insert into public.ob_alert_log' in v_txt) = 0, null);

  -- ================ BLOCO 2 — claim / unclaim ==============================
  -- uma linha 'fired' de OUTRO subsistema: a armadilha que o ob_bounce_watch arma.
  insert into public.ob_alert_log (transition, alert_key, severity, title, detail, source)
  values ('fired', 'bounce_watch:' || gen_random_uuid()::text, 'warning',
          'Bounce alto em campanha de teste', 'nao e do engajamento', 'ob_bounce_watch')
  returning id into v_id_outro;

  select count(*) into v_n from public.ob_eng_lifecycle_claim();
  insert into _eng8_res values ('09 claim entrega os notificaveis pendentes', v_n = 2, v_n::text);

  select count(*) into v_n from public.ob_alert_log
   where id in (v_id1, v_id2) and posted_at is not null;
  insert into _eng8_res values ('10 claim MARCA posted_at antes de postar', v_n = 2, v_n::text);

  insert into _eng8_res values ('11 claim extrai evento e routine_id da chave',
    exists (select 1 from public.ob_alert_log l
             where l.id = v_id1
               and split_part(l.alert_key, ':', 2) = 'activated'
               and split_part(l.alert_key, ':', 3) = v_ra::text), null);

  select posted_at into v_ts from public.ob_alert_log where id = v_id_outro;
  insert into _eng8_res values ('12 claim NAO toca linha fired de outro subsistema (bounce_watch)',
    v_ts is null, v_ts::text);

  select posted_at into v_ts from public.ob_alert_log where id = v_id3;
  insert into _eng8_res values ('13 `edited` nunca e reivindicado (fica pendente de proposito)',
    v_ts is null, v_ts::text);

  select count(*) into v_n from public.ob_eng_lifecycle_claim();
  insert into _eng8_res values ('14 segunda claim nao devolve nada (idempotencia)', v_n = 0, v_n::text);

  select public.ob_eng_lifecycle_unclaim(array[v_id1, v_id2]) into v_n;
  insert into _eng8_res values ('15 unclaim devolve as linhas para a fila', v_n = 2, v_n::text);

  -- Dentro de UMA transacao, now() e congelado no inicio dela: sem carimbar ts a mao,
  -- as duas linhas nascem com o MESMO instante e "mais antigo primeiro" nao tem como
  -- ser testado (nem o corte por idade).
  update public.ob_alert_log set ts = now() - interval '10 minutes' where id = v_id1;
  update public.ob_alert_log set ts = now() - interval '5 minutes'  where id = v_id2;

  select array_agg(log_id) into v_ids from public.ob_eng_lifecycle_claim(1);
  insert into _eng8_res values ('16 p_max limita e entrega o mais ANTIGO primeiro',
    v_ids = array[v_id1], format('%s', v_ids));

  select public.ob_eng_lifecycle_unclaim(array[v_id1]) into v_n;
  update public.ob_alert_log set ts = now() - interval '2 days' where id in (v_id1, v_id2);
  select count(*) into v_n from public.ob_eng_lifecycle_claim();
  insert into _eng8_res values ('17 evento mais velho que p_max_age nao e reenviado para sempre',
    v_n = 0, v_n::text);

  select public.ob_eng_lifecycle_unclaim(array[v_id_outro]) into v_n;
  insert into _eng8_res values ('18 unclaim ignora id de outro subsistema', v_n = 0, v_n::text);

  select public.ob_eng_lifecycle_unclaim(null) into v_n;
  select public.ob_eng_lifecycle_unclaim('{}'::bigint[]) into v_n2;
  insert into _eng8_res values ('19 unclaim com null/vazio nao estoura e devolve 0',
    v_n = 0 and v_n2 = 0, format('%s/%s', v_n, v_n2));

  -- limpa a fila de ciclo de vida: os blocos seguintes nao dependem dela.
  update public.ob_alert_log set posted_at = now()
   where id in (v_id1, v_id2, v_id3);

  -- ================ BLOCO 3 — eng_account_down =============================
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_account_down:' || c_off;
  insert into _eng8_res values ('20 conta PAUSADA com alvo ativo abre o alerta',
    v_n = 1, v_n::text);

  select detail into v_txt from public.ob_engine_alerts() where alert_key = 'eng_account_down:' || c_off;
  insert into _eng8_res values ('21 o detail diz o motivo, a rotina e quantos leads pararam',
    v_txt like '%PAUSADA%' and v_txt like '%_eng8_RB%' and v_txt like '%1 lead(s)%', v_txt);

  -- a prova de que esta condicao nao e redundante: o motor NAO ve esta conta.
  select count(*) into v_n from public.ob_engine_alerts()
   where alert_key in ('li_account_down:' || c_off, 'sender_stuck:linkedin:' || c_off);
  insert into _eng8_res values ('22 o motor nao cobre este caso (sem li_account_down/sender_stuck)',
    v_n = 0, v_n::text);

  select detail into v_txt from public.ob_engine_alerts() where alert_key = 'eng_account_down:' || c_disc;
  insert into _eng8_res values ('23 conta DESCONECTADA (viva em li_senders) tambem abre, com outro texto',
    v_txt like '%DESCONECTADA%' and v_txt like '%_eng8_RD%', v_txt);

  update public.ob_eng_targets set status = 'stopped' where id = t3;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_account_down:' || c_off;
  insert into _eng8_res values ('24 sem alvo ativo nao abre (conta caida que nao bloqueia ninguem)',
    v_n = 0, v_n::text);
  update public.ob_eng_targets set status = 'active' where id = t3;

  update public.ob_eng_routines set status = 'paused' where id = v_rb;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_account_down:' || c_off;
  insert into _eng8_res values ('25 rotina pausada nao abre (o RC ja provava, agora o RB tambem)',
    v_n = 0, v_n::text);
  update public.ob_eng_routines set status = 'active' where id = v_rb;

  update public.ob_eng_accounts set is_active = false, removed_at = now()
   where routine_id = v_rb and unipile_account_id = c_off;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_account_down:' || c_off;
  insert into _eng8_res values ('26 conta removida da rotina nao abre',
    v_n = 0, v_n::text);
  update public.ob_eng_accounts set is_active = true, removed_at = null
   where routine_id = v_rb and unipile_account_id = c_off;

  -- duas rotinas na MESMA conta caida: uma linha so, senao o reconcile estoura no PK.
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_rd, c_off);
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id)
  values (v_rd, l4, c_off);
  select count(*), max(detail) into v_n, v_txt from public.ob_engine_alerts()
   where alert_key = 'eng_account_down:' || c_off;
  insert into _eng8_res values ('27 UMA linha por conta, com as duas rotinas no detail (PK de ob_alert_state)',
    v_n = 1 and v_txt like '%_eng8_RB%' and v_txt like '%_eng8_RD%' and v_txt like '%2 lead(s)%', v_txt);
  delete from public.ob_eng_targets  where routine_id = v_rd and lead_id = l4;
  delete from public.ob_eng_accounts where routine_id = v_rd and unipile_account_id = c_off;

  update public.li_senders set active = true where unipile_account_id = c_off;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_account_down:' || c_off;
  insert into _eng8_res values ('28 conta que volta some do detector (e o "voltou")', v_n = 0, v_n::text);
  update public.li_senders set active = false where unipile_account_id = c_off;

  -- ================ BLOCO 4 — eng_error (taxa em 2h) =======================
  -- 4 tentativas, TODAS falhando: abaixo do piso de volume.
  insert into public.ob_eng_events (routine_id, target_id, lead_id, unipile_account_id, event_type, post_id, payload)
  select v_ra, t1, l1, c_a, 'li_react_failed', 'urn:li:activity:eng8f' || g::text,
         jsonb_build_object('outcome','failed','error_reason','react 500 [transient]')
    from generate_series(1,4) g;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_error:' || v_ra::text;
  insert into _eng8_res values ('29 4 falhas em 4 tentativas NAO abre (piso de volume mata o 1-de-1)',
    v_n = 0, v_n::text);

  -- chega a 5 tentativas com 2 falhas = 40%: abre.
  insert into public.ob_eng_events (routine_id, target_id, lead_id, unipile_account_id, event_type, post_id)
  select v_ra, t1, l1, c_a, 'li_post_reacted', 'urn:li:activity:eng8ok' || g::text
    from generate_series(1,3) g;
  delete from public.ob_eng_events
   where routine_id = v_ra and event_type = 'li_react_failed'
     and post_id in ('urn:li:activity:eng8f3','urn:li:activity:eng8f4');
  select count(*), max(detail) into v_n, v_txt from public.ob_engine_alerts()
   where alert_key = 'eng_error:' || v_ra::text;
  insert into _eng8_res values ('30 2 falhas em 5 tentativas (40%) abre', v_n = 1, v_n::text);

  insert into _eng8_res values ('31 o detail traz contagem, percentual e exemplo do erro',
    v_txt like '%2 falha(s) em 5 tentativa(s)%' and v_txt like '%40%%'
    and v_txt like '%[transient]%' and v_txt like '%_eng8_RA%', v_txt);

  delete from public.ob_eng_events
   where routine_id = v_ra and post_id = 'urn:li:activity:eng8f2';
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_error:' || v_ra::text;
  insert into _eng8_res values ('32 1 falha em 4 tentativas nao abre (volta a ficar abaixo do piso)',
    v_n = 0, v_n::text);

  -- 20% com volume suficiente: tambem nao abre.
  insert into public.ob_eng_events (routine_id, target_id, lead_id, unipile_account_id, event_type, post_id)
  select v_ra, t1, l1, c_a, 'li_post_reacted', 'urn:li:activity:eng8ok1' || g::text
    from generate_series(1,1) g;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_error:' || v_ra::text;
  insert into _eng8_res values ('33 1 falha em 5 tentativas (20%) nao abre', v_n = 0, v_n::text);

  -- a mesma falha, mas velha: a janela de 2h e o que impede alerta eterno.
  update public.ob_eng_events set created_at = now() - interval '3 hours' where routine_id = v_ra;
  insert into public.ob_eng_events (routine_id, target_id, lead_id, unipile_account_id, event_type, post_id, payload)
  select v_ra, t1, l1, c_a, 'li_react_failed', 'urn:li:activity:eng8old' || g::text,
         jsonb_build_object('outcome','failed','error_reason','react 401 [permanent]')
    from generate_series(1,10) g;
  update public.ob_eng_events set created_at = now() - interval '3 hours'
   where routine_id = v_ra and post_id like 'urn:li:activity:eng8old%';
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_error:' || v_ra::text;
  insert into _eng8_res values ('34 evento com mais de 2h nao conta (nem 10 falhas antigas abrem)',
    v_n = 0, v_n::text);

  -- 15 falhas recentes, em dois alvos: UMA linha, agregada por rotina.
  insert into public.ob_eng_events (routine_id, target_id, lead_id, unipile_account_id, event_type, post_id, payload)
  select v_ra, case when g % 2 = 0 then t1 else t2 end,
         case when g % 2 = 0 then l1 else l2 end, c_a,
         'li_react_failed', 'urn:li:activity:eng8n' || g::text,
         jsonb_build_object('outcome','failed','error_reason','react 429 [transient]')
    from generate_series(1,15) g;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key like 'eng_error:%';
  insert into _eng8_res values ('35 15 falhas viram UM alerta agregado, nunca um por acao',
    v_n = 1, v_n::text);

  delete from public.ob_eng_events where routine_id = any (v_todas);

  -- ================ BLOCO 5 — eng_stale ===================================
  -- fila: um candidato aprovado, descoberto ha 6h, nunca tentado.
  insert into public.ob_eng_post_candidates
    (routine_id, target_id, lead_id, post_id, post_url, screen_safe, screen_source, screened_at, discovered_at)
  values (v_ra, t1, l1, 'urn:li:activity:eng8c1', 'https://li.invalid/c1',
          true, 'llm', now() - interval '6 hours', now() - interval '6 hours');

  select count(*), max(detail) into v_n, v_txt from public.ob_engine_alerts()
   where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('36 rotina ativa, janela aberta ha 5h, fila aprovada e zero reacao: ABRE',
    v_n = 1, v_n::text);

  insert into _eng8_res values ('37 o detail diz quantas publicacoes esperam e ha quanto a janela abriu',
    v_txt like '%nunca reagiu%' and v_txt like '%1 publicacao(oes) aprovada(s) esperando%'
    and v_txt like '%janela aberta ha 5h%', v_txt);

  update public.ob_eng_post_candidates set screen_safe = false, screen_reason = 'politico'
   where routine_id = v_ra;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('38 candidato REPROVADO pela triagem nao conta como fila',
    v_n = 0, v_n::text);

  update public.ob_eng_post_candidates set screen_safe = null, screen_source = 'disabled'
   where routine_id = v_ra;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('39 sem veredito e com triagem LIGADA nao conta (falha fechada, #65)',
    v_n = 0, v_n::text);

  update public.ob_eng_routines set screen_enabled = false where id = v_ra;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('40 com a triagem DESLIGADA o mesmo candidato conta',
    v_n = 1, v_n::text);
  update public.ob_eng_routines set screen_enabled = true where id = v_ra;
  update public.ob_eng_post_candidates set screen_safe = true, screen_source = 'llm' where routine_id = v_ra;

  update public.ob_eng_post_candidates set discovered_at = now() - interval '10 minutes'
   where routine_id = v_ra;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('41 candidato recem-descoberto nao abre (o tick ainda nem passou)',
    v_n = 0, v_n::text);
  update public.ob_eng_post_candidates set discovered_at = now() - interval '6 hours'
   where routine_id = v_ra;

  insert into public.ob_eng_actions
    (routine_id,target_id,lead_id,unipile_account_id,post_id,post_url,reaction_type,status,reacted_at)
  values (v_ra,t1,l1,c_a,'urn:li:activity:eng8c1','https://li.invalid/c1','linkedin_like',
          'reacted', now() - interval '6 hours');
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('42 candidato que JA esta no ledger nao e fila',
    v_n = 0, v_n::text);
  delete from public.ob_eng_actions where routine_id = v_ra;

  insert into public.ob_eng_actions
    (routine_id,target_id,lead_id,unipile_account_id,post_id,post_url,reaction_type,status,reacted_at)
  values (v_ra,t2,l2,c_a,'urn:li:activity:eng8r9','https://li.invalid/r9','linkedin_like',
          'reacted', now() - interval '1 hour');
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('43 reacao na ultima hora nao abre (a rotina esta trabalhando)',
    v_n = 0, v_n::text);
  delete from public.ob_eng_actions where routine_id = v_ra;

  update public.li_senders set react_reserved_on = v_hoje, react_reserved_count = 80
   where unipile_account_id = c_a;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('44 teto do dia consumido nao abre: adiar e o RF-07, nao defeito',
    v_n = 0, v_n::text);
  update public.li_senders set react_reserved_on = null, react_reserved_count = 0
   where unipile_account_id = c_a;

  update public.ob_eng_targets set reactions_done = 3 where id = t1;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('45 alvo no teto do lead nao abre (exaurido e fim legitimo)',
    v_n = 0, v_n::text);
  update public.ob_eng_targets set reactions_done = 0 where id = t1;

  update public.ob_eng_targets set last_reacted_on = v_hoje where id = t1;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('46 alvo que ja reagiu HOJE nao abre (teto por lead/dia)',
    v_n = 0, v_n::text);
  update public.ob_eng_targets set last_reacted_on = null where id = t1;

  update public.li_senders set market = '_eng8shut' where unipile_account_id = c_a;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('47 fora da janela nao abre (RF-08: a janela vem da CONTA, #54)',
    v_n = 0, v_n::text);

  update public.li_senders set market = '_eng8new' where unipile_account_id = c_a;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('48 janela aberta ha 1h nao abre (segunda-feira as 9h nao e rotina parada)',
    v_n = 0, v_n::text);
  update public.li_senders set market = '_eng8open' where unipile_account_id = c_a;

  update public.ob_eng_routines set starts_at = now() - interval '30 minutes' where id = v_ra;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('49 rotina ativada ha 30 min nao abre (ainda nao deu tempo)',
    v_n = 0, v_n::text);
  update public.ob_eng_routines set starts_at = now() - interval '5 hours' where id = v_ra;

  -- #61 virado em sintoma visivel: conta sem balde nunca varre, e o detail avisa.
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_ra, c_nb);
  select detail into v_txt from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_ra::text;
  -- O texto do detail mudou no review da 8.0 (#94: o balde morto virou o 3o motivo do
  -- eng_account_down e o eng_stale passou a apontar para ele). Esta asercao continuou
  -- procurando a frase antiga, e o ARQUIVO da suite dava 59/60 - achado ao reexecutar
  -- as suites na 10.0. Mesma familia do #90: o placar colado nao era o do arquivo.
  insert into _eng8_res values ('50 o detail denuncia conta sem balde de leitura (contrato #61)',
    v_txt like '%balde de leitura morto%' and v_txt like '%eng_account_down%', v_txt);
  delete from public.ob_eng_accounts where routine_id = v_ra and unipile_account_id = c_nb;

  -- ================ BLOCO 6 — "caiu -> voltou" de verdade ==================
  -- O detector so produz o conjunto de AGORA; quem vira isso em abriu/recuperou e o
  -- ob_alert_reconcile('engine'). Esta e a unica parte da suite que mexe em
  -- ob_alert_state (e ele e de todo o motor) — por isso as asercoes olham so a nossa
  -- chave, e o `raise` final devolve tudo. A condicao usada e a do eng_stale, que o
  -- bloco 5 deixou montada.
  select count(*) into v_n from public.ob_alert_reconcile('engine')
   where alert_key = 'eng_stale:' || v_ra::text and transition = 'open';
  select count(*) into v_n2 from public.ob_alert_state
   where alert_key = 'eng_stale:' || v_ra::text and source = 'engine' and notify;
  insert into _eng8_res values ('51 reconcile ABRE a condicao e guarda em ob_alert_state',
    v_n = 1 and v_n2 = 1, format('%s/%s', v_n, v_n2));

  select count(*) into v_n from public.ob_alert_reconcile('engine')
   where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('52 segundo ciclo nao repete a transicao (sem spam por ciclo)',
    v_n = 0, v_n::text);

  -- a rotina volta a reagir: a condicao deixa de existir.
  insert into public.ob_eng_actions
    (routine_id,target_id,lead_id,unipile_account_id,post_id,post_url,reaction_type,status,reacted_at)
  values (v_ra,t2,l2,c_a,'urn:li:activity:eng8done','https://li.invalid/done','linkedin_like',
          'reacted', now());
  select count(*) into v_n from public.ob_alert_reconcile('engine')
   where alert_key = 'eng_stale:' || v_ra::text and transition = 'recover';
  select count(*) into v_n2 from public.ob_alert_state where alert_key = 'eng_stale:' || v_ra::text;
  insert into _eng8_res values ('53 condicao resolvida: reconcile RECUPERA e a linha sai do estado',
    v_n = 1 and v_n2 = 0, format('%s/%s', v_n, v_n2));

  -- ======== BLOCO 7 — os achados do review (cada um com os dois lados) ======
  -- Montado sobre a RD (ativa ha 5h, conta c_disc, alvo t5), que nao foi usada pelos
  -- blocos 4-6 e por isso ainda nao tem reacao nenhuma.
  insert into public.ob_eng_post_candidates
    (routine_id, target_id, lead_id, post_id, post_url, screen_safe, screen_source, screened_at, discovered_at)
  values (v_rd, t5, l5, 'urn:li:activity:eng8d1', 'https://li.invalid/d1',
          true, 'llm', now() - interval '6 hours', now() - interval '6 hours');

  -- O LADO POSITIVO PRIMEIRO: sem ele, a asercao seguinte passaria mesmo que o
  -- cenario estivesse quebrado por outro motivo (a licao do #77 — um teste que so
  -- mostra ausencia nao prova a causa da ausencia).
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_rd::text;
  insert into _eng8_res values ('54 cenario da RD e valido: com a janela de 5h o eng_stale ABRE',
    v_n = 1, v_n::text);

  -- m-3: rotina MULTI-MERCADO. A conta da rotina passa para o mercado que abriu ha 1h
  -- e entra uma segunda conta, FORA de janela, cujo mercado abriu ha 14h. Antes do
  -- review o detector fazia `bool_or(em_janela)` ao lado de `max(horas_abertas)` e
  -- somava as duas METADES de contas diferentes: "tem conta em janela" (a de 1h) +
  -- "tem 4h abertas" (a fora de janela) = 🔴 sem que NENHUMA conta estivesse nas duas
  -- situacoes.
  update public.li_senders set market = '_eng8new'  where unipile_account_id = c_disc;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_rd, c_off);
  update public.li_senders set market = '_eng8shut', active = true where unipile_account_id = c_off;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_stale:' || v_rd::text;
  insert into _eng8_res values ('55 multi-mercado: as 4h e a janela tem de ser da MESMA conta',
    v_n = 0, v_n::text);
  delete from public.ob_eng_accounts where routine_id = v_rd and unipile_account_id = c_off;
  update public.li_senders set market = '_eng8open', active = false where unipile_account_id = c_off;
  update public.li_senders set market = '_eng8open' where unipile_account_id = c_disc;

  -- M-2: BALDE DE LEITURA MORTO. c_nb nasceu com read_tokens e read_tokens_refilled_at
  -- NULL (o estado de uma conta recem-inserida: as duas colunas sao nullable e SEM
  -- default). Nesse estado o ob_li_reserve_read calcula saldo 0 e nao atualiza nada —
  -- e, sendo ele o unico escritor de refilled_at, o saldo fica 0 PARA SEMPRE: a conta
  -- nunca varre, nunca descobre post, nunca reage. Antes do review NADA alertava: ela
  -- esta `active` e conectada, e o eng_stale nao pega porque a fila dele exige
  -- candidato aprovado — que so existe se a varredura tiver rodado.
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_rd, c_nb);
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id)
  values (v_rd, l4, c_nb);
  select detail into v_txt from public.ob_engine_alerts() where alert_key = 'eng_account_down:' || c_nb;
  insert into _eng8_res values ('56 conta que NUNCA VARRE (balde nao semeado) abre o alerta',
    v_txt like '%NUNCA VARRE%' and v_txt like '%_eng8_RD%', coalesce(v_txt, '(nao abriu)'));

  -- e os dois estados VIZINHOS que NAO podem abrir:
  -- (a) saldo cheio com refilled_at nulo — e exatamente o estado de duas contas de
  --     producao hoje, e elas varrem normalmente (saldo 20 >= 1).
  update public.li_senders set read_tokens = 20, read_tokens_refilled_at = null
   where unipile_account_id = c_nb;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_account_down:' || c_nb;
  insert into _eng8_res values ('57 saldo cheio com refilled_at nulo NAO abre (conta saudavel)',
    v_n = 0, v_n::text);

  -- (b) saldo zero mas com refilled_at preenchido: o tempo decorrido reabastece, entao
  --     e adiamento, nao defeito.
  update public.li_senders set read_tokens = 0, read_tokens_refilled_at = now() - interval '1 hour'
   where unipile_account_id = c_nb;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_account_down:' || c_nb;
  insert into _eng8_res values ('58 saldo zero que AINDA refila NAO abre (adia, nao quebra)',
    v_n = 0, v_n::text);
  delete from public.ob_eng_targets  where routine_id = v_rd and lead_id = l4;
  delete from public.ob_eng_accounts where routine_id = v_rd and unipile_account_id = c_nb;

  -- M-1: o RF-15 do lado do ALERTA. A unipile-push trata account_unavailable e
  -- post_not_found como no-op (devolve 200 de proposito "para o tick nao contar
  -- falha") mas grava status 'failed' no ledger, logo um li_react_failed aqui. Sem o
  -- filtro por `payload->>'noop'`, conta desconectada dava 5/5 = 100% e abria eng_error
  -- EM CIMA do eng_account_down, e um lead que apagou os posts abria "rotina com
  -- falhas" sem defeito nenhum. Os eventos abaixo sao gravados com o payload que a
  -- EDGE escreve de verdade, nao com um inventado pela suite (#77).
  insert into public.ob_eng_events (routine_id, target_id, lead_id, unipile_account_id, event_type, post_id, payload)
  select v_rd, t5, l5, c_disc, 'li_react_failed', 'urn:li:activity:eng8noop' || g::text,
         jsonb_build_object('outcome','failed','reaction_type','linkedin_like',
                            'api','v1','http',404,'klass','permanent','noop','post_not_found',
                            'error_reason','react 404 [post_not_found]')
    from generate_series(1,5) g;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_error:' || v_rd::text;
  insert into _eng8_res values ('59 no-op do RF-15 NAO conta como falha (5 no-op = zero alerta)',
    v_n = 0, v_n::text);

  -- e nao conta nem no DENOMINADOR: com 4 falhas reais, o piso de 5 tentativas tem de
  -- continuar valendo. Se os 5 no-op entrassem como tentativa, 4/9 = 44% abriria.
  insert into public.ob_eng_events (routine_id, target_id, lead_id, unipile_account_id, event_type, post_id, payload)
  select v_rd, t5, l5, c_disc, 'li_react_failed', 'urn:li:activity:eng8real' || g::text,
         jsonb_build_object('outcome','failed','error_reason','react 500 [transient]')
    from generate_series(1,4) g;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_error:' || v_rd::text;
  insert into _eng8_res values ('60 no-op tambem nao entra no denominador (4 reais + 5 no-op = nada)',
    v_n = 0, v_n::text);

  -- ============================ LIMPEZA ===================================
  -- o bloco 6 abriu estado e logou transicoes: sai tudo, recortado nas nossas chaves.
  delete from public.ob_alert_state where alert_key in (
    'eng_stale:' || v_ra::text, 'eng_error:' || v_ra::text,
    'eng_stale:' || v_rd::text, 'eng_error:' || v_rd::text,
    'eng_account_down:' || c_off, 'eng_account_down:' || c_disc,
    'eng_account_down:' || c_nb);
  delete from public.ob_alert_log where alert_key in (
    'eng_stale:' || v_ra::text, 'eng_error:' || v_ra::text,
    'eng_stale:' || v_rd::text, 'eng_error:' || v_rd::text,
    'eng_account_down:' || c_off, 'eng_account_down:' || c_disc,
    'eng_account_down:' || c_nb);
  delete from public.ob_eng_events          where routine_id = any (v_todas);
  delete from public.ob_eng_actions         where routine_id = any (v_todas);
  delete from public.ob_eng_post_candidates where routine_id = any (v_todas);
  delete from public.ob_eng_targets         where routine_id = any (v_todas);
  delete from public.ob_eng_accounts        where routine_id = any (v_todas);
  delete from public.ob_eng_routines        where id         = any (v_todas);
  -- RECORTADO POR ROTINA (nunca `like 'eng_lifecycle:%'` solto).
  delete from public.ob_alert_log
   where alert_key like 'eng_lifecycle:%'
     and split_part(alert_key, ':', 3) = any (array(select x::text from unnest(v_todas) x));
  delete from public.ob_alert_log           where id = v_id_outro;
  delete from public.ob_leads               where email like '%@eng8.invalid';
  delete from public.li_outbox_steps        where outbox_id = v_ob;
  delete from public.li_outbox              where id = v_ob;
  delete from public.li_senders             where unipile_account_id like '\_eng8\_%';
  delete from public.li_market_config       where market in ('_eng8open','_eng8new','_eng8shut');

  -- ===================== PLACAR, com guarda (contrato #48) =================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _eng8_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass+v_fail, c_total, v_pass;
  end if;

  select count(*) into v_n  from public.li_senders where unipile_account_id like '\_eng8\_%';
  select count(*) into v_n2 from public.ob_eng_routines where name like '\_eng8\_%';
  if v_n <> 0 or v_n2 <> 0 then raise exception 'RESIDUO: senders=% rotinas=%', v_n, v_n2; end if;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key like 'eng_%';
  if v_n <> 0 then raise exception 'RESIDUO: detector ainda ve % condicao(oes) eng_*', v_n; end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n') into v_msgs from _eng8_res where not ok;
  raise exception E'PLACAR 8.0 (alertas eng_*): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
