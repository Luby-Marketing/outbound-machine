-- =============================================================================
-- 011_ob_eng_ops.test.sql — testes da tarefa 7.0 (parar, ativar, editar, status)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO (o placar). E o unico jeito de o
-- execute_sql mostrar o resultado — `raise notice` nao volta pelo MCP — e o `raise`
-- aborta a transacao, entao NADA do que este bloco escreve fica gravado. Se voce
-- nao viu o numero, voce nao rodou a suite (licao da 4.0).
--
-- >>> RECUSA IMPRIMIR O PLACAR se nao rodarem exatamente c_total asercoes
-- (contrato #48): o denominador sai do que rodou, entao uma suite abortada no meio
-- imprimiria "40/40 PASS" e pareceria verde.
--
-- >>> O CENARIO E 100% SINTETICO: mercado proprio em li_market_config, quatro
-- contas proprias em li_senders e catorze leads proprios em ob_leads, todos
-- apagados no fim. Nenhuma linha de producao e lida como entrada nem alterada.
-- Isso importa aqui porque a suite chama ob_eng_load_targets, cuja carga por conta
-- e GLOBAL (contrato #43): com contas proprias, o rodizio e deterministico.
--
-- >>> A LIMPEZA DO ob_alert_log E RECORTADA POR ROTINA, de proposito. Um
-- `delete ... where alert_key like 'eng_lifecycle:%'` apagaria tambem o evento de
-- encerramento que o ob_eng_tick grava em producao (contrato #49) — que e o que a
-- 8.0 vai ler. O rollback do `raise` salvaria, mas a suite nao pode depender disso.
-- =============================================================================
do $suite$
declare
  c_total constant int := 98;
  c_a text := '_eng7_a'; c_b text := '_eng7_b'; c_c text := '_eng7_c'; c_off text := '_eng7_off';
  v_ra uuid; v_rb uuid; v_rc uuid; v_rd uuid; v_re uuid; v_rf uuid; v_rg uuid; v_rh uuid;
  v_rn uuid; v_rn2 uuid; v_rx uuid;
  lx1 uuid := gen_random_uuid(); lx2 uuid := gen_random_uuid();
  v_todas uuid[];
  la1 uuid := gen_random_uuid(); la2 uuid := gen_random_uuid(); la3 uuid := gen_random_uuid();
  lb1 uuid := gen_random_uuid();
  lc1 uuid := gen_random_uuid(); lc2 uuid := gen_random_uuid();
  lc3 uuid := gen_random_uuid(); lc4 uuid := gen_random_uuid();
  ld1 uuid := gen_random_uuid(); ld2 uuid := gen_random_uuid(); ld3 uuid := gen_random_uuid();
  ld4 uuid := gen_random_uuid(); ld5 uuid := gen_random_uuid();
  lg1 uuid := gen_random_uuid();
  ta1 uuid; ta2 uuid; ta3 uuid; tb1 uuid; tg1 uuid;
  -- v_ts2 faltava no arquivo ate 2026-09-10 (achado da 8.0 ao reconfirmar a suite):
  -- a asercao 83 usa as DUAS colunas (starts_at e ends_at), e sem a declaracao o DO
  -- block nem compila — 42601 antes da primeira asercao. O placar 93/93 da 7.0 foi
  -- obtido com a variavel declarada; o que ficou versionado nao compilava.
  v_j jsonb; v_j2 jsonb; v_conta jsonb; v_n int; v_n2 int; v_txt text;
  v_ts timestamptz; v_ts2 timestamptz;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _eng7_res(name text, ok boolean, detail text) on commit drop;
  delete from _eng7_res;

  -- Contrato #60: rotina de verdade no ar mudaria o que estas RPCs enxergam.
  select count(*) into v_n from public.ob_eng_routines where status = 'active';
  if v_n <> 0 then
    raise exception 'AMBIENTE IMPROPRIO: % rotina(s) ATIVAS.', v_n;
  end if;

  -- ============================ SETUP =====================================
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values ('_eng7open', 'America/New_York', 0, 24, false, true);

  insert into public.li_senders (unipile_account_id, display_name, market, active, daily_react_cap)
  values (c_a,'ENG7 A','_eng7open',true,80),(c_b,'ENG7 B','_eng7open',true,80),
         (c_c,'ENG7 C','_eng7open',true,80),(c_off,'ENG7 Off','_eng7open',false,80);
  -- contrato #61: sender sem read_tokens semeado calcula saldo zero e nunca varre.
  update public.li_senders set read_tokens = 20, read_tokens_max = 20, read_tokens_refilled_at = now()
   where unipile_account_id like '\_eng7\_%';

  insert into public.ob_leads (id, first_name, last_name, email, company, linkedin_url, created_at)
  select x.id, x.fn, 'Eng7', x.id::text || '@eng7.invalid', 'ENG7 Corp',
         'https://www.linkedin.com/in/eng7-' || x.id::text, now() - interval '10 hours'
    from (values (la1,'Ana'),(la2,'Bruno'),(la3,'Carla'),(lb1,'Dora'),
                 (lc1,'Elis'),(lc2,'Fabio'),(lc3,'Gil'),(lc4,'Hugo'),
                 (ld1,'Iris'),(ld2,'Joao'),(ld3,'Kika'),(ld4,'Lia'),(ld5,'Marco'),(lg1,'Nina')
         ) x(id, fn);

  -- RA: stop / activate / status. Ledger com 3 'reacted' em 2 leads + 1 'failed'.
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at,max_per_lead,max_per_lead_per_day)
  values ('_eng7_RA','active','_eng7open',7,now()-interval '2 hours',3,1) returning id into v_ra;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_ra,c_a),(v_ra,c_b);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_ra,la1,c_a) returning id into ta1;
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_ra,la2,c_a) returning id into ta2;
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_ra,la3,c_b) returning id into ta3;
  insert into public.ob_eng_actions (routine_id,target_id,lead_id,unipile_account_id,post_id,post_url,reaction_type,status,reacted_at)
  values (v_ra,ta1,la1,c_a,'urn:li:activity:eng7a1','https://li.invalid/a1','linkedin_like','reacted',now()-interval '3 hours'),
         (v_ra,ta1,la1,c_a,'urn:li:activity:eng7a2','https://li.invalid/a2','linkedin_like','reacted',now()-interval '2 hours'),
         (v_ra,ta2,la2,c_a,'urn:li:activity:eng7a3','https://li.invalid/a3','linkedin_like','reacted',now()-interval '1 hour');
  insert into public.ob_eng_actions (routine_id,target_id,lead_id,unipile_account_id,post_id,status,error_reason)
  values (v_ra,ta3,la3,c_b,'urn:li:activity:eng7a4','failed','react 404 [post_not_found]');
  insert into public.ob_eng_events (routine_id,target_id,lead_id,event_type,post_id)
  values (v_ra,ta3,la3,'li_react_failed','urn:li:activity:eng7a4');

  -- ======================== BLOCO 1 — ob_eng_stop ==========================
  v_j := public.ob_eng_stop(v_ra, true, 'pausar');
  select status into v_txt from public.ob_eng_routines where id = v_ra;
  select count(*) into v_n from public.ob_alert_log where alert_key like 'eng_lifecycle:%' || v_ra::text;
  insert into _eng7_res values ('01 stop dry-run nao escreve nada',
    v_txt='active' and v_n=0 and (v_j->>'aplicou')='false', format('%s/%s',v_txt,v_n));

  insert into _eng7_res values ('02 stop dry-run projeta o status futuro',
    (v_j->>'status_depois')='paused', v_j->>'status_depois');

  v_j := public.ob_eng_stop(v_ra, false, 'pausar');
  select status into v_txt from public.ob_eng_routines where id = v_ra;
  insert into _eng7_res values ('03 stop real pausa a rotina',
    v_txt='paused' and (v_j->>'aplicou')='true', v_txt);

  select count(*) into v_n from public.ob_alert_log
   where alert_key = 'eng_lifecycle:paused:' || v_ra::text and transition='fired' and source='ob_eng_ops';
  insert into _eng7_res values ('04 stop grava UM evento de ciclo de vida', v_n=1, v_n::text);

  -- A asercao do RF-10: sem este numero a skill deixa o usuario deduzir que parar
  -- reverte alguma coisa.
  insert into _eng7_res values ('05 stop devolve quantas reacoes ficam no ar (RF-10)',
    (v_j->>'reacoes_no_ar')::int=3 and (v_j->>'leads_com_reacao')::int=2, v_j->>'reacoes_no_ar');

  select count(*) into v_n from public.ob_eng_actions where routine_id=v_ra;
  insert into _eng7_res values ('06 stop NAO toca no ledger', v_n=4, v_n::text);

  select count(*) into v_n from public.ob_eng_targets where routine_id=v_ra and status='active';
  insert into _eng7_res values ('07 stop NAO mexe nos alvos', v_n=3, v_n::text);

  v_j := public.ob_eng_stop(v_ra, false, 'pausar');
  select count(*) into v_n from public.ob_alert_log where alert_key='eng_lifecycle:paused:'||v_ra::text;
  insert into _eng7_res values ('08 pausar de novo e no-op idempotente, sem 2o evento',
    (v_j->>'ja_estava')='true' and v_n=1, format('%s/%s',v_j->>'ja_estava',v_n));

  -- o proxy de "disparo em voo": o pg_net ja enfileirado drena depois do pause.
  update public.ob_eng_targets set locked_at=now() where id=ta1;
  v_j := public.ob_eng_stop(v_ra, true, 'encerrar');
  insert into _eng7_res values ('09 stop conta disparos possivelmente em voo',
    (v_j->>'disparos_possivelmente_em_voo')::int=1, v_j->>'disparos_possivelmente_em_voo');
  update public.ob_eng_targets set locked_at=null where id=ta1;

  begin
    perform public.ob_eng_stop(v_ra, true, 'apagar');
    insert into _eng7_res values ('10 p_mode invalido estoura 22023', false, 'nao estourou');
  exception when sqlstate '22023' then
    insert into _eng7_res values ('10 p_mode invalido estoura 22023', true, '22023');
  end;

  begin
    perform public.ob_eng_stop(gen_random_uuid(), true, 'pausar');
    insert into _eng7_res values ('11 rotina inexistente estoura 22023', false, 'nao estourou');
  exception when sqlstate '22023' then
    insert into _eng7_res values ('11 rotina inexistente estoura 22023', true, '22023');
  end;

  -- ====================== BLOCO 2 — ob_eng_activate ========================
  -- RE: conta boa, ZERO alvo. Ativar assim seria no-op silencioso com cara de
  -- sucesso — o contrato #40 um nivel acima.
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at)
  values ('_eng7_RE','paused','_eng7open',7,now()) returning id into v_re;
  insert into public.ob_eng_accounts (routine_id,unipile_account_id) values (v_re,c_a);
  v_j := public.ob_eng_activate(v_re, true);
  insert into _eng7_res values ('12 ativar rotina SEM ALVO e recusado com motivo',
    (v_j->>'ok')='false' and (v_j->>'motivo')='sem_alvo', v_j->>'motivo');

  -- RF: so conta morta
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at)
  values ('_eng7_RF','paused','_eng7open',7,now()) returning id into v_rf;
  insert into public.ob_eng_accounts (routine_id,unipile_account_id) values (v_rf,c_off);
  v_j := public.ob_eng_activate(v_rf, true);
  insert into _eng7_res values ('13 ativar sem conta disponivel e recusado com motivo',
    (v_j->>'ok')='false' and (v_j->>'motivo')='sem_conta_disponivel'
    and jsonb_array_length(v_j->'contas_fora')=1, v_j->>'motivo');

  -- RG: prazo vencido
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at)
  values ('_eng7_RG','paused','_eng7open',1,now()-interval '10 days') returning id into v_rg;
  insert into public.ob_eng_accounts (routine_id,unipile_account_id) values (v_rg,c_a);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_rg,lg1,c_a) returning id into tg1;
  v_j := public.ob_eng_activate(v_rg, true);
  insert into _eng7_res values ('14 ativar com duracao vencida e recusado com motivo',
    (v_j->>'ok')='false' and (v_j->>'motivo')='duracao_vencida', v_j->>'motivo');

  v_j := public.ob_eng_activate(v_ra, true);
  select status into v_txt from public.ob_eng_routines where id=v_ra;
  insert into _eng7_res values ('15 activate dry-run nao escreve', v_txt='paused', v_txt);

  insert into _eng7_res values ('16 o resumo do RF-16 diz que a reacao e IRREVERSIVEL',
    (v_j->'resumo'->>'irreversivel')='true'
    and (v_j->'resumo'->>'aviso_irreversibilidade') is not null,
    v_j->'resumo'->>'irreversivel');

  insert into _eng7_res values ('17 o resumo traz alvos, contas, reacao, tetos e janela',
    (v_j->'resumo'->>'alvos_ativos')::int=3
    and jsonb_array_length(v_j->'resumo'->'contas')=2
    and (v_j->'resumo'->>'reacao')='linkedin_like'
    and (v_j->'resumo'->>'max_por_lead')::int=3,
    v_j->'resumo'->>'alvos_ativos');

  -- o item que a 5.0 deixou em aberto: dizer "N alvos" sem a capacidade e prometer
  -- alcance que a rotina nao tem.
  insert into _eng7_res values ('18 a capacidade estimada existe e limita o alcance prometido',
    (v_j->'capacidade'->>'reacoes_possiveis_ate_o_fim')::bigint > 0
    and (v_j->'capacidade'->>'alvos_alcancaveis_estimado')::bigint = 3,
    v_j->'capacidade'->>'reacoes_possiveis_ate_o_fim');

  v_j := public.ob_eng_activate(v_ra, false);
  select status into v_txt from public.ob_eng_routines where id=v_ra;
  select count(*) into v_n from public.ob_alert_log where alert_key='eng_lifecycle:activated:'||v_ra::text;
  insert into _eng7_res values ('19 activate real ativa e grava o evento',
    v_txt='active' and v_n=1, format('%s/%s',v_txt,v_n));

  v_j := public.ob_eng_activate(v_ra, false);
  insert into _eng7_res values ('20 activate e idempotente', (v_j->>'ja_estava')='true', v_j->>'ja_estava');

  v_j := public.ob_eng_stop(v_ra, false, 'encerrar');
  select count(*) into v_n from public.ob_alert_log where alert_key='eng_lifecycle:stopped:'||v_ra::text;
  select status into v_txt from public.ob_eng_routines where id=v_ra;
  -- alert_key proprio: "o usuario parou" e "chegou ao fim do prazo" sao fatos
  -- diferentes, e o do prazo e o eng_lifecycle:completed do tick.
  insert into _eng7_res values ('21 encerrar leva a completed com alert_key proprio',
    v_txt='completed' and v_n=1, format('%s/%s',v_txt,v_n));

  v_j := public.ob_eng_stop(v_ra, true, 'pausar');
  insert into _eng7_res values ('22 pausar rotina encerrada e recusado',
    (v_j->>'ok')='false' and (v_j->>'motivo')='rotina_encerrada', v_j->>'motivo');

  -- o que torna "estender a duracao e reativar" um caminho real, e nao um circulo
  v_j := public.ob_eng_activate(v_ra, false);
  select status into v_txt from public.ob_eng_routines where id=v_ra;
  insert into _eng7_res values ('23 rotina completed com prazo no futuro PODE voltar',
    (v_j->>'ok')='true' and v_txt='active', format('%s/%s',v_j->>'ok',v_txt));

  perform public.ob_eng_stop(v_ra, false, 'pausar');

  -- ==================== BLOCO 3 — ob_eng_edit_routine ======================
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at,max_per_lead,max_per_lead_per_day,screen_enabled)
  values ('_eng7_RB','paused','_eng7open',5,now()-interval '1 hour',3,1,false) returning id into v_rb;
  insert into public.ob_eng_accounts (routine_id,unipile_account_id) values (v_rb,c_a);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id,reactions_done)
  values (v_rb,lb1,c_a,3) returning id into tb1;
  insert into public.ob_eng_post_candidates (routine_id,target_id,lead_id,post_id,post_url,posted_at,screen_safe,screen_source,screened_at,screen_model)
  values (v_rb,tb1,lb1,'urn:li:activity:eng7b1','https://li.invalid/b1',now(),null,'disabled',now(),null),
         (v_rb,tb1,lb1,'urn:li:activity:eng7b2','https://li.invalid/b2',now(),null,'disabled',now(),null),
         (v_rb,tb1,lb1,'urn:li:activity:eng7b3','https://li.invalid/b3',now(),true,'llm',now(),'openai/gpt-4o-mini');

  v_j := public.ob_eng_edit_routine(v_rb, p_duration_days := 10, p_dry_run := true);
  select duration_days into v_n from public.ob_eng_routines where id=v_rb;
  insert into _eng7_res values ('24 edit dry-run nao escreve', v_n=5, v_n::text);

  v_j := public.ob_eng_edit_routine(v_rb, p_duration_days := 10, p_dry_run := false);
  select duration_days, ends_at into v_n, v_ts from public.ob_eng_routines where id=v_rb;
  insert into _eng7_res values ('25 editar a duracao recalcula ends_at pelo trigger',
    v_n=10 and v_ts = (select starts_at + interval '10 days' from public.ob_eng_routines where id=v_rb),
    format('%s/%s',v_n,v_ts));

  v_j := public.ob_eng_edit_routine(v_rb, p_reaction_type := 'linkedin_hug', p_dry_run := false);
  insert into _eng7_res values ('26 reacao invalida vira motivo legivel, nao 23514',
    (v_j->>'ok')='false' and (v_j->>'motivo')='reacao_invalida'
    and jsonb_array_length(v_j->'aceitas')=6, v_j->>'motivo');

  -- o CHECK e composto: mexer so num dos tetos pode quebrar o par
  v_j := public.ob_eng_edit_routine(v_rb, p_max_per_lead_per_day := 9, p_dry_run := false);
  insert into _eng7_res values ('27 teto por dia acima do teto total e recusado (CHECK composto)',
    (v_j->>'ok')='false' and (v_j->>'motivo')='teto_invalido', v_j->>'motivo');

  v_j := public.ob_eng_edit_routine(v_rb, p_duration_days := 10, p_dry_run := false);
  insert into _eng7_res values ('28 editar sem mudar nada devolve sem_mudanca',
    (v_j->>'sem_mudanca')='true', v_j->>'sem_mudanca');

  -- O RAMO IMPORTANTE: ligar a triagem no meio da rotina. Sem apagar o veredito
  -- que nasceu com ela desligada, esses posts nunca mais seriam reavaliados nem
  -- virariam candidato — a familia de bug dos contratos #25 e #28.
  v_j := public.ob_eng_edit_routine(v_rb, p_screen_enabled := true, p_dry_run := false);
  select count(*) into v_n from public.ob_eng_post_candidates
   where routine_id=v_rb and screen_source is null and screen_safe is null and screened_at is null;
  insert into _eng7_res values ('29 ligar a triagem devolve ao LLM o que passou sem barreira',
    v_n=2 and (v_j->'efeitos'->>'candidatos_para_retriagem')::int=2, v_n::text);

  select count(*) into v_n from public.ob_eng_post_candidates
   where routine_id=v_rb and screen_source='llm' and screen_safe=true;
  insert into _eng7_res values ('30 ligar a triagem NAO apaga veredito que o LLM deu', v_n=1, v_n::text);

  v_j := public.ob_eng_edit_routine(v_rb, p_screen_enabled := false, p_dry_run := true);
  select count(*) into v_n from jsonb_array_elements_text(v_j->'avisos') a
   where a = 'triagem_desligada_sem_barreira';
  insert into _eng7_res values ('31 desligar a triagem avisa que a unica barreira sai', v_n=1, v_n::text);

  select count(*) into v_n from public.ob_eng_actions where routine_id=v_rb;
  insert into _eng7_res values ('32 editar NAO toca no ledger', v_n=0, v_n::text);

  v_j := public.ob_eng_edit_routine(v_rb, p_max_per_lead := 2, p_dry_run := true);
  insert into _eng7_res values ('33 baixar o teto projeta os alvos que serao exauridos',
    (v_j->'efeitos'->>'alvos_que_serao_exauridos')::int=1,
    v_j->'efeitos'->>'alvos_que_serao_exauridos');

  select count(*) into v_n from public.ob_alert_log where alert_key='eng_lifecycle:edited:'||v_rb::text;
  insert into _eng7_res values ('34 edicao real grava evento de auditoria', v_n>=1, v_n::text);

  -- =================== BLOCO 4 — ob_eng_edit_accounts ======================
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at)
  values ('_eng7_RC','paused','_eng7open',7,now()) returning id into v_rc;
  insert into public.ob_eng_accounts (routine_id,unipile_account_id) values (v_rc,c_a),(v_rc,c_b);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values
    (v_rc,lc1,c_a),(v_rc,lc2,c_a),(v_rc,lc3,c_b),(v_rc,lc4,c_b);

  v_j := public.ob_eng_edit_accounts(v_rc, p_add := array['_eng7_naoexiste'], p_dry_run := true);
  insert into _eng7_res values ('35 conta inexistente e recusada com motivo',
    (v_j->>'ok')='false' and (v_j->>'motivo')='conta_inexistente', v_j->>'motivo');

  v_j := public.ob_eng_edit_accounts(v_rc, p_add := array[c_c], p_remove := array[c_c], p_dry_run := true);
  insert into _eng7_res values ('36 a mesma conta em add e remove e recusada',
    (v_j->>'ok')='false' and (v_j->>'motivo')='conta_em_add_e_remove', v_j->>'motivo');

  v_j := public.ob_eng_edit_accounts(v_rc, p_add := array[c_c], p_dry_run := true);
  select count(*) into v_n from public.ob_eng_accounts where routine_id=v_rc;
  insert into _eng7_res values ('37 edit_accounts dry-run nao escreve',
    v_n=2 and (v_j->>'adicionadas')::int=1, format('%s/%s',v_n,v_j->>'adicionadas'));

  -- contrato #38: o numero do dry-run e o que o usuario confirma
  v_j2 := public.ob_eng_edit_accounts(v_rc, p_add := array[c_c], p_dry_run := false);
  insert into _eng7_res values ('38 dry-run e real contam a MESMA coisa (contrato #38)',
    (v_j->>'adicionadas') = (v_j2->>'adicionadas'), v_j2->>'adicionadas');

  v_j := public.ob_eng_edit_accounts(v_rc, p_add := array[c_c], p_dry_run := false);
  insert into _eng7_res values ('39 readicionar conta que ja esta na rotina conta zero',
    (v_j->>'adicionadas')::int=0, v_j->>'adicionadas');

  select count(*) into v_n from public.ob_eng_targets where routine_id=v_rc and assigned_account_id=c_a;
  insert into _eng7_res values ('40 adicionar conta NAO remaneja lead nenhum (RF-06)', v_n=2, v_n::text);

  v_j := public.ob_eng_edit_accounts(v_rc, p_remove := array[c_a], p_dry_run := false);
  select count(*) into v_n from public.ob_eng_accounts where routine_id=v_rc and unipile_account_id=c_a and not is_active;
  select count(*) into v_n2 from public.ob_eng_accounts where routine_id=v_rc;
  insert into _eng7_res values ('41 remover conta e mudanca de status, nunca DELETE (contrato #2)',
    v_n=1 and v_n2=3, format('%s/%s',v_n,v_n2));

  select count(*) into v_n from public.ob_eng_targets where routine_id=v_rc and assigned_account_id=c_a;
  select count(*) into v_n2 from public.ob_eng_targets where routine_id=v_rc;
  insert into _eng7_res values ('42 remover conta redistribui os leads, sem perder nem duplicar',
    v_n=0 and v_n2=4, format('orfaos=%s total=%s',v_n,v_n2));

  v_j := public.ob_eng_edit_accounts(v_rc, p_remove := array[c_b,c_c], p_dry_run := true);
  insert into _eng7_res values ('43 tirar a ultima conta com alvo ativo e recusado',
    (v_j->>'ok')='false' and (v_j->>'motivo')='sem_conta_restante', v_j->>'motivo');

  select count(*) into v_n from public.ob_eng_accounts where routine_id=v_rc and unipile_account_id=c_b and is_active;
  insert into _eng7_res values ('44 a recusa nao deixou efeito colateral', v_n=1, v_n::text);

  -- ===================== BLOCO 5 — ob_eng_edit_leads =======================
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at,max_per_lead,max_per_lead_per_day)
  values ('_eng7_RD','paused','_eng7open',7,now(),2,1) returning id into v_rd;
  insert into public.ob_eng_accounts (routine_id,unipile_account_id) values (v_rd,c_a);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id,status,reactions_done) values
    (v_rd,ld1,c_a,'active',0),(v_rd,ld2,c_a,'skipped',0),
    (v_rd,ld3,c_a,'no_profile',0),(v_rd,ld4,c_a,'active',2);
  insert into public.ob_eng_actions (routine_id,target_id,lead_id,unipile_account_id,post_id,post_url,reaction_type,status,reacted_at)
  select v_rd, t.id, ld1, c_a, 'urn:li:activity:eng7d1','https://li.invalid/d1','linkedin_like','reacted',now()
    from public.ob_eng_targets t where t.routine_id=v_rd and t.lead_id=ld1;

  v_j := public.ob_eng_edit_leads(v_rd, p_remove := array[ld1], p_dry_run := true);
  select status into v_txt from public.ob_eng_targets where routine_id=v_rd and lead_id=ld1;
  insert into _eng7_res values ('45 edit_leads dry-run nao escreve',
    v_txt='active' and (v_j->>'removidos')::int=1, format('%s/%s',v_txt,v_j->>'removidos'));

  insert into _eng7_res values ('46 remover lead diz quantas reacoes dele ficam no ar',
    (v_j->>'reacoes_dos_removidos_no_ar')::int=1, v_j->>'reacoes_dos_removidos_no_ar');

  v_j := public.ob_eng_edit_leads(v_rd, p_remove := array[ld1,ld4], p_dry_run := false);
  select count(*) into v_n from public.ob_eng_targets where routine_id=v_rd and status='stopped';
  insert into _eng7_res values ('47 remover lead marca stopped (o gesto do usuario, nao skipped)',
    v_n=2, v_n::text);

  select count(*) into v_n from public.ob_eng_actions where routine_id=v_rd;
  insert into _eng7_res values ('48 remover lead NAO toca no ledger', v_n=1, v_n::text);

  -- contrato #42: o load_targets nao ressuscita; so o pedido EXPLICITO ressuscita
  v_j := public.ob_eng_edit_leads(v_rd, p_add := array[ld1], p_dry_run := false);
  select status into v_txt from public.ob_eng_targets where routine_id=v_rd and lead_id=ld1;
  insert into _eng7_res values ('49 adicionar de volta RESSUSCITA o alvo que o usuario parou',
    v_txt='active' and (v_j->>'reativados')::int=1, v_txt);

  v_j := public.ob_eng_edit_leads(v_rd, p_add := array[ld4], p_dry_run := false);
  select status into v_txt from public.ob_eng_targets where routine_id=v_rd and lead_id=ld4;
  insert into _eng7_res values ('50 alvo que ja bateu o teto volta como exhausted, nao active',
    v_txt='exhausted', v_txt);

  -- a assimetria deliberada: o RF-09 e incondicional e nao tem rota de "ignorar"
  v_j := public.ob_eng_edit_leads(v_rd, p_add := array[ld2,ld3], p_dry_run := false);
  select status into v_txt from public.ob_eng_targets where routine_id=v_rd and lead_id=ld2;
  insert into _eng7_res values ('51 adicionar NAO ressuscita alvo suprimido pelo RF-09',
    v_txt='skipped' and (v_j->>'reativados')::int=0, v_txt);

  select status into v_txt from public.ob_eng_targets where routine_id=v_rd and lead_id=ld3;
  insert into _eng7_res values ('52 adicionar NAO ressuscita alvo sem perfil', v_txt='no_profile', v_txt);

  select count(*) into v_n from jsonb_array_elements(v_j->'nao_reativados') x
   where (x->>'motivo') in ('suprimido_rf09','perfil_nao_encontrado');
  insert into _eng7_res values ('53 os nao reativados voltam com motivo legivel', v_n=2, v_n::text);

  v_j := public.ob_eng_edit_leads(v_rd, p_add := array[ld5], p_dry_run := false);
  select count(*) into v_n from public.ob_eng_targets where routine_id=v_rd and lead_id=ld5;
  insert into _eng7_res values ('54 adicionar lead novo cria alvo pela carga da 5.0',
    v_n=1 and (v_j->'carga'->>'criados')::int=1, format('%s/%s',v_n,v_j->'carga'->>'criados'));

  v_j := public.ob_eng_edit_leads(v_rd, p_add := array[ld5], p_remove := array[ld5], p_dry_run := true);
  insert into _eng7_res values ('55 o mesmo lead em add e remove e recusado',
    (v_j->>'ok')='false' and (v_j->>'motivo')='lead_em_add_e_remove', v_j->>'motivo');

  -- ====================== BLOCO 6 — ob_eng_status ==========================
  v_j := public.ob_eng_status(v_ra);
  insert into _eng7_res values ('56 status devolve os QUATRO blocos do RF-14',
    (v_j->'progresso') is not null and (v_j->'volume') is not null
    and (v_j->'detalhe_por_lead') is not null and (v_j->'saude') is not null, 'ok');

  -- O criterio de sucesso da 7.0: para N reacoes, N URLs. E o que substitui o RF-11.
  select sum(jsonb_array_length(d->'publicacoes'))::int into v_n
    from jsonb_array_elements(v_j->'detalhe_por_lead') d;
  insert into _eng7_res values ('57 NENHUMA reacao do ledger fica de fora da lista de remocao',
    v_n=3 and (v_j->'remocao_manual'->>'total_no_ar')::int=3, v_n::text);

  insert into _eng7_res values ('58 o detalhe e AGRUPADO por lead (2 leads, 3 reacoes)',
    jsonb_array_length(v_j->'detalhe_por_lead')=2, jsonb_array_length(v_j->'detalhe_por_lead')::text);

  -- descurtir a mao so funciona pela conta que curtiu — por isso ela vai junto
  select count(*) into v_n from jsonb_array_elements(v_j->'detalhe_por_lead') d,
       jsonb_array_elements(d->'publicacoes') p
   where (p->>'post_url') is null or (p->>'reagiu_em') is null or (p->>'conta') is null;
  insert into _eng7_res values ('59 toda publicacao tem post_url, quando e a conta que reagiu',
    v_n=0, v_n::text);

  insert into _eng7_res values ('60 alvo sem reacao NAO entra no detalhe (3 alvos, 2 listados)',
    (v_j->'progresso'->>'alvos_total')::int=3 and (v_j->'progresso'->>'leads_sem_reacao')::int=1,
    v_j->'progresso'->>'leads_sem_reacao');

  v_j2 := public.ob_eng_status(v_ra, p_lead_id := la1);
  insert into _eng7_res values ('61 p_lead_id filtra um lead so (a resposta ao pedido de desfazer)',
    jsonb_array_length(v_j2->'detalhe_por_lead')=1, jsonb_array_length(v_j2->'detalhe_por_lead')::text);

  -- cortar em silencio viraria lista de remocao incompleta, e o que sobrar fica
  -- publico para sempre
  v_j2 := public.ob_eng_status(v_ra, p_lead_limit := 1);
  insert into _eng7_res values ('62 com limite a lista trunca e AVISA que truncou',
    jsonb_array_length(v_j2->'detalhe_por_lead')=1 and (v_j2->>'detalhe_truncado')='true',
    v_j2->>'detalhe_truncado');

  insert into _eng7_res values ('63 sem limite a lista e completa e detalhe_truncado e false',
    (v_j->>'detalhe_truncado')='false', v_j->>'detalhe_truncado');

  -- =============== BLOCO 7 — integracao com o tick da 6.0 =================
  -- "Parar bloqueia acoes do proximo tick" (RF-10) so e demonstravel rodando o
  -- tick: as outras asercoes provam que o stop muda o estado, nao que o motor
  -- obedece. Contrato #58 diz que todo sweep e escopado em rotina 'active' — aqui
  -- e onde isso deixa de ser promessa de comentario.
  --
  -- Fica no dry-run de proposito: o que se afere e a DECISAO do tick, e o contrato
  -- #50 lembra que o ledger nao e saida dele (quem escreve e a edge). Mesmo em modo
  -- real nada sairia, porque net.http_post e transacional (#51) e o placar da
  -- rollback — mas depender disso seria construir em cima da rede de seguranca.
  perform public.ob_eng_activate(v_ra, false);
  update public.ob_eng_targets set locked_at = null, next_poll_at = now() where routine_id = v_ra;
  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng7_res values ('64 com a rotina ATIVA o tick enxerga os alvos dela',
    (v_j->>'scan_fired')::int > 0, v_j->>'scan_fired');

  perform public.ob_eng_stop(v_ra, false, 'pausar');
  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng7_res values ('65 depois de PARAR o tick nao dispara mais nada (RF-10)',
    (v_j->>'scan_fired')::int = 0 and (v_j->>'react_fired')::int = 0,
    format('scan=%s react=%s', v_j->>'scan_fired', v_j->>'react_fired'));

  -- ========== BLOCO 8 — as regressoes que o review da 7.0 encontrou =========
  -- Cada asercao aqui existe porque um teste que FALTAVA deixou um bug passar. A
  -- 59 ("toda publicacao tem post_url") era o caso mais caro: ela rodava sobre um
  -- fixture que a propria suite inseria COM url, entao provava que o
  -- jsonb_build_object cita a coluna — nao que o motor a preenche. O tick nao
  -- preenchia. Falso verde no criterio que substitui o RF-11 inteiro.

  -- C1: reacao gravada SEM post_url (como o tick gravava antes do fix) tem de sair
  -- da lista com um endereco utilizavel mesmo assim.
  insert into public.ob_eng_actions (routine_id,target_id,lead_id,unipile_account_id,post_id,post_url,reaction_type,status,reacted_at)
  values (v_ra,ta3,la3,c_b,'urn:li:activity:eng7a5',null,'linkedin_like','reacted',now());
  v_j := public.ob_eng_status(v_ra);
  select p->>'post_url' into v_txt
    from jsonb_array_elements(v_j->'detalhe_por_lead') d,
         jsonb_array_elements(d->'publicacoes') p
   where p->>'post_id' = 'urn:li:activity:eng7a5';
  insert into _eng7_res values ('66 reacao sem post_url sai com endereco DERIVADO do post_id',
    v_txt = 'https://www.linkedin.com/feed/update/urn:li:activity:eng7a5/', coalesce(v_txt,'null'));

  insert into _eng7_res values ('67 sem_url_no_ledger denuncia que o endereco foi derivado',
    (v_j->'remocao_manual'->>'sem_url_no_ledger')::int = 1,
    v_j->'remocao_manual'->>'sem_url_no_ledger');

  v_j2 := public.ob_eng_status(v_ra, p_lead_id := la1, p_lead_limit := 5);
  insert into _eng7_res values ('68 p_lead_id + limite nao acusa truncamento falso',
    (v_j2->>'detalhe_truncado')='false', v_j2->>'detalhe_truncado');

  -- o par do contrato #11/#73: um numero vem do ledger (reescrito no retry), o
  -- outro do log append-only. Os dois tem de aparecer, com nomes distintos.
  insert into _eng7_res values ('69 falhas_24h vem do log append-only, ao lado do numero do ledger',
    (v_j->'saude'->>'falhas_24h')::int = 1
    and (v_j->'saude'->>'reacoes_com_falha_agora')::int = 1,
    format('24h=%s agora=%s', v_j->'saude'->>'falhas_24h', v_j->'saude'->>'reacoes_com_falha_agora'));

  select count(*) into v_n from jsonb_array_elements(v_j->'saude'->'ultimas_falhas') x
   where x->>'motivo' like '%post_not_found%';
  insert into _eng7_res values ('70 ultimas_falhas mostra a classe de erro que a edge gravou', v_n=1, v_n::text);

  update public.ob_eng_targets set error_reason='no_posts' where id=ta2;
  v_j2 := public.ob_eng_status(v_ra);
  select count(*) into v_n from jsonb_array_elements(v_j2->'saude'->'sentinelas') x
   where x->>'motivo'='no_posts' and (x->>'leads')::int=1;
  insert into _eng7_res values ('71 sentinelas agrupa o error_reason dos alvos (RF-15)', v_n=1, v_n::text);
  update public.ob_eng_targets set error_reason=null where id=ta2;

  -- m4 + contrato #61 virado em sintoma visivel
  update public.li_senders set active=false, read_tokens=null where unipile_account_id=c_b;
  v_j2 := public.ob_eng_status(v_ra);
  select x into v_conta from jsonb_array_elements(v_j2->'saude'->'contas') x where x->>'account'=c_b;
  insert into _eng7_res values ('72 conta desconectada: janela aberta, mas NAO pode agir agora',
    (v_conta->>'janela_horaria_aberta')='true' and (v_conta->>'pode_agir_agora')='false',
    format('janela=%s pode=%s', v_conta->>'janela_horaria_aberta', v_conta->>'pode_agir_agora'));
  insert into _eng7_res values ('73 sem_balde_de_leitura acusa sender que nunca vai varrer (#61)',
    (v_conta->>'sem_balde_de_leitura')='true', v_conta->>'sem_balde_de_leitura');
  update public.li_senders set active=true, read_tokens=20 where unipile_account_id=c_b;

  -- M1: a PORTA DOS FUNDOS do RF-09. A porta da frente (51/52) sempre funcionou;
  -- remover-e-adicionar e que lavava a supressao.
  update public.ob_eng_targets set error_reason='err:opt_out'
   where routine_id=v_rd and lead_id=ld2;
  v_j := public.ob_eng_edit_leads(v_rd, p_remove := array[ld2], p_dry_run := false);
  select status into v_txt from public.ob_eng_targets where routine_id=v_rd and lead_id=ld2;
  insert into _eng7_res values ('74 remover NAO converte alvo suprimido em stopped', v_txt='skipped', v_txt);

  select count(*) into v_n from jsonb_array_elements(v_j->'nao_removidos') x
   where x->>'motivo'='suprimido_rf09' and x->>'error_reason'='err:opt_out';
  insert into _eng7_res values ('75 nao_removidos preserva motivo e error_reason', v_n=1, v_n::text);

  v_j := public.ob_eng_edit_leads(v_rd, p_add := array[ld2], p_dry_run := false);
  select status into v_txt from public.ob_eng_targets where routine_id=v_rd and lead_id=ld2;
  insert into _eng7_res values ('76 remover->adicionar NAO lava a supressao do RF-09',
    v_txt='skipped' and (v_j->>'reativados')::int=0, v_txt);

  -- m2: aplicou dizia true no real mesmo sem mudanca nenhuma
  v_j := public.ob_eng_edit_leads(v_rd, p_add := array[ld1], p_dry_run := false);
  insert into _eng7_res values ('77 aplicou e false quando a edicao nao mudou nada',
    (v_j->>'aplicou')='false', v_j->>'aplicou');

  -- M2: era a unica das tres edicoes sem rastro, e a de maior efeito colateral
  select count(*) into v_n from public.ob_alert_log where alert_key='eng_lifecycle:edited:'||v_rc::text;
  insert into _eng7_res values ('78 editar contas grava evento de ciclo de vida (contrato #74)',
    v_n>=1, v_n::text);

  -- M3: rotina encerrada nao redistribui (contrato #40), entao remover a conta
  -- deixaria o alvo apontando para fora da rotina — e nem o tick nem a edge
  -- conferem ob_eng_accounts.is_active.
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at)
  values ('_eng7_RH','completed','_eng7open',7,now()-interval '10 days') returning id into v_rh;
  insert into public.ob_eng_accounts (routine_id,unipile_account_id) values (v_rh,c_a),(v_rh,c_b);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_rh,lg1,c_a);
  v_j := public.ob_eng_edit_accounts(v_rh, p_remove := array[c_a], p_dry_run := false);
  insert into _eng7_res values ('79 remover conta de rotina encerrada com orfaos e recusado',
    (v_j->>'ok')='false' and (v_j->>'motivo')='rotina_encerrada_com_orfaos', v_j->>'motivo');
  select count(*) into v_n from public.ob_eng_targets where routine_id=v_rh and assigned_account_id=c_a;
  insert into _eng7_res values ('80 a recusa deixou o alvo intacto na conta original', v_n=1, v_n::text);

  -- ======= BLOCO 9 — ob_eng_create_routine (RF-01, o item do review) =======
  -- A rotina NASCE pausada e inerte: e a disciplina "build paused, activate last"
  -- do CLAUDE.md virada em codigo. Nao ha parametro para criar ativa.
  select count(*) into v_n from public.ob_eng_routines where name = '_eng7_RN';
  v_j := public.ob_eng_create_routine(p_name := '_eng7_RN', p_market := '_eng7open',
           p_accounts := array[c_a, c_b], p_duration_days := 5, p_dry_run := true);
  select count(*) into v_n2 from public.ob_eng_routines where name = '_eng7_RN';
  insert into _eng7_res values ('81 create dry-run nao escreve',
    (v_j->>'ok')='true' and v_n2 = v_n and (v_j->>'routine_id') is null,
    format('%s->%s', v_n, v_n2));

  v_j := public.ob_eng_create_routine(p_name := '_eng7_RN', p_market := '_eng7open',
           p_accounts := array[c_a, c_b], p_duration_days := 5, p_dry_run := false);
  v_rn := (v_j->>'routine_id')::uuid;
  select status into v_txt from public.ob_eng_routines where id = v_rn;
  insert into _eng7_res values ('82 a rotina nasce PAUSED, sempre (nunca active)',
    v_txt='paused' and (v_j->>'routine_status')='paused', v_txt);

  select starts_at, ends_at into v_ts, v_ts2 from public.ob_eng_routines where id = v_rn;
  insert into _eng7_res values ('83 starts_at e ends_at nascem nulos (quem carimba e o activate)',
    v_ts is null and v_ts2 is null, format('%s/%s', v_ts, v_ts2));

  select count(*) into v_n from public.ob_eng_accounts where routine_id = v_rn and is_active;
  insert into _eng7_res values ('84 as contas escolhidas entram na rotina', v_n = 2, v_n::text);

  -- a skill resolve rotina por NOME: dois objetos vivos com o mesmo nome fazem o
  -- relatorio falar da rotina errada
  v_j := public.ob_eng_create_routine(p_name := '_eng7_RN', p_market := '_eng7open',
           p_accounts := array[c_a], p_dry_run := true);
  insert into _eng7_res values ('85 nome duplicado de rotina VIVA e recusado',
    (v_j->>'ok')='false' and (v_j->>'motivo')='nome_duplicado', v_j->>'motivo');

  -- ...mas nome de rotina ENCERRADA e reutilizavel (a RH do bloco 8 e completed)
  v_j := public.ob_eng_create_routine(p_name := '_eng7_RH', p_market := '_eng7open',
           p_accounts := array[c_a], p_dry_run := false);
  v_rn2 := (v_j->>'routine_id')::uuid;
  insert into _eng7_res values ('86 nome de rotina ENCERRADA pode ser reusado',
    (v_j->>'ok')='true' and v_rn2 is not null, v_j->>'motivo');

  v_j := public.ob_eng_create_routine(p_name := '_eng7_semconta', p_market := '_eng7open',
           p_accounts := array[]::text[], p_dry_run := true);
  insert into _eng7_res values ('87 rotina sem conta e recusada (nao daria para ativar)',
    (v_j->>'ok')='false' and (v_j->>'motivo')='sem_conta', v_j->>'motivo');

  v_j := public.ob_eng_create_routine(p_name := '_eng7_x1', p_market := '_eng7open',
           p_accounts := array[c_a], p_reaction_type := 'linkedin_hug', p_dry_run := true);
  insert into _eng7_res values ('88 reacao invalida vira motivo legivel, nao 23514',
    (v_j->>'ok')='false' and (v_j->>'motivo')='reacao_invalida', v_j->>'motivo');

  v_j := public.ob_eng_create_routine(p_name := '_eng7_x2', p_market := '_eng7open',
           p_accounts := array[c_a], p_max_per_lead := 1, p_max_per_lead_per_day := 5,
           p_dry_run := true);
  insert into _eng7_res values ('89 teto por dia acima do total vira motivo legivel',
    (v_j->>'ok')='false' and (v_j->>'motivo')='teto_invalido', v_j->>'motivo');

  v_j := public.ob_eng_create_routine(p_name := '_eng7_x3', p_market := '_eng7_nao_existe',
           p_accounts := array[c_a], p_dry_run := true);
  insert into _eng7_res values ('90 mercado sem janela vira motivo legivel, nao 23503',
    (v_j->>'ok')='false' and (v_j->>'motivo')='mercado_invalido', v_j->>'motivo');

  v_j := public.ob_eng_create_routine(p_name := '_eng7_x4', p_market := '_eng7open',
           p_accounts := array['_eng7_naoexiste'], p_dry_run := true);
  insert into _eng7_res values ('91 conta inexistente vira motivo legivel',
    (v_j->>'ok')='false' and (v_j->>'motivo')='conta_inexistente', v_j->>'motivo');

  v_j := public.ob_eng_create_routine(p_name := '_eng7_x5', p_market := '_eng7open',
           p_accounts := array[c_a], p_source_campaign_id := gen_random_uuid(), p_dry_run := true);
  insert into _eng7_res values ('92 campanha de origem inexistente e recusada',
    (v_j->>'ok')='false' and (v_j->>'motivo')='campanha_inexistente', v_j->>'motivo');

  -- O fluxo que a 9.0 vai percorrer, ponta a ponta: criar -> carregar -> ativar.
  -- E aqui que se ve que as tres RPCs se encaixam de verdade.
  v_j  := public.ob_eng_load_targets(v_rn, array[ld5], false);
  v_j2 := public.ob_eng_activate(v_rn, false);
  select status, starts_at into v_txt, v_ts from public.ob_eng_routines where id = v_rn;
  insert into _eng7_res values ('93 fluxo da 9.0 fecha: criar -> carregar -> ativar',
    (v_j->>'criados')::int = 1 and (v_j2->>'ok')='true' and v_txt='active' and v_ts is not null,
    format('criados=%s ativou=%s status=%s', v_j->>'criados', v_j2->>'ok', v_txt));
  perform public.ob_eng_stop(v_rn, false, 'pausar');

  -- ===== BLOCO 10 — BUG-06: rotina PAUSADA com todos no teto (QA 2026-09-11) =====
  -- O caminho que nao existia: subir o teto por lead numa rotina parada e religar.
  -- Quem devolvia exhausted a active era so o tick, que so varre rotina ACTIVE, e a
  -- ativacao contava so active - entao a recusa sem_alvo fechava o circulo.
  insert into public.ob_leads (id, first_name, last_name, email, company, linkedin_url, created_at)
  select x.id, x.fn, 'Eng7', x.id::text || '@eng7.invalid', 'ENG7 Corp',
         'https://www.linkedin.com/in/eng7-' || x.id::text, now() - interval '10 hours'
    from (values (lx1,'Olga'),(lx2,'Paulo')) x(id, fn);
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at,max_per_lead,max_per_lead_per_day)
  values ('_eng7_RX','paused','_eng7open',7,now()-interval '2 days',1,1) returning id into v_rx;
  insert into public.ob_eng_accounts (routine_id,unipile_account_id) values (v_rx,c_a);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id,status,reactions_done)
  values (v_rx,lx1,c_a,'exhausted',1),(v_rx,lx2,c_a,'exhausted',1);

  v_j := public.ob_eng_activate(v_rx, true);
  insert into _eng7_res values ('94 todos no teto: sem_alvo diz que e teto, nao falta de carga',
    (v_j->>'ok')='false' and (v_j->>'motivo')='sem_alvo' and (v_j->>'alvos_no_teto')::int=2,
    format('%s/%s/%s', v_j->>'ok', v_j->>'motivo', v_j->>'alvos_no_teto'));

  v_j := public.ob_eng_edit_routine(v_rx, p_max_per_lead := 3, p_dry_run := false);
  select count(*) into v_n from jsonb_array_elements_text(v_j->'avisos') a
   where a = 'alvos_voltam_quando_religar';
  insert into _eng7_res values ('95 subir o teto numa rotina parada avisa que voltam ao religar',
    (v_j->'efeitos'->>'alvos_que_voltam_a_ativos')::int=2 and v_n=1,
    format('voltam=%s aviso=%s', v_j->'efeitos'->>'alvos_que_voltam_a_ativos', v_n));

  v_j := public.ob_eng_activate(v_rx, true);
  select count(*) into v_n from public.ob_eng_targets where routine_id=v_rx and status='exhausted';
  insert into _eng7_res values ('96 dry-run da ativacao conta quem volta, e nao escreve',
    (v_j->>'ok')='true' and (v_j->'resumo'->>'alvos_ativos')::int=2 and v_n=2,
    format('ok=%s alvos=%s exhausted=%s', v_j->>'ok', v_j->'resumo'->>'alvos_ativos', v_n));

  v_j := public.ob_eng_activate(v_rx, false);
  select count(*) into v_n from public.ob_eng_targets where routine_id=v_rx and status='active';
  select status into v_txt from public.ob_eng_routines where id=v_rx;
  insert into _eng7_res values ('97 religar devolve as pessoas a active (o BUG-06 fechado)',
    (v_j->>'ok')='true' and v_txt='active' and v_n=2,
    format('ok=%s status=%s active=%s', v_j->>'ok', v_txt, v_n));
  perform public.ob_eng_stop(v_rx, false, 'pausar');

  -- a regra tem UM dono (licao do #53): as tres funcoes chamam a mesma, e nenhuma
  -- guarda uma copia do predicado de ressurreicao.
  select count(*) filter (where p.prosrc like '%ob_eng_targets_cap_sweep%'),
         count(*) filter (where p.prosrc ~ 'status\s*=\s*''exhausted''\s+and\s+t\.reactions_done')
    into v_n, v_n2
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and p.proname in ('ob_eng_tick','ob_eng_activate','ob_eng_edit_routine');
  insert into _eng7_res values ('98 o teto por lead vive numa funcao so (tick, ativacao e edicao)',
    v_n=3 and v_n2=0, format('chamam=%s copias=%s', v_n, v_n2));

  -- ============================ LIMPEZA ===================================
  v_todas := array[v_ra,v_rb,v_rc,v_rd,v_re,v_rf,v_rg,v_rh,v_rn,v_rn2,v_rx];
  delete from public.ob_eng_events          where routine_id = any (v_todas);
  delete from public.ob_eng_actions         where routine_id = any (v_todas);
  delete from public.ob_eng_post_candidates where routine_id = any (v_todas);
  delete from public.ob_eng_targets         where routine_id = any (v_todas);
  delete from public.ob_eng_accounts        where routine_id = any (v_todas);
  delete from public.ob_eng_routines        where id         = any (v_todas);
  -- RECORTADO POR ROTINA: um `like 'eng_lifecycle:%'` solto apagaria o evento de
  -- encerramento que o ob_eng_tick grava em producao (contrato #49).
  delete from public.ob_alert_log
   where alert_key like 'eng_lifecycle:%'
     and split_part(alert_key, ':', 3) = any (array(select x::text from unnest(v_todas) x));
  delete from public.ob_leads               where email like '%@eng7.invalid';
  delete from public.li_senders             where unipile_account_id like '\_eng7\_%';
  delete from public.li_market_config       where market = '_eng7open';

  -- ===================== PLACAR, com guarda (contrato #48) =================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _eng7_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass+v_fail, c_total, v_pass;
  end if;

  select count(*) into v_n  from public.li_senders where unipile_account_id like '\_eng7\_%';
  select count(*) into v_n2 from public.ob_eng_routines where name like '\_eng7\_%';
  if v_n <> 0 or v_n2 <> 0 then raise exception 'RESIDUO: senders=% rotinas=%', v_n, v_n2; end if;
  select count(*) into v_n from public.ob_alert_log
   where alert_key like 'eng_lifecycle:%'
     and split_part(alert_key, ':', 3) = any (array(select x::text from unnest(v_todas) x));
  if v_n <> 0 then raise exception 'RESIDUO em ob_alert_log: % linha(s)', v_n; end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n') into v_msgs from _eng7_res where not ok;
  raise exception E'PLACAR 7.0 (RPCs de operacao): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
