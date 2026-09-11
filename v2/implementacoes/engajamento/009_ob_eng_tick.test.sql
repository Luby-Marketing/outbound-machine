-- =============================================================================
-- 009_ob_eng_tick.test.sql - testes da tarefa 6.0 (ob_eng_tick)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- >>> ESTA SUITE TERMINA SEMPRE COM UM ERRO DE PROPOSITO.
-- A ultima linha e um `raise exception` com o placar. Nao e falha: e o unico jeito
-- de o `execute_sql` (MCP) MOSTRAR o resultado - `raise notice` nao volta por ali.
-- Se voce nao viu o numero, voce nao rodou a suite (licao da 4.0). E o `raise`
-- aborta a transacao inteira, entao NADA do que este bloco escreve fica gravado.
--
-- >>> O PLACAR TEM GUARDA DE CONTAGEM (contrato #48). O denominador sai do que
-- rodou, entao uma suite abortada no meio imprimiria "30/30 PASS" e pareceria
-- verde. O bloco final exige EXATAMENTE c_total asercoes antes de aceitar o placar.
--
-- >>> POR QUE ESTA SUITE PODE RODAR O TICK EM MODO REAL SEM TOCAR O LINKEDIN.
-- Porque `net.http_post` E TRANSACIONAL: ele INSERE em net.http_request_queue e
-- quem envia e o worker do pg_net, que so enxerga linha COMMITADA. Medido aqui em
-- 2026-09-10 (pg_net 0.19.5): dentro de uma subtransacao a fila foi de 0 para 1 e,
-- depois do rollback, voltou para 0 - requisicao nenhuma saiu. Como a suite
-- inteira aborta no fim, todo disparo "real" abaixo morre no rollback. A asercao
-- 56 REPROVA a suite se essa propriedade deixar de valer.
--
-- >>> O TICK NAO ESCREVE O LEDGER - QUEM ESCREVE E A EDGE.
-- Consequencia direta para quem le estes testes: depois de um tick "real" o
-- ob_eng_actions continua vazio, porque a chamada HTTP morre no rollback e a
-- ob_eng_record_action nunca roda. Entao NENHUMA asercao aqui usa o ledger como
-- SAIDA - seria verdadeira a toa. O ledger e usado so como ENTRADA (via
-- ob_eng_record_action, contrato #16) para montar estado. O que se afere do tick e
-- o que e dele: os contadores, os dois lotes (tmp_eng_react/tmp_eng_poll) e o que
-- ele escreve em ob_eng_targets/ob_eng_routines/ob_alert_log.
--
-- >>> CADA BLOCO ISOLA UMA ROTINA. Os contadores do tick sao GLOBAIS (varrem todas
-- as rotinas ativas), entao com duas rotinas ativas ao mesmo tempo so daria para
-- afirmar ">= 1" - e ">= 1" nao pega o bug de disparar 3 onde o teto e 2. Por isso
-- todas as rotinas nascem `paused` e cada bloco ativa exatamente a sua, o que
-- transforma toda asercao em IGUALDADE exata.
--
-- >>> A SUITE NAO MEXE EM NENHUMA LINHA DE PRODUCAO.
-- Diferente da suite da 5.0, que precisava abaixar o cap de contas reais, aqui o
-- cenario e 100% sintetico: dois MERCADOS proprios (um sempre aberto, outro sempre
-- fechado) e seis CONTAS proprias em li_senders. E isso que torna o teste de janela
-- deterministico - sem mercado proprio, "fora da janela" dependeria da hora em que
-- alguem roda a suite e ela passaria ou falharia por sorteio. As contas sinteticas
-- sao inertes para o motor: li_tick e ob_tick percorrem li_outbox/ob_enrollments e
-- nenhuma delas tem uma linha sequer.
--
-- Armadilhas herdadas das suites 2.0/3.0/4.0/5.0, todas valendo aqui:
--   - intervalos em HORAS, nunca em dias (timestamptz + dias e calendar-aware e a
--     suite quebraria sozinha na semana da mudanca de horario de verao).
--   - o ledger so e escrito por ob_eng_record_action (contrato #16), inclusive aqui.
--   - used_today e GLOBAL por conta: as contas sao proprias justamente para o
--     numero esperado nao depender do que o resto do banco fez hoje.
--   - messages_received.id e GENERATED ALWAYS (identity) e lead_id e TEXT (#34).
-- =============================================================================
do $suite$
declare
  c_total    constant int := 83;
  v_r13 uuid; v_t19 uuid;                        -- BLOCO 18: trava de ano vigente
  c_open     constant text := '_eng6_open';    -- conta boa, mercado sempre aberto
  c_shut     constant text := '_eng6_shut';    -- mercado sempre FECHADO
  c_cap0     constant text := '_eng6_cap0';    -- daily_react_cap = 0
  c_off      constant text := '_eng6_off';     -- li_senders.active = false
  c_burst    constant text := '_eng6_burst';   -- burst_per_tick = 1
  c_glob     constant text := '_eng6_glob';    -- daily_react_cap = 1 (teto global)
  c_noread   constant text := '_eng6_noread'; -- balde de LEITURA vazio, sem refil

  v_l        uuid[] := array(select gen_random_uuid() from generate_series(1,23));   -- 23: BLOCO 18
  v_all      uuid[];
  v_r1 uuid; v_r2 uuid; v_r3 uuid; v_r4 uuid; v_r5 uuid;
  v_r6 uuid; v_r7 uuid; v_r8 uuid; v_r9 uuid;
  v_t1 uuid; v_t2 uuid; v_t4 uuid; v_t5 uuid;
  v_t6 uuid; v_t7 uuid; v_t8 uuid; v_t9 uuid; v_t10 uuid; v_t11 uuid;
  v_t12 uuid; v_t13 uuid; v_t14 uuid; v_t15 uuid;
  v_r10 uuid; v_r11 uuid; v_r12 uuid;
  v_t16 uuid; v_t17 uuid; v_t18 uuid;
  v_tok_antes numeric; v_tok_depois numeric;
  v_eq_bloq int; v_eq_opt int; v_eq_resp int;
  v_bool boolean; v_lote uuid[];
  v_camp2 constant uuid := 'e6e6e6e6-0000-4000-8000-00000000e603';
  v_seq2  constant uuid := 'e6e6e6e6-0000-4000-8000-00000000e604';
  v_enr   constant uuid := 'e6e6e6e6-0000-4000-8000-00000000e605';
  v_enr2  constant uuid := 'e6e6e6e6-0000-4000-8000-00000000e606';
  v_camp constant uuid := 'e6e6e6e6-0000-4000-8000-00000000e601';
  v_seq  constant uuid := 'e6e6e6e6-0000-4000-8000-00000000e602';
  v_j jsonb;
  v_n int; v_n2 int; v_txt text; v_ts timestamptz; v_ts2 timestamptz;
  v_q_before bigint; v_q_inside bigint; v_q_after bigint;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _eng6_res(name text, ok boolean, detail text) on commit drop;
  delete from _eng6_res;

  -- ═══════════════════════════════════════════════════════════════════════════
  -- GUARDA DE AMBIENTE
  -- ═══════════════════════════════════════════════════════════════════════════
  -- Os contadores do tick sao globais. Uma rotina de verdade no ar somaria os
  -- numeros dela aos nossos e a suite mentiria. Melhor recusar do que medir errado
  -- (mesma licao do "contas ociosas" da 5.0, contrato #43).
  select count(*) into v_n from public.ob_eng_routines where status = 'active';
  if v_n <> 0 then
    raise exception 'AMBIENTE IMPROPRIO: existem % rotina(s) de engajamento ATIVAS. Esta suite mede contadores globais e precisa do banco sem rotina no ar.', v_n;
  end if;

  -- ═══════════════════════════════════════════════════════════════════════════
  -- SETUP
  -- ═══════════════════════════════════════════════════════════════════════════
  -- Mercados sinteticos. O "aberto" ignora dia da semana e cobre as 24h, entao
  -- ob_li_in_window devolve true a qualquer hora; o "fechado" tem active=false,
  -- que e a primeira clausula do AND. Nenhum dos dois depende do relogio.
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values ('_eng6open', 'America/New_York', 0, 24, false, true),
         ('_eng6shut', 'America/New_York', 0, 24, false, false);

  insert into public.li_senders (unipile_account_id, display_name, market, active, daily_react_cap, burst_per_tick)
  values (c_open,  'ENG6 Open',  '_eng6open', true,  80, 3),
         (c_shut,  'ENG6 Shut',  '_eng6shut', true,  80, 3),
         (c_cap0,  'ENG6 Cap0',  '_eng6open', true,   0, 3),
         (c_off,   'ENG6 Off',   '_eng6open', false, 80, 3),
         (c_burst, 'ENG6 Burst', '_eng6open', true,  80, 1),
         (c_glob,  'ENG6 Glob',  '_eng6open', true,   1, 3),
         (c_noread,'ENG6 NoRead','_eng6open', true,  80, 3);
  -- C-1: balde de LEITURA vazio e SEM refil. Sem zerar o refil, 60/h devolveria um
  -- token em 1 minuto e o teste passaria ou falharia conforme a lentidao da suite.
  update public.li_senders
     set read_tokens = 0, read_tokens_max = 20, read_refill_per_hour = 0,
         read_tokens_refilled_at = now()
   where unipile_account_id = c_noread;
  -- e as contas que PRECISAM varrer nos outros blocos comecam com o balde cheio.
  update public.li_senders
     set read_tokens = 20, read_tokens_max = 20, read_refill_per_hour = 60,
         read_tokens_refilled_at = now()
   where unipile_account_id in (c_open, c_shut, c_cap0, c_burst, c_glob);

  -- ob_leads nao tem full_name: o nome e first_name + last_name.
  insert into public.ob_leads (id, first_name, last_name, email, company, linkedin_url, created_at)
  select v_l[i], 'ENG6', 'Lead ' || i, '_eng6_' || i || '@teste.invalid', 'ENG6 Corp ' || i,
         'https://www.linkedin.com/in/_eng6_' || i, now() - make_interval(hours => 100 - i)
    from generate_series(1,23) i;

  -- Todas as rotinas nascem PAUSED. Cada bloco ativa a sua (ver nota de isolamento).
  -- ends_at e DERIVADO por trigger (contrato #6): quem manda e starts_at +
  -- duration_days, e escrever ends_at a mao nao adianta.
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r1_principal', 'paused', '_eng6open', 7, now() - interval '2 hours', 3, 1) returning id into v_r1;
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r2_janela_fechada', 'paused', '_eng6open', 7, now() - interval '2 hours', 3, 1) returning id into v_r2;
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r3_pausada', 'paused', '_eng6open', 1, now() - interval '240 hours', 3, 1) returning id into v_r3;
  -- vencida: starts_at ha 240h (10 dias) com duracao de 1 dia => ends_at no passado
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r4_vencida', 'paused', '_eng6open', 1, now() - interval '240 hours', 3, 1) returning id into v_r4;
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r5_dois_por_dia', 'paused', '_eng6open', 7, now() - interval '2 hours', 3, 2) returning id into v_r5;
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r6_cap_zero', 'paused', '_eng6open', 7, now() - interval '2 hours', 3, 1) returning id into v_r6;
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r7_burst', 'paused', '_eng6open', 7, now() - interval '2 hours', 3, 3) returning id into v_r7;
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r8_teto_global', 'paused', '_eng6open', 7, now() - interval '2 hours', 3, 1) returning id into v_r8;
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r9_um_por_lead', 'paused', '_eng6open', 7, now() - interval '2 hours', 1, 1) returning id into v_r9;
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r10_comeca_amanha', 'paused', '_eng6open', 7, now() + interval '48 hours', 3, 1) returning id into v_r10;
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day, screen_enabled)
  values ('_eng6_r11_triagem_off', 'paused', '_eng6open', 7, now() - interval '2 hours', 3, 1, false) returning id into v_r11;
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r12_sem_leitura', 'paused', '_eng6open', 7, now() - interval '2 hours', 3, 1) returning id into v_r12;
  v_all := array[v_r1,v_r2,v_r3,v_r4,v_r5,v_r6,v_r7,v_r8,v_r9,v_r10,v_r11,v_r12];

  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values
    (v_r1, c_open), (v_r1, c_off), (v_r1, c_glob),
    (v_r2, c_shut), (v_r3, c_open), (v_r4, c_open), (v_r5, c_open),
    (v_r6, c_cap0), (v_r7, c_burst), (v_r8, c_glob), (v_r9, c_open),
    (v_r10, c_open), (v_r11, c_open), (v_r12, c_noread);

  -- Alvos. next_poll_at no futuro por padrao: quem participa da fase de VARREDURA
  -- e escolhido explicitamente, senao todo alvo do cenario disputaria o lote e os
  -- numeros esperados dependeriam da ordem.
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r1, v_l[1], c_open, now() + interval '10 hours') returning id into v_t1;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r2, v_l[2], c_shut, now() + interval '10 hours') returning id into v_t2;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r5, v_l[4], c_open, now() + interval '10 hours') returning id into v_t4;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r6, v_l[5], c_cap0, now() + interval '10 hours') returning id into v_t5;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r7, v_l[6], c_burst, now() + interval '10 hours') returning id into v_t6;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r8, v_l[7], c_glob, now() + interval '10 hours') returning id into v_t7;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r9, v_l[8], c_open, now() + interval '10 hours') returning id into v_t8;
  -- alvos de VARREDURA (devidos agora)
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r1, v_l[9], c_open, now() - interval '1 hour') returning id into v_t9;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r6, v_l[10], c_cap0, now() - interval '1 hour') returning id into v_t10;
  -- alvos de supressao / filtros de fila
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r1, v_l[11], c_open, now() + interval '10 hours') returning id into v_t11;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r1, v_l[12], c_open, now() + interval '10 hours') returning id into v_t12;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r1, v_l[13], c_open, now() + interval '10 hours') returning id into v_t13;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r1, v_l[14], c_off, now() + interval '10 hours') returning id into v_t14;
  -- alvo da conta c_glob DENTRO da r1: e ele que prova que o teto e global
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r1, v_l[15], c_glob, now() + interval '10 hours') returning id into v_t15;
  -- N-1: alvo de rotina que so comeca depois de amanha
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r10, v_l[17], c_open, now() - interval '1 hour') returning id into v_t16;
  -- M-4: alvo de rotina com a triagem DESLIGADA
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r11, v_l[18], c_open, now() + interval '10 hours') returning id into v_t17;
  -- C-1: alvo devido numa conta sem token de leitura
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r12, v_l[19], c_noread, now() - interval '1 hour') returning id into v_t18;

  -- Candidatos. post_id TEM de ser urn:li:% (CHECK, contrato #27).
  insert into public.ob_eng_post_candidates (routine_id, target_id, lead_id, post_id, post_url, posted_at, screen_safe)
  values (v_r1, v_t1,  v_l[1],  'urn:li:activity:eng6_01', 'https://x.invalid/1',  now() - interval '1 hour',  true),
         (v_r2, v_t2,  v_l[2],  'urn:li:activity:eng6_02', 'https://x.invalid/2',  now() - interval '1 hour',  true),
         (v_r5, v_t4,  v_l[4],  'urn:li:activity:eng6_04', 'https://x.invalid/4',  now() - interval '1 hour',  true),
         (v_r5, v_t4,  v_l[4],  'urn:li:activity:eng6_05', 'https://x.invalid/5',  now() - interval '2 hours', true),
         (v_r5, v_t4,  v_l[4],  'urn:li:activity:eng6_06', 'https://x.invalid/6',  now() - interval '3 hours', true),
         (v_r6, v_t5,  v_l[5],  'urn:li:activity:eng6_07', 'https://x.invalid/7',  now() - interval '1 hour',  true),
         (v_r7, v_t6,  v_l[6],  'urn:li:activity:eng6_08', 'https://x.invalid/8',  now() - interval '1 hour',  true),
         (v_r7, v_t6,  v_l[6],  'urn:li:activity:eng6_09', 'https://x.invalid/9',  now() - interval '2 hours', true),
         (v_r8, v_t7,  v_l[7],  'urn:li:activity:eng6_10', 'https://x.invalid/10', now() - interval '1 hour',  true),
         (v_r9, v_t8,  v_l[8],  'urn:li:activity:eng6_11', 'https://x.invalid/11', now() - interval '1 hour',  true),
         (v_r1, v_t11, v_l[11], 'urn:li:activity:eng6_12', 'https://x.invalid/12', now() - interval '1 hour',  true),
         (v_r1, v_t12, v_l[12], 'urn:li:activity:eng6_13', 'https://x.invalid/13', now() - interval '1 hour',  true),
         (v_r1, v_t13, v_l[13], 'urn:li:activity:eng6_14', 'https://x.invalid/14', now() - interval '1 hour',  true),
         (v_r1, v_t14, v_l[14], 'urn:li:activity:eng6_15', 'https://x.invalid/15', now() - interval '1 hour',  true),
         -- M-5: SEGUNDO candidato do t8. Sem ele, a asercao 11 passava pelo `not
         -- exists` do ledger sozinho e continuaria verde mesmo se alguem apagasse a
         -- clausula `t.reactions_done < r2.max_per_lead` do lote.
         (v_r9, v_t8,  v_l[8],  'urn:li:activity:eng6_11b','https://x.invalid/11b', now() - interval '4 hours', true),
         -- M-4: candidato sem veredito (screen_safe null) numa rotina com triagem OFF
         (v_r11, v_t17, v_l[18], 'urn:li:activity:eng6_17', 'https://x.invalid/17', now() - interval '1 hour', null),
         -- N-1: candidato de rotina que ainda nao comecou
         (v_r10, v_t16, v_l[17], 'urn:li:activity:eng6_16', 'https://x.invalid/16', now() - interval '1 hour', true);

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 1 - janela comercial (RF-08)
  -- ═══════════════════════════════════════════════════════════════════════════
  -- A r2 usa a conta do mercado FECHADO, mas a ROTINA esta no mercado aberto.
  -- Este bloco so passa porque a janela vem da CONTA (contrato #21).
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r2;

  v_j := public.ob_eng_tick(true, 100, false);
  insert into _eng6_res values ('01 tick devolve ok', (v_j->>'ok')::bool, v_j::text);
  insert into _eng6_res values ('02 fora da janela: zero disparo',
    (v_j->>'react_fired')::int = 0, v_j->>'react_fired');
  insert into _eng6_res values ('03 fora da janela: contabilizado em skipped_window',
    (v_j->>'skipped_window')::int = 1, v_j->>'skipped_window');

  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('04 skip_window libera o mesmo alvo',
    (v_j->>'react_fired')::int = 1 and (v_j->>'skipped_window')::int = 0,
    v_j->>'react_fired' || '/' || (v_j->>'skipped_window'));

  -- fora da janela o modo REAL tambem nao escreve nada
  perform public.ob_eng_tick(false, 100, false);
  select locked_at into v_ts from public.ob_eng_targets where id = v_t2;
  insert into _eng6_res values ('05 real fora da janela nao trava o alvo', v_ts is null, v_ts::text);

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 2 - teto por lead/DIA (RF-05) - r5: 3 candidatos, cap 2/dia
  -- ═══════════════════════════════════════════════════════════════════════════
  -- Esta e a asercao que pega o bug que o tmp_eng_tickcnt existe para evitar:
  -- done_today e medido UMA vez, na montagem do lote, e o ledger so e escrito
  -- quando a edge responde. Sem contador por tick, os TRES candidatos disparariam.
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r5;

  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('06 teto/dia: 3 candidatos e cap 2 => 2 disparos',
    (v_j->>'react_fired')::int = 2, v_j->>'react_fired');

  perform public.ob_eng_tick(false, 100, true);
  select locked_at into v_ts from public.ob_eng_targets where id = v_t4;
  insert into _eng6_res values ('07 alvo que reagiu fica travado', v_ts is not null, v_ts::text);
  update public.ob_eng_targets set locked_at = null where id = v_t4;

  -- com as duas reacoes do dia ja no ledger, o terceiro candidato nao sai hoje
  perform public.ob_eng_record_action(v_r5, v_t4, v_l[4], c_open, 'urn:li:activity:eng6_04', 'reacted', 'linkedin_like');
  perform public.ob_eng_record_action(v_r5, v_t4, v_l[4], c_open, 'urn:li:activity:eng6_05', 'reacted', 'linkedin_like');
  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('08 teto/dia cheio: o 3o candidato nao dispara',
    (v_j->>'react_fired')::int = 0, v_j->>'react_fired');

  update public.ob_eng_routines set max_per_lead_per_day = 3 where id = v_r5;
  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('09 subir o cap/dia libera o 3o candidato',
    (v_j->>'react_fired')::int = 1, v_j->>'react_fired');

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 3 - teto TOTAL por lead (RF-05) - r9: max_per_lead = 1
  -- ═══════════════════════════════════════════════════════════════════════════
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r9;

  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('10 teto/lead: 2 candidatos e max_per_lead 1 => 1 disparo',
    (v_j->>'react_fired')::int = 1, v_j->>'react_fired');

  -- M-5: o t8 tem DOIS candidatos. Gravar um como reacted enche o teto (max_per_lead
  -- = 1) e deixa o outro na fila — entao um react_fired = 0 aqui so pode vir da
  -- clausula de teto, nao do `not exists` do ledger.
  perform public.ob_eng_record_action(v_r9, v_t8, v_l[8], c_open, 'urn:li:activity:eng6_11', 'reacted', 'linkedin_like');
  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('11 teto/lead cheio: nao dispara (com 2o candidato livre na fila)',
    (v_j->>'react_fired')::int = 0, v_j->>'react_fired');
  insert into _eng6_res values ('12 teto/lead cheio: contado como exhausted',
    (v_j->>'targets_exhausted')::int = 1, v_j->>'targets_exhausted');

  select status into v_txt from public.ob_eng_targets where id = v_t8;
  insert into _eng6_res values ('13 dry-run NAO muda o status do alvo', v_txt = 'active', v_txt);

  perform public.ob_eng_tick(false, 100, true);
  select status into v_txt from public.ob_eng_targets where id = v_t8;
  insert into _eng6_res values ('14 real: alvo cheio vira exhausted', v_txt = 'exhausted', v_txt);

  -- subir o teto RESSUSCITA: sem isso o alvo ficaria parado para sempre
  update public.ob_eng_routines set max_per_lead = 3 where id = v_r9;
  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('15 subir o teto ressuscita o exhausted',
    (v_j->>'targets_revived')::int = 1, v_j->>'targets_revived');
  perform public.ob_eng_tick(false, 100, true);
  select status into v_txt from public.ob_eng_targets where id = v_t8;
  insert into _eng6_res values ('16 real: alvo volta para active', v_txt = 'active', v_txt);

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 4 - teto diario da CONTA (RF-07) - r6 com daily_react_cap = 0
  -- ═══════════════════════════════════════════════════════════════════════════
  -- cap 0 e o gesto natural de "essa conta nao reage" (contrato #44).
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r6;

  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('17 cap 0: nenhum disparo',
    (v_j->>'react_fired')::int = 0, v_j->>'react_fired');
  insert into _eng6_res values ('18 cap 0: contabilizado em skipped_cap',
    (v_j->>'skipped_cap')::int = 1, v_j->>'skipped_cap');

  perform public.ob_eng_tick(false, 100, true);
  select status into v_txt from public.ob_eng_targets where id = v_t5;
  insert into _eng6_res values ('19 cap 0: alvo continua active (adia, nao perde)', v_txt = 'active', v_txt);
  select count(*) into v_n from public.ob_eng_post_candidates where target_id = v_t5;
  insert into _eng6_res values ('20 cap 0: candidato continua na fila', v_n = 1, v_n::text);

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 5 - burst por tick - r7: conta com burst_per_tick = 1, 2 candidatos
  -- ═══════════════════════════════════════════════════════════════════════════
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r7;

  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('21 burst 1: so 1 disparo por tick',
    (v_j->>'react_fired')::int = 1, v_j->>'react_fired');
  insert into _eng6_res values ('22 burst: o excedente vai para skipped_burst',
    (v_j->>'skipped_burst')::int = 1, v_j->>'skipped_burst');

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 6 - o teto da conta e GLOBAL, nao por rotina (contrato #43)
  -- ═══════════════════════════════════════════════════════════════════════════
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r8;

  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('23 conta c_glob (cap 1) livre: dispara 1',
    (v_j->>'react_fired')::int = 1, v_j->>'react_fired');

  -- gasta o unico ponto do cap por uma rotina DIFERENTE (e ate PAUSADA): o teto e
  -- do provedor, e o provedor nao sabe de que rotina veio a reacao.
  perform public.ob_eng_record_action(v_r1, v_t15, v_l[15], c_glob,
      'urn:li:activity:eng6_glob', 'reacted', 'linkedin_like');
  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('24 cap gasto por OUTRA rotina bloqueia esta',
    (v_j->>'react_fired')::int = 0, v_j->>'react_fired');
  insert into _eng6_res values ('25 e aparece como skipped_cap',
    (v_j->>'skipped_cap')::int = 1, v_j->>'skipped_cap');

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 7 - encerramento por ends_at (RF-13) e o evento de ciclo de vida
  -- ═══════════════════════════════════════════════════════════════════════════
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r4;

  select count(*) into v_n2 from public.ob_alert_log where alert_key like 'eng_lifecycle:%';
  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('26 encerramento: dry-run conta a rotina vencida',
    (v_j->>'routines_completed')::int = 1, v_j->>'routines_completed');
  select status into v_txt from public.ob_eng_routines where id = v_r4;
  insert into _eng6_res values ('27 encerramento: dry-run NAO encerra', v_txt = 'active', v_txt);
  select count(*) into v_n from public.ob_alert_log where alert_key like 'eng_lifecycle:%';
  insert into _eng6_res values ('28 encerramento: dry-run nao loga evento', v_n = v_n2, v_n::text);

  perform public.ob_eng_tick(false, 100, true);
  select status into v_txt from public.ob_eng_routines where id = v_r4;
  insert into _eng6_res values ('29 encerramento: real vira completed', v_txt = 'completed', v_txt);
  select count(*) into v_n from public.ob_alert_log
   where alert_key = 'eng_lifecycle:completed:' || v_r4 and transition = 'fired' and source = 'ob_eng_tick';
  insert into _eng6_res values ('30 evento de ciclo de vida gravado em ob_alert_log', v_n = 1, v_n::text);
  select severity into v_txt from public.ob_alert_log
   where alert_key = 'eng_lifecycle:completed:' || v_r4 limit 1;
  insert into _eng6_res values ('31 evento e info, nao erro', v_txt = 'info', coalesce(v_txt,'null'));

  perform public.ob_eng_tick(false, 100, true);
  select count(*) into v_n from public.ob_alert_log where alert_key = 'eng_lifecycle:completed:' || v_r4;
  insert into _eng6_res values ('32 encerramento e idempotente (1 evento so)', v_n = 1, v_n::text);

  -- a r3 tambem esta vencida, mas PAUSADA: o tick nao escreve em rotina pausada
  select status into v_txt from public.ob_eng_routines where id = v_r3;
  insert into _eng6_res values ('33 rotina pausada vencida NAO e encerrada', v_txt = 'paused', v_txt);

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 8 - RF-10 (parar) e os filtros da fila da 4.0 (contrato #21)
  -- ═══════════════════════════════════════════════════════════════════════════
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r1;
  update public.ob_eng_targets set next_poll_at = now() + interval '10 hours'
   where routine_id = v_r1;   -- neutraliza a fase de varredura neste bloco

  -- alvo parado pelo usuario
  update public.ob_eng_targets set status = 'stopped' where id = v_t11;
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t11;
  insert into _eng6_res values ('34 alvo stopped sai da fila', v_n = 0, v_n::text);
  perform public.ob_eng_tick(false, 100, true);
  select status into v_txt from public.ob_eng_targets where id = v_t11;
  insert into _eng6_res values ('35 sweep nao ressuscita alvo stopped', v_txt = 'stopped', v_txt);
  -- o tick real acima DISPAROU (e travou) os alvos validos da r1. Destravar aqui nao
  -- e faxina cosmetica: sem isso as asercoes seguintes achariam a fila vazia por
  -- causa do lock e passariam pelo motivo errado - que e pior do que falhar.
  update public.ob_eng_targets set locked_at = null where routine_id = v_r1;

  -- conta desativada em li_senders (contrato #32: a 6.0 nao supoe que a varredura filtrou)
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t14;
  insert into _eng6_res values ('36 conta inativa sai da fila', v_n = 0, v_n::text);

  -- screen_safe: false NUNCA entra; null (triagem desligada) ENTRA
  update public.ob_eng_post_candidates set screen_safe = false where target_id = v_t12;
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t12;
  insert into _eng6_res values ('37 screen_safe=false nunca entra', v_n = 0, v_n::text);

  -- M-4: com a rotina de triagem LIGADA, veredito null NAO e candidato. Antes o tick
  -- usava `is not false` e confiava numa invariante da edge (null so existiria com a
  -- triagem desligada) que vive em outro repositorio. Se o usuario LIGAR a triagem no
  -- meio da rotina (7.0), tudo que foi enfileirado sem triagem passaria sem barreira.
  update public.ob_eng_post_candidates set screen_safe = null where target_id = v_t12;
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t12;
  insert into _eng6_res values ('38 screen_safe=null com triagem LIGADA nao e candidato', v_n = 0, v_n::text);
  update public.ob_eng_post_candidates set screen_safe = true where target_id = v_t12;

  -- Ledger: as tres exclusoes NAO sao iguais, e esta asercao existe para marcar a
  -- diferenca. `failed` sai da fila apenas TEMPORARIAMENTE — a falha acabou de ser
  -- gravada, entao o backoff de 2h da C-2 a segura; a asercao 63 prova que ela volta
  -- quando o backoff passa. Ja `screened_out` (40) e `reacted` (41) saem para SEMPRE.
  -- Antes do review este teste esperava 1: `failed` voltava na hora, e era isso que
  -- fazia um post apagado ser retentado a cada ~20 min ate o fim da rotina.
  perform public.ob_eng_record_action(v_r1, v_t13, v_l[13], c_open,
      'urn:li:activity:eng6_14', 'failed', 'linkedin_like', null, null, 'erro de teste');
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t13;
  insert into _eng6_res values ('39 falha RECENTE sai da fila so por enquanto (backoff; ver 63)',
    v_n = 0, v_n::text);

  perform public.ob_eng_record_action(v_r1, v_t13, v_l[13], c_open,
      'urn:li:activity:eng6_14', 'screened_out', null, null, null, null, null, false, 'reprovado');
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t13;
  insert into _eng6_res values ('40 post screened_out sai da fila', v_n = 0, v_n::text);

  perform public.ob_eng_record_action(v_r1, v_t1, v_l[1], c_open,
      'urn:li:activity:eng6_01', 'reacted', 'linkedin_like');
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t1;
  insert into _eng6_res values ('41 post ja reagido sai da fila (idempotencia)', v_n = 0, v_n::text);

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 9 - locked_at e o reclaim por idade (contrato #22)
  -- ═══════════════════════════════════════════════════════════════════════════
  update public.ob_eng_targets set locked_at = null where routine_id = v_r1;
  update public.ob_eng_targets set next_poll_at = now() - interval '1 hour' where id = v_t9;

  update public.ob_eng_targets set locked_at = now() where id = v_t9;
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_poll where target_id = v_t9;
  insert into _eng6_res values ('42 lock recente tira o alvo da varredura', v_n = 0, v_n::text);

  update public.ob_eng_targets set locked_at = now() - interval '16 minutes' where id = v_t9;
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_poll where target_id = v_t9;
  insert into _eng6_res values ('43 lock velho e reivindicado (reclaim de 15 min)', v_n = 1, v_n::text);

  update public.ob_eng_targets set locked_at = now() where id = v_t12;
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t12;
  insert into _eng6_res values ('44 lock recente tira o alvo da fila de reacao', v_n = 0, v_n::text);
  update public.ob_eng_targets set locked_at = null where id = v_t12;

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 10 - varredura e next_poll_at
  -- ═══════════════════════════════════════════════════════════════════════════
  update public.ob_eng_targets set locked_at = null where routine_id = v_r1;
  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('45 alvo devido entra na varredura',
    (v_j->>'scan_fired')::int = 1, v_j->>'scan_fired');

  perform public.ob_eng_tick(false, 100, true);
  select locked_at into v_ts from public.ob_eng_targets where id = v_t9;
  insert into _eng6_res values ('46 varredura real trava o alvo', v_ts is not null, v_ts::text);

  update public.ob_eng_targets set locked_at = null, next_poll_at = now() + interval '10 hours'
   where id = v_t9;
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_poll where target_id = v_t9;
  insert into _eng6_res values ('47 next_poll_at futuro nao e varrido', v_n = 0, v_n::text);

  -- conta sem cota: adia a varredura em vez de gastar leitura a toa
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r6;
  update public.ob_eng_targets set locked_at = null, next_poll_at = now() - interval '1 hour'
   where id = v_t10;
  select next_poll_at into v_ts from public.ob_eng_targets where id = v_t10;

  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('48 conta sem cota: varredura adiada, nao disparada',
    (v_j->>'deferred_cap')::int = 1 and (v_j->>'scan_fired')::int = 0,
    (v_j->>'deferred_cap') || '/' || (v_j->>'scan_fired'));
  select next_poll_at into v_ts2 from public.ob_eng_targets where id = v_t10;
  insert into _eng6_res values ('49 dry-run NAO move o next_poll_at', v_ts2 = v_ts, v_ts2::text);

  perform public.ob_eng_tick(false, 100, true);
  select next_poll_at into v_ts2 from public.ob_eng_targets where id = v_t10;
  insert into _eng6_res values ('50 real empurra o next_poll_at para o futuro', v_ts2 > now(), v_ts2::text);
  insert into _eng6_res values ('51 o adiamento cai no DIA seguinte (nao em algumas horas)',
    (v_ts2 at time zone 'America/New_York')::date
      > (now() at time zone 'America/New_York')::date, v_ts2::text);

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 11 - supressao reaplicada em runtime (RF-09)
  -- ═══════════════════════════════════════════════════════════════════════════
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r1;
  update public.ob_eng_targets set next_poll_at = now() + interval '10 hours',
         locked_at = null where routine_id = v_r1;

  -- o lead 12 pede descadastro DEPOIS de ja estar carregado como alvo
  update public.ob_leads set unsubscribed = true where id = v_l[12];
  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('52 supressao em runtime e detectada',
    (v_j->>'targets_suppressed')::int = 1, v_j->>'targets_suppressed');
  insert into _eng6_res values ('53 e o alvo suprimido nao dispara',
    (v_j->>'skipped_suppressed')::int = 1, v_j->>'skipped_suppressed');

  perform public.ob_eng_tick(false, 100, true);
  select status, error_reason into v_txt, v_msgs from public.ob_eng_targets where id = v_t12;
  insert into _eng6_res values ('54 alvo suprimido vira skipped com sentinela err:opt_out',
    v_txt = 'skipped' and v_msgs = 'err:opt_out', v_txt || '/' || coalesce(v_msgs,'null'));

  -- as VARIAS fontes do contrato #35, cada uma sozinha (booleanos de ob_leads em false)
  update public.ob_leads set unsubscribed = false, do_not_contact = false where id = v_l[16];
  insert into public.ob_campaigns (id, name) values (v_camp, '_eng6_camp');
  insert into public.ob_sequences (id, campaign_id) values (v_seq, v_camp);
  insert into public.ob_enrollments (campaign_id, sequence_id, lead_id, status)
    values (v_camp, v_seq, v_l[16], 'unsubscribed');
  select motivo into v_txt from public.ob_eng_lead_suppression(array[v_l[16]]);
  insert into _eng6_res values ('55 opt-out por MATRICULA com o booleano de ob_leads false',
    v_txt = 'opt_out', coalesce(v_txt,'null'));

  insert into public.messages_received (lead_id, reply_key) values (v_l[13]::text, '_eng6_reply');
  select motivo into v_txt from public.ob_eng_lead_suppression(array[v_l[13]]);
  insert into _eng6_res values ('56 ja respondeu por messages_received (lead_id TEXT, #34)',
    v_txt = 'ja_respondeu', coalesce(v_txt,'null'));

  -- prioridade: empresa bloqueada vence opt-out (contrato #41). Sem e-mail, o
  -- casamento e por NOME - o nivel "provavel" da secao 4 de bloqueio-empresas.md.
  insert into public.block_company (company_name, blocked, motivo) values ('ENG6 Corp 16', true, 'cliente');
  update public.ob_leads set email = null, company = 'ENG6 Corp 16' where id = v_l[16];
  select motivo into v_txt from public.ob_eng_lead_suppression(array[v_l[16]]);
  insert into _eng6_res values ('57 prioridade: bloqueio de empresa vence opt-out',
    v_txt = 'empresa_bloqueada', coalesce(v_txt,'null'));

  select count(*) into v_n from public.ob_eng_lead_suppression(array[v_l[9]]);
  insert into _eng6_res values ('58 lead limpo nao e suprimido', v_n = 0, v_n::text);

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 12 - higiene
  -- ═══════════════════════════════════════════════════════════════════════════
  -- A suite INTEIRA depende disto: se net.http_post deixar de ser transacional, um
  -- teste "real" passa a MANDAR requisicao de verdade a partir de uma conta viva.
  -- Reprove a suite antes que isso aconteca.
  select count(*) into v_q_before from net.http_request_queue;
  begin
    perform net.http_post('https://example.invalid/eng6', '{}'::jsonb, '{}'::jsonb, '{}'::jsonb, 1000);
    select count(*) into v_q_inside from net.http_request_queue;
    raise exception '_eng6_probe';
  exception when others then
    if sqlerrm <> '_eng6_probe' then raise; end if;
  end;
  select count(*) into v_q_after from net.http_request_queue;
  insert into _eng6_res values ('59 net.http_post e transacional (rollback descarta)',
    v_q_inside > v_q_before and v_q_after = v_q_before,
    format('antes=%s dentro=%s depois=%s', v_q_before, v_q_inside, v_q_after));

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 13 - C-2: politica de retentativa de reacao que falhou
  -- ═══════════════════════════════════════════════════════════════════════════
  -- Antes do review, 'failed' voltava para a fila sem backoff e sem desistencia: um
  -- post apagado era retentado a cada ~20 min para sempre e — com
  -- max_per_lead_per_day = 1 — consumia a vaga do dia toda vez, deixando o lead com
  -- ZERO reacao permanentemente e sem nenhuma sentinela dizendo por que.
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r1;
  update public.ob_eng_targets set next_poll_at = now() + interval '10 hours',
         locked_at = null, status = 'active', error_reason = null where routine_id = v_r1;
  update public.ob_leads set unsubscribed = false, do_not_contact = false where id = v_l[12];
  delete from public.ob_eng_events  where routine_id = v_r1;
  delete from public.ob_eng_actions where routine_id = v_r1;
  update public.ob_eng_targets set reactions_done = 0 where routine_id = v_r1;
  update public.ob_eng_targets set status = 'stopped' where id = v_t11;

  -- >>> POR QUE ESTAS LINHAS DO LEDGER SAO INSERIDAS DIRETO, e nao pela
  -- ob_eng_record_action (contrato #16).
  -- Porque o teste precisa de uma linha ENVELHECIDA, e nao ha como envelhece-la: a
  -- ob_eng_actions tem `ob_eng_actions_moddatetime` BEFORE UPDATE, entao qualquer
  -- `update ... set updated_at = <passado>` e sobrescrito para now() pelo trigger, e
  -- a RPC sempre carimba now(). O trigger e BEFORE **UPDATE** — o INSERT nao passa
  -- por ele, e so por isso este caminho existe. E fixture de teste, nao um segundo
  -- caminho de escrita: nada em producao insere aqui direto.
  -- (a) erro PERMANENTE reconhecido pelo provedor: o post sumiu. Nunca mais volta.
  delete from public.ob_eng_actions where target_id = v_t13 and post_id = 'urn:li:activity:eng6_14';
  insert into public.ob_eng_actions (routine_id, target_id, lead_id, unipile_account_id,
         post_id, reaction_type, status, error_reason, created_at, updated_at)
  values (v_r1, v_t13, v_l[13], c_open, 'urn:li:activity:eng6_14', 'linkedin_like',
          'failed', 'react 404 [post_not_found]', now() - interval '5 hours', now() - interval '5 hours');
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t13;
  insert into _eng6_res values ('60 falha [post_not_found] nunca volta para a fila', v_n = 0, v_n::text);

  -- (b) erro classificado como permanente pelo classifyLiError
  delete from public.ob_eng_actions where target_id = v_t13 and post_id = 'urn:li:activity:eng6_14';
  insert into public.ob_eng_actions (routine_id, target_id, lead_id, unipile_account_id,
         post_id, reaction_type, status, error_reason, created_at, updated_at)
  values (v_r1, v_t13, v_l[13], c_open, 'urn:li:activity:eng6_14', 'linkedin_like',
          'failed', 'react 400 [permanent]', now() - interval '5 hours', now() - interval '5 hours');
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t13;
  insert into _eng6_res values ('61 falha [permanent] nunca volta para a fila', v_n = 0, v_n::text);

  -- (c) erro transitorio RECENTE: espera o backoff de 2h
  delete from public.ob_eng_actions where target_id = v_t13 and post_id = 'urn:li:activity:eng6_14';
  insert into public.ob_eng_actions (routine_id, target_id, lead_id, unipile_account_id,
         post_id, reaction_type, status, error_reason, created_at, updated_at)
  values (v_r1, v_t13, v_l[13], c_open, 'urn:li:activity:eng6_14', 'linkedin_like',
          'failed', 'react 429 [transient]', now() - interval '10 minutes', now() - interval '10 minutes');
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t13;
  insert into _eng6_res values ('62 falha transitoria recente respeita o backoff de 2h', v_n = 0, v_n::text);

  -- (d) mesmo erro, ja passado o backoff: volta para a fila
  delete from public.ob_eng_actions where target_id = v_t13 and post_id = 'urn:li:activity:eng6_14';
  insert into public.ob_eng_actions (routine_id, target_id, lead_id, unipile_account_id,
         post_id, reaction_type, status, error_reason, created_at, updated_at)
  values (v_r1, v_t13, v_l[13], c_open, 'urn:li:activity:eng6_14', 'linkedin_like',
          'failed', 'react 429 [transient]', now() - interval '3 hours', now() - interval '3 hours');
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t13;
  insert into _eng6_res values ('63 falha transitoria antiga volta para a fila', v_n = 1, v_n::text);

  -- (e) desistencia: a PRIMEIRA tentativa foi ha mais de 24h
  delete from public.ob_eng_actions where target_id = v_t13 and post_id = 'urn:li:activity:eng6_14';
  insert into public.ob_eng_actions (routine_id, target_id, lead_id, unipile_account_id,
         post_id, reaction_type, status, error_reason, created_at, updated_at)
  values (v_r1, v_t13, v_l[13], c_open, 'urn:li:activity:eng6_14', 'linkedin_like',
          'failed', 'react 429 [transient]', now() - interval '30 hours', now() - interval '3 hours');
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t13;
  insert into _eng6_res values ('64 depois de 24h de tentativas o tick desiste do post', v_n = 0, v_n::text);

  -- (f) ordem: quem nunca foi tentado vem antes de quem ja falhou. E o que impede um
  -- post problematico de consumir a vaga do dia do lead a cada tick.
  delete from public.ob_eng_actions where target_id = v_t13 and post_id = 'urn:li:activity:eng6_14';
  insert into public.ob_eng_actions (routine_id, target_id, lead_id, unipile_account_id,
         post_id, reaction_type, status, error_reason, created_at, updated_at)
  values (v_r1, v_t13, v_l[13], c_open, 'urn:li:activity:eng6_14', 'linkedin_like',
          'failed', 'react 429 [transient]', now() - interval '3 hours', now() - interval '3 hours');
  v_j := public.ob_eng_tick(true, 100, true);
  -- invariante: nenhum ja-falhado aparece ANTES de um nunca-tentado. Comparar o maior
  -- posto dos nunca-tentados com o menor dos ja-falhados prova a ordem sem depender
  -- de quantos candidatos existem de cada lado.
  select coalesce(max(rn) filter (where nunca_tentado), 0)
       < coalesce(min(rn) filter (where not nunca_tentado), 2147483647)
    into v_bool
    from (select nunca_tentado,
                 row_number() over (order by nunca_tentado desc, posted_at desc nulls last) rn
            from tmp_eng_react) z;
  select count(*) into v_n  from tmp_eng_react where nunca_tentado;
  select count(*) into v_n2 from tmp_eng_react where not nunca_tentado;
  insert into _eng6_res values ('65 nunca-tentado vem antes do ja-falhado na fila',
    coalesce(v_bool, false) and v_n > 0 and v_n2 > 0,
    format('nunca_tentado=%s ja_falhou=%s ordem_ok=%s', v_n, v_n2, v_bool));

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 14 - C-1: o balde de LEITURA da conta limita a varredura
  -- ═══════════════════════════════════════════════════════════════════════════
  -- Antes do review a varredura nao tinha teto por conta: o unico limite era o
  -- p_batch_size, que e global. 50 varreduras/tick na mesma conta, 6 ticks/hora,
  -- cada uma com 1 lookup + ate 3 paginas de posts, numa conta que manda convite em
  -- campanha viva.
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r12;

  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('66 conta sem token de leitura nao e varrida',
    (v_j->>'scan_fired')::int = 0 and (v_j->>'skipped_read_tokens')::int = 1,
    (v_j->>'scan_fired') || '/' || (v_j->>'skipped_read_tokens'));

  -- a varredura real CONSOME o token, no balde compartilhado do motor
  update public.ob_eng_routines set status = 'active' where id = v_r1;
  update public.ob_eng_routines set status = 'paused' where id = v_r12;
  update public.ob_eng_targets set locked_at = null, next_poll_at = now() - interval '1 hour'
   where id = v_t9;
  select read_tokens into v_tok_antes from public.li_senders where unipile_account_id = c_open;
  perform public.ob_eng_tick(false, 1, true);
  select read_tokens into v_tok_depois from public.li_senders where unipile_account_id = c_open;
  insert into _eng6_res values ('67 varredura real consome o token de leitura da conta',
    v_tok_depois < v_tok_antes, v_tok_antes::text || ' -> ' || v_tok_depois::text);

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 15 - demais correcoes do review
  -- ═══════════════════════════════════════════════════════════════════════════
  -- N-1: rotina que so comeca depois de amanha nao dispara nada hoje.
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r10;
  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6_res values ('68 rotina com starts_at no futuro nao dispara',
    (v_j->>'react_fired')::int = 0 and (v_j->>'scan_fired')::int = 0,
    (v_j->>'react_fired') || '/' || (v_j->>'scan_fired'));

  -- M-4 (a outra ponta da A38): com a triagem DESLIGADA, veredito null E candidato.
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r11;
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from tmp_eng_react where target_id = v_t17;
  insert into _eng6_res values ('69 screen_safe=null com triagem DESLIGADA e candidato', v_n = 1, v_n::text);

  -- N-3: o contador conta TRANSICAO, nao tentativa. A r4 ja foi encerrada no bloco 7.
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'completed' where id = v_r4;
  v_j := public.ob_eng_tick(false, 100, true);
  insert into _eng6_res values ('70 rotina ja completed nao conta como encerrada de novo',
    (v_j->>'routines_completed')::int = 0, v_j->>'routines_completed');

  -- M-1: o advisory lock e de TRANSACAO e reentrante. Se nao fosse, esta suite
  -- inteira (que chama o tick dezenas de vezes na mesma transacao) teria parado no
  -- primeiro 'tick_em_andamento'. A asercao existe para que a troca do
  -- pg_try_advisory_xact_lock por um lock de SESSAO (que nao solta no commit e nao e
  -- reentrante do mesmo jeito) quebre aqui, e nao em producao as 3h da manha.
  v_j := public.ob_eng_tick(true, 10, true);
  insert into _eng6_res values ('71 advisory lock nao bloqueia o proprio tick na mesma transacao',
    (v_j->>'skipped') is null and (v_j->>'ok')::bool, coalesce(v_j->>'skipped','(sem skip)'));

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 16 - as fontes de supressao que faltavam (M-3)
  -- ═══════════════════════════════════════════════════════════════════════════
  -- O contrato #35 e sobre isto: NENHUMA tabela sozinha cobre "ja respondeu" nem
  -- "pediu parada". Cada asercao abaixo liga UMA fonte, com os booleanos de ob_leads
  -- em false, e exige que ela sozinha suprima.
  insert into public.ob_campaigns (id, name) values (v_camp2, '_eng6_camp2');
  insert into public.ob_sequences (id, campaign_id) values (v_seq2, v_camp2);

  -- opt-out por ob_activities (evento de descadastro)
  insert into public.ob_enrollments (id, campaign_id, sequence_id, lead_id, status)
    values (v_enr, v_camp2, v_seq2, v_l[20], 'active');
  insert into public.ob_activities (enrollment_id, campaign_id, lead_id, channel, event_type)
    values (v_enr, v_camp2, v_l[20], 'email', 'enrollment_stopped_unsubscribe');
  select motivo into v_txt from public.ob_eng_lead_suppression(array[v_l[20]]);
  insert into _eng6_res values ('72 opt-out por ob_activities (enrollment_stopped_unsubscribe)',
    v_txt = 'opt_out', coalesce(v_txt,'null'));

  -- opt-out por ob_suppression (lista do motor, por e-mail)
  insert into public.ob_suppression (type, value, reason)
    values ('email', '_eng6_21@teste.invalid', 'unsubscribe');
  select motivo into v_txt from public.ob_eng_lead_suppression(array[v_l[21]]);
  insert into _eng6_res values ('73 opt-out por ob_suppression (unsubscribe)',
    v_txt = 'opt_out', coalesce(v_txt,'null'));

  -- ja respondeu por ob_activities: reply_received_no_stop E resposta igual - so quer
  -- dizer que a campanha nao tinha stop_on_reply.
  insert into public.ob_enrollments (id, campaign_id, sequence_id, lead_id, status)
    values (v_enr2, v_camp2, v_seq2, v_l[22], 'active');
  insert into public.ob_activities (enrollment_id, campaign_id, lead_id, channel, event_type)
    values (v_enr2, v_camp2, v_l[22], 'email', 'reply_received_no_stop');
  select motivo into v_txt from public.ob_eng_lead_suppression(array[v_l[22]]);
  insert into _eng6_res values ('74 ja respondeu por ob_activities (reply_received_no_stop)',
    v_txt = 'ja_respondeu', coalesce(v_txt,'null'));

  -- ja respondeu por ob_enrollments.status='replied' (so existe com stop_on_reply)
  insert into public.ob_enrollments (campaign_id, sequence_id, lead_id, status)
    values (v_camp2, v_seq2, v_l[14], 'replied');
  select motivo into v_txt from public.ob_eng_lead_suppression(array[v_l[14]]);
  insert into _eng6_res values ('75 ja respondeu por ob_enrollments.status=replied',
    v_txt = 'ja_respondeu', coalesce(v_txt,'null'));

  -- empresa bloqueada por DOMINIO - o nivel de casamento que cobre 52 das 54
  -- empresas da lista, e o que faltava por completo na suite.
  insert into public.block_company (company_name, domain, blocked, motivo)
    values ('ENG6 Dominio', 'eng6dom.invalid', true, 'cliente');
  update public.ob_leads set email = '_eng6_dom@eng6dom.invalid' where id = v_l[10];
  select motivo into v_txt from public.ob_eng_lead_suppression(array[v_l[10]]);
  insert into _eng6_res values ('76 empresa bloqueada por DOMINIO (nivel certeza)',
    v_txt = 'empresa_bloqueada', coalesce(v_txt,'null'));

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 17 - EQUIVALENCIA com a carga da 5.0 (M-2)
  -- ═══════════════════════════════════════════════════════════════════════════
  -- Esta e a rede de seguranca que o comentario da funcao PROMETIA e que nao existia.
  -- ob_eng_lead_suppression e uma extracao dos predicados da ob_eng_load_targets;
  -- duas copias do mesmo criterio divergem com o tempo, e foi assim que o opt-out da
  -- 5.0 ficou com uma fonte contra tres de "ja respondeu" (contrato #35).
  --
  -- A comparacao so fecha porque os leads escolhidos nao caem em nenhum motivo que
  -- e EXCLUSIVO da carga (ja_no_alvo, sem_linkedin, duplicado_pessoa): todos tem
  -- linkedin_url, nenhum e alvo da rotina nova, e nenhum e duplicata de outro.
  -- Fora esses tres, a prioridade da 5.0 se reduz exatamente a desta funcao.
  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  v_lote := array[v_l[10], v_l[13], v_l[14], v_l[16], v_l[20], v_l[21], v_l[22], v_l[9]];
  v_j := public.ob_eng_load_targets(v_r2, v_lote, true);   -- DRY-RUN: nao cria alvo

  select count(*) filter (where motivo = 'empresa_bloqueada'),
         count(*) filter (where motivo = 'opt_out'),
         count(*) filter (where motivo = 'ja_respondeu')
    into v_eq_bloq, v_eq_opt, v_eq_resp
    from public.ob_eng_lead_suppression(v_lote);

  insert into _eng6_res values ('77 EQUIVALENCIA 5.0 x 6.0: mesmo veredito nos tres motivos',
    (v_j#>>'{suprimidos,empresa_bloqueada}')::int = v_eq_bloq
    and (v_j#>>'{suprimidos,opt_out}')::int      = v_eq_opt
    and (v_j#>>'{suprimidos,ja_respondeu}')::int = v_eq_resp,
    format('5.0=%s/%s/%s  6.0=%s/%s/%s',
      v_j#>>'{suprimidos,empresa_bloqueada}', v_j#>>'{suprimidos,opt_out}',
      v_j#>>'{suprimidos,ja_respondeu}', v_eq_bloq, v_eq_opt, v_eq_resp));

  -- ═══════════════════════════════════════════════════════════════════════════
  -- BLOCO 18 - trava de ANO VIGENTE (2026-09-11)
  -- ═══════════════════════════════════════════════════════════════════════════
  -- Depois do 1o dia da piloto a regra passou a ser: so post publicado a partir de 1o
  -- de janeiro do ano corrente, no fuso da CONTA. O corte tem UM dono
  -- (ob_eng_post_min_posted_at) e o lote de reacao do tick o aplica. Os candidatos
  -- ficam a 1 hora de cada lado do corte: e a FRONTEIRA que se afere. "2024 contra
  -- ontem" passaria mesmo com o corte calculado no fuso errado.
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6_r13_ano_vigente', 'paused', '_eng6open', 7, now() - interval '2 hours', 3, 3) returning id into v_r13;
  v_all := v_all || v_r13;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r13, c_open);
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r13, v_l[23], c_open, now() + interval '10 hours') returning id into v_t19;

  -- o fuso sai da CONTA: o mercado da c_shut passa a Kiritimati (UTC+14), longe de NY
  update public.li_market_config set business_tz = 'Pacific/Kiritimati' where market = '_eng6shut';
  v_ts  := public.ob_eng_post_min_posted_at(c_open);
  v_ts2 := public.ob_eng_post_min_posted_at(c_shut);
  insert into _eng6_res values ('78 corte de ano vigente = 1o de janeiro, meia-noite no fuso da CONTA',
    v_ts  = date_trunc('year', now() at time zone 'America/New_York')   at time zone 'America/New_York'
    and v_ts2 = date_trunc('year', now() at time zone 'Pacific/Kiritimati') at time zone 'Pacific/Kiritimati'
    and v_ts <> v_ts2,
    format('NY=%s Kiritimati=%s', v_ts, v_ts2));

  insert into _eng6_res values ('79 conta sem mercado cai no fuso padrao do motor (America/New_York)',
    public.ob_eng_post_min_posted_at('_eng6_nao_existe') = v_ts,
    public.ob_eng_post_min_posted_at('_eng6_nao_existe')::text);

  insert into public.ob_eng_post_candidates (routine_id, target_id, lead_id, post_id, post_url, posted_at, screen_safe)
  values (v_r13, v_t19, v_l[23], 'urn:li:activity:eng6_ano_vigente',  'https://x.invalid/av', least(v_ts + interval '1 hour', now()), true),
         (v_r13, v_t19, v_l[23], 'urn:li:activity:eng6_ano_anterior', 'https://x.invalid/aa', v_ts - interval '1 hour', true),
         (v_r13, v_t19, v_l[23], 'urn:li:activity:eng6_sem_data',     'https://x.invalid/sd', null, true);

  update public.ob_eng_routines set status = 'paused' where id = any(v_all);
  update public.ob_eng_routines set status = 'active' where id = v_r13;
  v_j := public.ob_eng_tick(true, 100, true);

  select count(*) into v_n from tmp_eng_react where post_id = 'urn:li:activity:eng6_ano_anterior';
  insert into _eng6_res values ('80 post de 1 hora ANTES de 1o de janeiro nao entra no lote de reacao', v_n = 0, v_n::text);

  select count(*) into v_n from tmp_eng_react where post_id = 'urn:li:activity:eng6_sem_data';
  insert into _eng6_res values ('81 post sem data nao entra no lote (nao da para provar o ano)', v_n = 0, v_n::text);

  select count(*) into v_n from tmp_eng_react where post_id = 'urn:li:activity:eng6_ano_vigente';
  insert into _eng6_res values ('82 post de 1 hora DEPOIS de 1o de janeiro entra e dispara (a trava nao bloqueia tudo)',
    v_n = 1 and (v_j->>'react_fired')::int = 1,
    format('no_lote=%s react=%s', v_n, v_j->>'react_fired'));

  -- UM dono (licao do #53): o tick CHAMA a funcao (o regex exige o parentese, entao o
  -- comentario que cita o nome nao conta) e nao guarda um date_trunc('year' proprio.
  select count(*) filter (where p.prosrc ~ 'public\.ob_eng_post_min_posted_at\s*\('),
         count(*) filter (where p.prosrc ilike '%date_trunc(''year''%')
    into v_n, v_n2
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and p.proname = 'ob_eng_tick';
  insert into _eng6_res values ('83 o corte de ano tem um dono: o tick chama ob_eng_post_min_posted_at',
    v_n = 1 and v_n2 = 0, format('chama=%s copia=%s', v_n, v_n2));

  -- ═══════════════════════════════════════════════════════════════════════════
  -- LIMPEZA
  -- ═══════════════════════════════════════════════════════════════════════════
  delete from public.ob_eng_events          where routine_id = any(v_all);
  delete from public.ob_eng_actions         where routine_id = any(v_all);
  delete from public.ob_eng_post_candidates where routine_id = any(v_all);
  delete from public.ob_eng_targets         where routine_id = any(v_all);
  delete from public.ob_eng_accounts        where routine_id = any(v_all);
  delete from public.ob_eng_routines        where id         = any(v_all);
  delete from public.ob_alert_log           where alert_key like 'eng_lifecycle:%' and source = 'ob_eng_tick';
  delete from public.messages_received      where reply_key = '_eng6_reply';
  delete from public.ob_activities          where campaign_id in (v_camp, v_camp2);
  delete from public.ob_enrollments         where campaign_id in (v_camp, v_camp2);
  delete from public.ob_sequences           where campaign_id = v_camp2;
  delete from public.ob_campaigns           where id = v_camp2;
  delete from public.ob_suppression         where value = '_eng6_21@teste.invalid';
  delete from public.block_company          where company_name = 'ENG6 Dominio';
  delete from public.ob_sequences           where id = v_seq;
  delete from public.ob_campaigns           where id = v_camp;
  delete from public.block_company          where company_name = 'ENG6 Corp 16';
  delete from public.ob_leads               where id = any(v_l);
  delete from public.li_senders             where unipile_account_id in (c_open,c_shut,c_cap0,c_off,c_burst,c_glob,c_noread);
  delete from public.li_market_config       where market in ('_eng6open','_eng6shut');

  -- ═══════════════════════════════════════════════════════════════════════════
  -- PLACAR, com guarda de contagem (contrato #48)
  -- ═══════════════════════════════════════════════════════════════════════════
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _eng6_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS). Nao leia isto como placar.',
      v_pass + v_fail, c_total, v_pass;
  end if;

  select count(*) into v_n  from public.ob_eng_routines where name like '\_eng6\_%';
  select count(*) into v_n2 from public.li_senders where unipile_account_id like '\_eng6\_%';
  if v_n <> 0 or v_n2 <> 0 then
    raise exception 'RESIDUO: rotinas=% senders=%', v_n, v_n2;
  end if;
  select count(*) into v_n from public.li_market_config where market like '\_eng6%';
  if v_n <> 0 then raise exception 'RESIDUO: mercados sinteticos=%', v_n; end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n') into v_msgs from _eng6_res where not ok;
  raise exception E'PLACAR 6.0 (ob_eng_tick): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
