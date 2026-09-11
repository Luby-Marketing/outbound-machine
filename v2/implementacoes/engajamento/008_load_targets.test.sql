-- =============================================================================
-- 008_load_targets.test.sql - testes da tarefa 5.0 (ob_eng_load_targets)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- >>> ESTA SUITE TERMINA SEMPRE COM UM ERRO DE PROPOSITO.
-- A ultima linha e um `raise exception` com o placar. Nao e falha: e o unico jeito
-- de o `execute_sql` (MCP) MOSTRAR o resultado - `raise notice` nao volta por ali.
-- Se voce nao viu o numero, voce nao rodou a suite. E como o `raise` aborta a
-- transacao inteira, NADA do que este bloco escreve fica gravado.
--
-- >>> O PLACAR TEM GUARDA DE CONTAGEM. Ver o numero nao prova que a suite rodou
-- inteira: o denominador sai do que rodou, entao uma suite abortada no meio
-- imprimiria "30/30 PASS" e pareceria verde. Por isso o bloco final exige
-- EXATAMENTE C_TOTAL asercoes antes de aceitar o placar.
--
-- >>> ESTA SUITE MEXE (E DEVOLVE) EM DUAS COLUNAS DE PRODUCAO DO li_senders:
-- `daily_react_cap` (bloco 7, para provar que o rodizio e PONDERADO - com todas
-- as contas em 80, ponderado e nao-ponderado dao o mesmo resultado) e `active`
-- (bloco 8, para provar a assimetria do contrato #36). O cap so e ABAIXADO, nunca
-- subido (CLAUDE.md); os dois sao restaurados explicitamente, as asercoes 71-72
-- conferem que voltaram, e o rollback do `raise` final e a segunda rede.
--
-- >>> AS CONTAS DO TESTE SAO ESCOLHIDAS OCIOSAS. Desde a v4 o rodizio pondera
-- pela carga GLOBAL da conta (contrato #43), entao uma conta que ja tenha alvo de
-- outra rotina mudaria o resultado esperado. A suite exige 6 contas ativas com
-- ZERO alvo ativo - e a mesma licao do "used_today e global por conta" da 2.0,
-- um nivel acima.
--
-- Cenario sintetico auto-limpante: 20 leads + 7 rotinas + 2 campanhas, apagados
-- no fim. Nenhuma linha real de ob_leads/block_company/ob_suppression e alterada.
--
-- Armadilhas herdadas das suites 2.0/3.0/4.0, todas valendo aqui:
--   - expect_fail exige o SQLSTATE (22023 invalido, 23505 unique, 23514 check).
--   - intervalos em HORAS, nunca em dias (timestamptz + dias e calendar-aware).
--   - created_at dos leads e EXPLICITO: o desempate do dedup por pessoa e
--     (created_at, id), e id e aleatorio - sem carimbar a hora, o teste de
--     duplicata passaria ou falharia por sorteio.
--   - messages_received.id e GENERATED ALWAYS (identity): informa-lo levanta 428C9.
-- =============================================================================
do $suite$
declare
  c_total     constant int := 72;   -- guarda do placar (M7)
  v_l         uuid[] := array(select gen_random_uuid() from generate_series(1,20));
  v_r1        uuid;   -- rotina principal (paused)
  v_r2        uuid;   -- rotina sem conta disponivel
  v_r3        uuid;   -- rotina encerrada
  v_r4        uuid;   -- rotina do teste de ponderacao por cap
  v_r5        uuid;   -- rotina do teste de carga GLOBAL por conta
  v_r6        uuid;   -- rotina do teste de cap = 0
  v_a         text[];                     -- 6 contas ativas e ociosas
  v_cap4      int; v_cap5 int; v_cap5_novo int; v_cap6 int;
  v_camp      uuid; v_seq uuid; v_camp2 uuid; v_seq2 uuid;
  v_enr17     uuid;
  v_bcd_name  text; v_bcd_dom text;
  v_bcn_name  text;
  v_lote      uuid[];
  v_j         jsonb;
  v_n         int; v_n2 int;
  v_map       jsonb;
  v_a2_leads  uuid[];
  v_pass      int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _eng5_res(name text, ok boolean, detail text) on commit drop;
  delete from _eng5_res;

  -- ── Setup ────────────────────────────────────────────────────────────────
  -- Contas ATIVAS e OCIOSAS (zero alvo ativo em qualquer rotina), em ordem de
  -- display_name - que e a ordem do pool e, portanto, a do desempate do rodizio.
  select array_agg(s.unipile_account_id order by s.display_name)
    into v_a
    from (select unipile_account_id, display_name from public.li_senders s2
           where s2.active
             and not exists (select 1 from public.ob_eng_targets t
                              where t.assigned_account_id = s2.unipile_account_id
                                and t.status = 'active')
           order by display_name limit 6) s;
  if coalesce(array_length(v_a,1),0) < 6 then
    raise exception 'a suite precisa de 6 contas ativas e ociosas; achou %', coalesce(array_length(v_a,1),0);
  end if;
  select daily_react_cap into v_cap4 from public.li_senders where unipile_account_id = v_a[4];
  select daily_react_cap into v_cap5 from public.li_senders where unipile_account_id = v_a[5];
  select daily_react_cap into v_cap6 from public.li_senders where unipile_account_id = v_a[6];
  -- razao 4:1 seja qual for o cap de producao, e SEMPRE abaixando (nunca subindo)
  v_cap5_novo := greatest(1, coalesce(v_cap4,80) / 4);
  if v_cap5_novo >= coalesce(v_cap5,80) then
    raise exception 'o teste de ponderacao so pode ABAIXAR cap (a5=% , alvo=%)', v_cap5, v_cap5_novo;
  end if;

  select company_name, domain_norm into v_bcd_name, v_bcd_dom
    from public.block_company
   where blocked and domain_norm is not null order by company_name limit 1;
  select company_name into v_bcn_name
    from public.block_company
   where blocked and public.norm_name(company_name) is not null
     and company_name <> v_bcd_name
   order by company_name limit 1;
  if v_bcd_dom is null or v_bcn_name is null then
    raise exception 'a suite precisa de 2 empresas bloqueadas (1 com dominio, 1 com nome)';
  end if;

  insert into public.ob_leads (id, first_name, last_name, email, linkedin_url, company,
                               do_not_contact, unsubscribed, hard_bounced, created_at) values
   (v_l[1] ,'_eng5','A','_eng5_a@teste.invalid','https://www.linkedin.com/in/_eng5_a','_eng5 Corp',false,false,false, now() - interval '30 hours'),
   (v_l[2] ,'_eng5','B','_eng5_b@teste.invalid','https://www.linkedin.com/in/_eng5_b','_eng5 Corp',false,false,false, now() - interval '29 hours'),
   (v_l[3] ,'_eng5','C','_eng5_c@teste.invalid','https://www.linkedin.com/in/_eng5_c','_eng5 Corp',false,false,false, now() - interval '28 hours'),
   (v_l[4] ,'_eng5','D','_eng5_d@teste.invalid','https://www.linkedin.com/in/_eng5_d','_eng5 Corp',false,false,false, now() - interval '27 hours'),
   (v_l[5] ,'_eng5','E','_eng5_e@'||v_bcd_dom  ,'https://www.linkedin.com/in/_eng5_e','_eng5 Corp',false,false,false, now() - interval '26 hours'),
   (v_l[6] ,'_eng5','F', null                  ,'https://www.linkedin.com/in/_eng5_f', v_bcn_name ,false,false,false, now() - interval '25 hours'),
   (v_l[7] ,'_eng5','G','_eng5_g@teste.invalid','https://www.linkedin.com/in/_eng5_g','_eng5 Corp',true ,false,false, now() - interval '24 hours'),
   (v_l[8] ,'_eng5','H','_eng5_h@teste.invalid','https://www.linkedin.com/in/_eng5_h','_eng5 Corp',false,true ,false, now() - interval '23 hours'),
   (v_l[9] ,'_eng5','I','_eng5_i@teste.invalid','https://www.linkedin.com/in/_eng5_i','_eng5 Corp',false,false,false, now() - interval '22 hours'),
   (v_l[10],'_eng5','J','_eng5_j@teste.invalid','https://www.linkedin.com/in/_eng5_j','_eng5 Corp',false,false,false, now() - interval '21 hours'),
   (v_l[11],'_eng5','K','_eng5_k@teste.invalid', null                                ,'_eng5 Corp',false,false,false, now() - interval '20 hours'),
   (v_l[12],'_eng5','L','_eng5_a@teste.invalid','https://www.linkedin.com/in/_eng5_l','_eng5 Corp',false,false,false, now() - interval '19 hours'),
   (v_l[13],'_eng5','M','_eng5_m@teste.invalid','https://www.linkedin.com/in/_eng5_m','_eng5 Corp',false,false,false, now() - interval '18 hours'),
   (v_l[14],'_eng5','N','_eng5_n@teste.invalid','https://www.linkedin.com/in/_eng5_n','_eng5 Corp',false,false,false, now() - interval '17 hours'),
   (v_l[15],'_eng5','O','_eng5_o@teste.invalid','https://www.linkedin.com/in/_eng5_o','_eng5 Corp',false,false,false, now() - interval '16 hours'),
   -- P/Q/R sao o C1: pediram parada em OUTRA fonte, e os booleanos de ob_leads
   -- estao FALSE. Antes da v4 os tres entravam e levavam curtida irreversivel.
   (v_l[16],'_eng5','P','_eng5_p@teste.invalid','https://www.linkedin.com/in/_eng5_p','_eng5 Corp',false,false,false, now() - interval '15 hours'),
   (v_l[17],'_eng5','Q','_eng5_q@teste.invalid','https://www.linkedin.com/in/_eng5_q','_eng5 Corp',false,false,false, now() - interval '14 hours'),
   (v_l[18],'_eng5','R','_eng5_r@teste.invalid','https://www.linkedin.com/in/_eng5_r','_eng5 Corp',false,false,false, now() - interval '13 hours'),
   -- S/T tem bounce de e-mail e ENTRAM (decisao deliberada): bounce nao e opt-out
   -- de LinkedIn. Saem no contador informativo com_bounce.
   (v_l[19],'_eng5','S','_eng5_s@teste.invalid','https://www.linkedin.com/in/_eng5_s','_eng5 Corp',false,false,true , now() - interval '12 hours'),
   (v_l[20],'_eng5','T','_eng5_t@teste.invalid','https://www.linkedin.com/in/_eng5_t','_eng5 Corp',false,false,false, now() - interval '11 hours');

  -- I respondeu de gente; M so tem auto-reply (ferias) e NAO conta como resposta.
  -- lead_id aqui e TEXT - por isso a RPC casa por b.id::text.
  insert into public.messages_received (reply_key, lead_id, reply_type)
  values ('_eng5_reply_i', v_l[9]::text,  'human'),
         ('_eng5_reply_m', v_l[13]::text, 'auto_reply');

  insert into public.ob_suppression (type, value, reason)
  values ('email', '_eng5_r@teste.invalid', 'unsubscribe'),
         ('email', '_eng5_t@teste.invalid', 'bounce');

  insert into public.ob_campaigns (name, status) values ('_eng5_camp','paused') returning id into v_camp;
  insert into public.ob_sequences (campaign_id, name, version)
       values (v_camp, '_eng5_seq', 'A') returning id into v_seq;
  -- J parou por resposta; N e O sao a origem 'campanha' do bloco 5
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status) values
   (v_l[10], v_camp, v_seq, 'replied'),
   (v_l[14], v_camp, v_seq, 'active'),
   (v_l[15], v_camp, v_seq, 'active');

  -- campanha 2: so para P e Q, para nao sujar a origem 'campanha' do bloco 5
  insert into public.ob_campaigns (name, status) values ('_eng5_camp2','paused') returning id into v_camp2;
  insert into public.ob_sequences (campaign_id, name, version)
       values (v_camp2, '_eng5_seq2', 'A') returning id into v_seq2;
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status)
       values (v_l[16], v_camp2, v_seq2, 'unsubscribed');
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status)
       values (v_l[17], v_camp2, v_seq2, 'active') returning id into v_enr17;
  insert into public.ob_activities (enrollment_id, lead_id, campaign_id, channel, event_type)
       values (v_enr17, v_l[17], v_camp2, 'email', 'enrollment_stopped_unsubscribe');

  insert into public.ob_eng_routines (name, status, duration_days, market, starts_at)
       values ('_eng5_principal','paused',7,'us',now()) returning id into v_r1;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r1, v_a[1]), (v_r1, v_a[2]);

  v_lote := v_l[1:13] || v_l[16:20];

  -- ══ 1) DRY-RUN: classificacao e contadores ═══════════════════════════════
  v_j := public.ob_eng_load_targets(v_r1, v_lote, true);

  insert into _eng5_res values ('01 dry-run ok', (v_j->>'ok')::bool and (v_j->>'dry_run')::bool, v_j->>'motivo');
  insert into _eng5_res values ('02 entrada = 18', (v_j->>'entrada')::int = 18, v_j->>'entrada');
  insert into _eng5_res values ('03 elegiveis = 7', (v_j->>'elegiveis')::int = 7, v_j->>'elegiveis');
  insert into _eng5_res values ('04 bloqueadas = 2', (v_j#>>'{suprimidos,empresa_bloqueada}')::int = 2, v_j#>>'{suprimidos,empresa_bloqueada}');
  insert into _eng5_res values ('05 opt_out = 5 (quatro fontes)', (v_j#>>'{suprimidos,opt_out}')::int = 5, v_j#>>'{suprimidos,opt_out}');
  insert into _eng5_res values ('06 ja_respondeu = 2', (v_j#>>'{suprimidos,ja_respondeu}')::int = 2, v_j#>>'{suprimidos,ja_respondeu}');
  insert into _eng5_res values ('07 sem_linkedin = 1', (v_j#>>'{suprimidos,sem_linkedin}')::int = 1, v_j#>>'{suprimidos,sem_linkedin}');
  insert into _eng5_res values ('08 duplicado_pessoa = 1', (v_j#>>'{suprimidos,duplicado_pessoa}')::int = 1, v_j#>>'{suprimidos,duplicado_pessoa}');
  insert into _eng5_res values ('09 lead_inexistente = 0', (v_j->>'lead_inexistente')::int = 0, v_j->>'lead_inexistente');
  insert into _eng5_res values ('10 com_bounce = 2 e NAO suprime', (v_j->>'com_bounce')::int = 2, v_j->>'com_bounce');
  -- o fechamento de caixa: nenhum lead some nem e contado duas vezes
  insert into _eng5_res values ('11 entrada = elegiveis + ja_no_alvo + suprimidos + inexistentes',
    (v_j->>'entrada')::int = (v_j->>'elegiveis')::int + (v_j->>'ja_no_alvo')::int
                           + (v_j->>'suprimidos_total')::int + (v_j->>'lead_inexistente')::int,
    v_j->>'suprimidos_total');
  insert into _eng5_res values ('12 lead_inexistente NAO entra em suprimidos',
    v_j->'suprimidos'->'lead_inexistente' is null, v_j->>'suprimidos');
  insert into _eng5_res values ('13 dry-run projeta criados = elegiveis',
    (v_j->>'criados')::int = (v_j->>'elegiveis')::int, v_j->>'criados');

  select jsonb_object_agg(e->>'company_name', e) into v_map from jsonb_array_elements(v_j->'empresas_bloqueadas') e;
  insert into _eng5_res values ('14 empresas_bloqueadas tem 2 empresas', jsonb_array_length(v_j->'empresas_bloqueadas') = 2, v_j->>'empresas_bloqueadas');
  insert into _eng5_res values ('15 casamento por DOMINIO', v_map->v_bcd_name->>'match' = 'dominio', v_map->v_bcd_name->>'match');
  insert into _eng5_res values ('16 casamento por NOME', v_map->v_bcn_name->>'match' = 'nome', v_map->v_bcn_name->>'match');
  insert into _eng5_res values ('17 1 pessoa por empresa',
    (v_map->v_bcd_name->>'pessoas')::int = 1 and (v_map->v_bcn_name->>'pessoas')::int = 1, null);

  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r1;
  insert into _eng5_res values ('18 DRY-RUN NAO ESCREVEU', v_n = 0, 'alvos='||v_n);

  select sum((d->>'novos')::int) into v_n from jsonb_array_elements(v_j->'distribuicao') d;
  insert into _eng5_res values ('19 distribuicao soma os elegiveis', v_n = 7, 'soma='||v_n);
  insert into _eng5_res values ('20 duas contas no rodizio', (v_j->>'contas_ativas')::int = 2, v_j->>'contas_ativas');
  select count(*) into v_n from public.li_senders
   where unipile_account_id in (v_a[1], v_a[2]) and lower(market) <> 'us';
  insert into _eng5_res values ('21 nenhuma conta fora, e o aviso de mercado bate com o banco',
    not (v_j->'avisos' @> '["contas_fora_do_rodizio"]'::jsonb)
    and (v_j->'avisos' @> '["conta_de_outro_mercado"]'::jsonb) = (v_n > 0),
    v_j->>'avisos'||' fora_do_mercado='||v_n);
  insert into _eng5_res values ('22 distribuicao traz market, cap e carga global',
    (v_j#>>'{distribuicao,0,market}') is not null
    and (v_j#>>'{distribuicao,0,daily_react_cap}')::int > 0
    and (v_j#>>'{distribuicao,0,carga_total_antes}')::int = 0,
    v_j#>>'{distribuicao,0,market}');

  -- ══ 2) C1/M2 lead a lead: qual fonte pegou quem ══════════════════════════
  v_j := public.ob_eng_load_targets(v_r1, array[v_l[16]], true);
  insert into _eng5_res values ('23 C1a opt-out por ob_enrollments.status',
    (v_j#>>'{suprimidos,opt_out}')::int = 1 and (v_j->>'elegiveis')::int = 0, v_j->>'suprimidos');
  v_j := public.ob_eng_load_targets(v_r1, array[v_l[17]], true);
  insert into _eng5_res values ('24 C1b opt-out por ob_activities',
    (v_j#>>'{suprimidos,opt_out}')::int = 1 and (v_j->>'elegiveis')::int = 0, v_j->>'suprimidos');
  v_j := public.ob_eng_load_targets(v_r1, array[v_l[18]], true);
  insert into _eng5_res values ('25 C1c opt-out por ob_suppression',
    (v_j#>>'{suprimidos,opt_out}')::int = 1 and (v_j->>'elegiveis')::int = 0, v_j->>'suprimidos');
  v_j := public.ob_eng_load_targets(v_r1, array[v_l[19]], true);
  insert into _eng5_res values ('26 M2a hard_bounced ENTRA e conta em com_bounce',
    (v_j->>'elegiveis')::int = 1 and (v_j->>'com_bounce')::int = 1, v_j->>'com_bounce');
  v_j := public.ob_eng_load_targets(v_r1, array[v_l[20]], true);
  insert into _eng5_res values ('27 M2b ob_suppression reason=bounce ENTRA',
    (v_j->>'elegiveis')::int = 1 and (v_j->>'com_bounce')::int = 1, v_j->>'com_bounce');

  -- ══ 3) REAL: grava, distribui e nao duplica ══════════════════════════════
  v_j := public.ob_eng_load_targets(v_r1, v_lote, false);
  insert into _eng5_res values ('28 real criou 7', (v_j->>'criados')::int = 7, v_j->>'criados');

  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r1;
  insert into _eng5_res values ('29 7 alvos no banco', v_n = 7, 'alvos='||v_n);

  select count(*) into v_n from public.ob_eng_targets
   where routine_id = v_r1 and status = 'active' and provider_id is null
     and assigned_account_id is not null and next_poll_at is not null;
  insert into _eng5_res values ('30 alvo nasce active, sem provider_id e com conta', v_n = 7, 'ok='||v_n);

  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r1 and assigned_account_id = v_a[1];
  select count(*) into v_n2 from public.ob_eng_targets where routine_id = v_r1 and assigned_account_id = v_a[2];
  insert into _eng5_res values ('31 rodizio equilibrado (4/3)', v_n = 4 and v_n2 = 3, v_n||'/'||v_n2);

  insert into _eng5_res select '32 bloqueado/opt-out/respondeu/sem-URL ficaram de fora',
    not exists (select 1 from public.ob_eng_targets
                 where routine_id = v_r1
                   and lead_id in (v_l[5],v_l[6],v_l[7],v_l[8],v_l[9],v_l[10],v_l[11],
                                   v_l[16],v_l[17],v_l[18])), null::text;
  insert into _eng5_res select '33 auto_reply (M) e bounce (S,T) viraram alvo',
    (select count(*) from public.ob_eng_targets
      where routine_id = v_r1 and lead_id in (v_l[13],v_l[19],v_l[20])) = 3, null::text;
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r1 and lead_id in (v_l[1], v_l[12]);
  insert into _eng5_res values ('34 duplicata de pessoa: so 1 dos 2 entrou', v_n = 1, 'entraram='||v_n);
  insert into _eng5_res select '35 o mais antigo venceu o desempate',
    exists (select 1 from public.ob_eng_targets where routine_id = v_r1 and lead_id = v_l[1]), null::text;

  -- guarda a atribuicao para provar a conta FIXA por lead (RF-06)
  select jsonb_object_agg(lead_id::text, assigned_account_id) into v_map
    from public.ob_eng_targets where routine_id = v_r1;

  v_j := public.ob_eng_load_targets(v_r1, v_lote, false);
  insert into _eng5_res values ('36 reexecucao nao cria nada', (v_j->>'criados')::int = 0, v_j->>'criados');
  insert into _eng5_res values ('37 reexecucao conta os ja_no_alvo', (v_j->>'ja_no_alvo')::int = 7, v_j->>'ja_no_alvo');
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r1;
  insert into _eng5_res values ('38 continua com 7 alvos (dedup)', v_n = 7, 'alvos='||v_n);
  select count(*) into v_n from public.ob_eng_targets t
   where t.routine_id = v_r1 and v_map->>t.lead_id::text is distinct from t.assigned_account_id;
  insert into _eng5_res values ('39 RF-06: conta do lead nao mudou', v_n = 0, 'mudaram='||v_n);

  -- M6/contrato #42: alvo PARADO nao ressuscita ao recarregar o mesmo lead
  update public.ob_eng_targets set status = 'stopped' where routine_id = v_r1 and lead_id = v_l[2];
  v_j := public.ob_eng_load_targets(v_r1, v_lote, false);
  select status into v_msgs from public.ob_eng_targets where routine_id = v_r1 and lead_id = v_l[2];
  insert into _eng5_res values ('40 alvo parado nao e ressuscitado pela recarga',
    v_msgs = 'stopped' and (v_j->>'criados')::int = 0 and (v_j->>'ja_no_alvo')::int = 7, v_msgs);
  insert into _eng5_res values ('41 alvo parado tambem nao vira orfao', (v_j->>'redistribuidos')::int = 0, v_j->>'redistribuidos');
  update public.ob_eng_targets set status = 'active' where routine_id = v_r1 and lead_id = v_l[2];
  v_msgs := null;

  -- lead que nao existe em ob_leads
  v_j := public.ob_eng_load_targets(v_r1, array[gen_random_uuid()], true);
  insert into _eng5_res values ('42 lead inexistente vira contador, nao erro',
    (v_j->>'entrada')::int = 1 and (v_j->>'lead_inexistente')::int = 1
    and (v_j->>'elegiveis')::int = 0 and (v_j->>'suprimidos_total')::int = 0, v_j->>'lead_inexistente');

  -- ══ 4) REDISTRIBUICAO ao remover uma conta (RF-12) ═══════════════════════
  select array_agg(lead_id) into v_a2_leads from public.ob_eng_targets
   where routine_id = v_r1 and assigned_account_id = v_a[2];
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r1, v_a[3]);
  update public.ob_eng_accounts set is_active = false, removed_at = now()
   where routine_id = v_r1 and unipile_account_id = v_a[1];

  -- M5: o dry-run PROJETA a redistribuicao e nao move nada
  v_j := public.ob_eng_load_targets(v_r1, '{}'::uuid[], true);
  insert into _eng5_res values ('43 dry-run projeta os 4 orfaos', (v_j->>'redistribuidos')::int = 4, v_j->>'redistribuidos');
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r1 and assigned_account_id = v_a[1];
  insert into _eng5_res values ('44 DRY-RUN NAO REDISTRIBUIU', v_n = 4, 'ainda_na_a1='||v_n);

  v_j := public.ob_eng_load_targets(v_r1, '{}'::uuid[], false);
  insert into _eng5_res values ('45 origem nenhuma quando so redistribui',
    v_j->>'origem' = 'nenhuma' and (v_j->>'entrada')::int = 0, v_j->>'origem');
  insert into _eng5_res values ('46 redistribuiu os 4 orfaos', (v_j->>'redistribuidos')::int = 4, v_j->>'redistribuidos');
  insert into _eng5_res values ('47 avisa conta fora do rodizio',
    v_j->'avisos' @> '["contas_fora_do_rodizio"]'::jsonb
    and v_j#>>'{contas_fora,0,motivo}' = 'removida_da_rotina', v_j->>'contas_fora');

  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r1 and assigned_account_id = v_a[1];
  insert into _eng5_res values ('48 ninguem sobrou na conta removida', v_n = 0, 'sobraram='||v_n);
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r1;
  insert into _eng5_res values ('49 nada perdido nem duplicado (7 alvos)', v_n = 7, 'alvos='||v_n);
  select count(*) into v_n from public.ob_eng_targets
   where routine_id = v_r1 and lead_id = any(v_a2_leads) and assigned_account_id = v_a[2];
  insert into _eng5_res values ('50 quem NAO era orfao ficou na mesma conta',
    v_n = coalesce(array_length(v_a2_leads,1),0), 'ficaram='||v_n);
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r1 and assigned_account_id = v_a[3];
  insert into _eng5_res values ('51 orfaos foram para a conta vazia', v_n = 3, 'na_a3='||v_n);

  v_j := public.ob_eng_load_targets(v_r1, '{}'::uuid[], false);
  insert into _eng5_res values ('52 redistribuir de novo e no-op', (v_j->>'redistribuidos')::int = 0, v_j->>'redistribuidos');

  -- ══ 5) ORIGEM = campanha de origem da rotina (RF-03) e recusas ═══════════
  v_j := public.ob_eng_load_targets(v_r1, null, true);
  insert into _eng5_res values ('53 NULO sem campanha de origem RECUSA (M8)',
    (v_j->>'ok')::bool = false and v_j->>'motivo' = 'sem_origem', v_j->>'motivo');

  v_j := public.ob_eng_load_targets(v_r1);   -- so o 1o argumento: default inerte
  insert into _eng5_res values ('54 argumento omitido e INERTE, nao a campanha',
    (v_j->>'ok')::bool and v_j->>'origem' = 'nenhuma' and (v_j->>'dry_run')::bool, v_j->>'origem');

  update public.ob_eng_routines set source_campaign_id = v_camp where id = v_r1;
  v_j := public.ob_eng_load_targets(v_r1, null, true);
  insert into _eng5_res values ('55 p_lead_ids NULO usa a campanha de origem',
    v_j->>'origem' = 'campanha' and (v_j->>'entrada')::int = 3, v_j->>'origem'||'/'||(v_j->>'entrada'));
  insert into _eng5_res values ('56 supressao vale tambem na origem campanha',
    (v_j->>'elegiveis')::int = 2 and (v_j#>>'{suprimidos,ja_respondeu}')::int = 1, v_j->>'suprimidos');

  insert into public.ob_eng_routines (name, status, duration_days, market, starts_at)
       values ('_eng5_sem_conta','paused',7,'us',now()) returning id into v_r2;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id, is_active, removed_at)
       values (v_r2, v_a[1], false, now());
  v_j := public.ob_eng_load_targets(v_r2, v_l[1:4], true);
  insert into _eng5_res values ('57 rotina sem conta viva recusa com motivo',
    (v_j->>'ok')::bool = false and v_j->>'motivo' = 'sem_conta_disponivel', v_j->>'motivo');
  insert into _eng5_res values ('58 e diz QUAL conta ficou fora',
    jsonb_array_length(v_j->'contas_fora') = 1, v_j->>'contas_fora');

  insert into public.ob_eng_routines (name, status, duration_days, market, starts_at)
       values ('_eng5_encerrada','completed',7,'us',now() - interval '240 hours') returning id into v_r3;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r3, v_a[1]);
  v_j := public.ob_eng_load_targets(v_r3, v_l[1:4], true);
  insert into _eng5_res values ('59 rotina encerrada recusa (nao e no-op silencioso)',
    (v_j->>'ok')::bool = false and v_j->>'motivo' = 'rotina_encerrada', v_j->>'motivo');

  begin
    v_j := public.ob_eng_load_targets(gen_random_uuid(), v_l[1:2], true);
    insert into _eng5_res values ('60 rotina inexistente levanta 22023', false, 'nao levantou');
  exception when sqlstate '22023' then
    insert into _eng5_res values ('60 rotina inexistente levanta 22023', true, null);
  end;

  update public.ob_eng_routines set status = 'active' where id = v_r1;
  v_j := public.ob_eng_load_targets(v_r1, '{}'::uuid[], true);
  insert into _eng5_res values ('61 avisa que rotina no ar dispara no proximo ciclo',
    v_j->'avisos' @> '["rotina_no_ar_dispara_no_proximo_ciclo"]'::jsonb, v_j->>'avisos');
  update public.ob_eng_routines set status = 'paused' where id = v_r1;

  -- ══ 6) CARGA GLOBAL por conta (M3 / contrato #43) ════════════════════════
  -- r5 usa a conta 2 (que ja tem 4 alvos da r1) e a conta 6 (ociosa). O rodizio
  -- tem de enxergar a carga da OUTRA rotina e mandar tudo para a ociosa.
  insert into public.ob_eng_routines (name, status, duration_days, market, starts_at)
       values ('_eng5_global','paused',7,'us',now()) returning id into v_r5;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r5, v_a[2]), (v_r5, v_a[6]);
  v_j := public.ob_eng_load_targets(v_r5, array[v_l[1],v_l[3]], false);
  select count(*) into v_n  from public.ob_eng_targets where routine_id = v_r5 and assigned_account_id = v_a[6];
  select count(*) into v_n2 from public.ob_eng_targets where routine_id = v_r5 and assigned_account_id = v_a[2];
  insert into _eng5_res values ('62 carga de OUTRA rotina desvia o rodizio', v_n = 2 and v_n2 = 0, v_n||'/'||v_n2);
  insert into _eng5_res values ('63 ja_tinha e local, carga_total_antes e global',
    exists (select 1 from jsonb_array_elements(v_j->'distribuicao') d
             where d->>'unipile_account_id' = v_a[2]
               and (d->>'ja_tinha')::int = 0 and (d->>'carga_total_antes')::int = 4),
    v_j->>'distribuicao');

  -- ══ 7) RODIZIO PONDERADO por daily_react_cap ════════════════════════════
  insert into public.ob_eng_routines (name, status, duration_days, market, starts_at)
       values ('_eng5_ponderado','paused',7,'us',now()) returning id into v_r4;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r4, v_a[4]), (v_r4, v_a[5]);
  update public.li_senders set daily_react_cap = v_cap5_novo where unipile_account_id = v_a[5];

  v_j := public.ob_eng_load_targets(v_r4, array[v_l[1],v_l[2],v_l[3],v_l[4],v_l[13]], false);
  select count(*) into v_n  from public.ob_eng_targets where routine_id = v_r4 and assigned_account_id = v_a[4];
  select count(*) into v_n2 from public.ob_eng_targets where routine_id = v_r4 and assigned_account_id = v_a[5];
  insert into _eng5_res values ('64 teto 4x maior recebe 4x mais leads', v_n = 4 and v_n2 = 1, v_n||'/'||v_n2);
  insert into _eng5_res values ('65 o cap real aparece na distribuicao',
    exists (select 1 from jsonb_array_elements(v_j->'distribuicao') d
             where d->>'unipile_account_id' = v_a[5] and (d->>'daily_react_cap')::int = v_cap5_novo),
    v_j->>'distribuicao');

  -- M1: cap 0 e "essa conta nao reage" - sai do pool, com motivo proprio, e o
  -- resumo mostra o 0 do banco em vez de um 1 inventado.
  insert into public.ob_eng_routines (name, status, duration_days, market, starts_at)
       values ('_eng5_cap_zero','paused',7,'us',now()) returning id into v_r6;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r6, v_a[5]), (v_r6, v_a[6]);
  update public.li_senders set daily_react_cap = 0 where unipile_account_id = v_a[5];
  v_j := public.ob_eng_load_targets(v_r6, array[v_l[1],v_l[2]], true);
  insert into _eng5_res values ('66 cap 0 sai do rodizio', (v_j->>'contas_ativas')::int = 1, v_j->>'contas_ativas');
  insert into _eng5_res values ('67 e sai com motivo e cap verdadeiros',
    exists (select 1 from jsonb_array_elements(v_j->'contas_fora') d
             where d->>'unipile_account_id' = v_a[5]
               and d->>'motivo' = 'sem_cota_de_reacao' and (d->>'daily_react_cap')::int = 0),
    v_j->>'contas_fora');
  update public.li_senders set daily_react_cap = v_cap5 where unipile_account_id = v_a[5];

  -- ══ 8) ASSIMETRIA li_senders.active x ob_eng_accounts.is_active (#36) ════
  -- Conta que CAIU no provedor sai do pool de novos, mas os leads dela NAO sao
  -- redistribuidos: o RF-06 exige conta fixa, e o provedor cai e volta.
  update public.li_senders set active = false where unipile_account_id = v_a[3];
  v_j := public.ob_eng_load_targets(v_r1, '{}'::uuid[], false);
  insert into _eng5_res values ('68 conta caida NAO gera redistribuicao', (v_j->>'redistribuidos')::int = 0, v_j->>'redistribuidos');
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r1 and assigned_account_id = v_a[3];
  insert into _eng5_res values ('69 os leads dela ficam onde estao', v_n = 3, 'na_a3='||v_n);
  insert into _eng5_res values ('70 mas ela sai do pool, como desconectada',
    (v_j->>'contas_ativas')::int = 1
    and exists (select 1 from jsonb_array_elements(v_j->'contas_fora') d
                 where d->>'unipile_account_id' = v_a[3] and d->>'motivo' = 'desconectada'),
    v_j->>'contas_fora');
  update public.li_senders set active = true where unipile_account_id = v_a[3];

  -- ══ 9) Aviso de mercado, assinatura e grants ════════════════════════════
  -- a rotina e 'us'; se alguma das contas do pool for de outro mercado, avisa
  select count(*) into v_n from public.li_senders
   where unipile_account_id in (v_a[2], v_a[3]) and lower(market) <> 'us';
  v_j := public.ob_eng_load_targets(v_r1, '{}'::uuid[], true);
  insert into _eng5_res values ('71 aviso de conta de outro mercado bate com o banco',
    (v_j->'avisos' @> '["conta_de_outro_mercado"]'::jsonb) = (v_n > 0), 'contas_fora_do_mercado='||v_n);

  insert into _eng5_res select '72 SECURITY DEFINER, search_path e grants',
    p.prosecdef
    and array_to_string(p.proconfig,',') like '%search_path%'
    and not has_function_privilege('anon','public.ob_eng_load_targets(uuid,uuid[],boolean)','EXECUTE')
    and not has_function_privilege('authenticated','public.ob_eng_load_targets(uuid,uuid[],boolean)','EXECUTE')
    and has_function_privilege('service_role','public.ob_eng_load_targets(uuid,uuid[],boolean)','EXECUTE'),
    array_to_string(p.proconfig,',')
    from pg_proc p where p.oid = 'public.ob_eng_load_targets(uuid,uuid[],boolean)'::regprocedure;

  -- ── Limpeza ──────────────────────────────────────────────────────────────
  delete from public.ob_eng_targets   where routine_id in (v_r1,v_r2,v_r3,v_r4,v_r5,v_r6);
  delete from public.ob_eng_accounts  where routine_id in (v_r1,v_r2,v_r3,v_r4,v_r5,v_r6);
  delete from public.ob_eng_routines  where id         in (v_r1,v_r2,v_r3,v_r4,v_r5,v_r6);
  delete from public.ob_activities    where campaign_id in (v_camp, v_camp2);
  delete from public.ob_enrollments   where campaign_id in (v_camp, v_camp2);
  delete from public.ob_sequences     where campaign_id in (v_camp, v_camp2);
  delete from public.ob_campaigns     where id in (v_camp, v_camp2);
  delete from public.ob_suppression   where value in ('_eng5_r@teste.invalid','_eng5_t@teste.invalid');
  delete from public.messages_received where lead_id in (select x::text from unnest(v_l) x);
  delete from public.ob_leads         where id = any(v_l);

  -- ── Placar, com guarda de contagem (M7) ──────────────────────────────────
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _eng5_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS). Nao leia isto como placar.',
      v_pass + v_fail, c_total, v_pass;
  end if;

  select count(*) into v_n from public.ob_leads where id = any(v_l);
  select count(*) into v_n2 from public.ob_eng_routines where name like '\_eng5\_%';
  if v_n <> 0 or v_n2 <> 0 then
    raise exception 'RESIDUO: leads=% rotinas=%', v_n, v_n2;
  end if;
  select count(*) into v_n from public.li_senders
   where (unipile_account_id = v_a[5] and daily_react_cap is not distinct from v_cap5)
      or (unipile_account_id = v_a[3] and active);
  if v_n <> 2 then
    raise exception 'PRODUCAO NAO RESTAURADA: li_senders conferidos=% de 2 (cap5=%, a3.active)', v_n, v_cap5;
  end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n') into v_msgs from _eng5_res where not ok;
  raise exception E'PLACAR 5.0 (ob_eng_load_targets): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
