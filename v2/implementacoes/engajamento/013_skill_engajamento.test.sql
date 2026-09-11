-- =============================================================================
-- 013_skill_engajamento.test.sql — testes de integração da tarefa 9.0 (a skill)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- O QUE ESTA SUITE TESTA, e por que ela existe mesmo a 7.0 ja tendo 93 asercoes:
-- a 7.0 prova que cada RPC funciona. Esta prova o CONTRATO DA SKILL com elas —
-- que o campo que cada bloco de mensagem imprime existe mesmo, com aquele nome,
-- e que a ORDEM que a SKILL.md manda seguir (criar -> carregar -> ativar) e a
-- unica que o banco aceita. Se um campo do `resumo` for renomeado amanha, a
-- skill continuaria "funcionando" e imprimiria um resumo com buracos — e o
-- resumo e justamente o que o usuario confirma antes de um ato irreversivel.
-- Cada asercao cita o bloco de `mensagens-engajamento.md` que depende dela.
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO (o placar). O `raise` aborta a
-- transacao, entao NADA do que este bloco escreve fica gravado.
-- >>> RECUSA IMPRIMIR O PLACAR se nao rodarem exatamente c_total asercoes (#48).
-- >>> RECUSA RODAR com qualquer rotina `active` no banco (#60).
-- >>> CENARIO 100% SINTETICO: dois mercados proprios, quatro contas proprias e
-- oito leads proprios, todos apagados no fim. As unicas linhas de producao LIDAS
-- sao as duas empresas de `block_company` (so leitura, como na suite da 5.0).
-- =============================================================================
do $suite$
declare
  c_total constant int := 31;
  c_a text := '_eng9_a'; c_b text := '_eng9_b'; c_off text := '_eng9_off'; c_x text := '_eng9_x';
  v_r_cria uuid; v_r_carga uuid; v_r_viva uuid; v_r_cap uuid; v_r_venc uuid;
  v_r_status uuid; v_r_edit uuid; v_r_dup uuid;
  v_todas uuid[];
  l1 uuid := gen_random_uuid(); l2 uuid := gen_random_uuid(); l3 uuid := gen_random_uuid();
  l4 uuid := gen_random_uuid(); l5 uuid := gen_random_uuid(); l6 uuid := gen_random_uuid();
  l7 uuid := gen_random_uuid(); l8 uuid := gen_random_uuid();
  t1 uuid; t2 uuid; t3 uuid;
  v_bc_dom text; v_bc_name text;
  v_j jsonb; v_j2 jsonb; v_res jsonb;
  v_n int; v_n2 int; v_txt text; v_ts timestamptz;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _eng9_res(name text, ok boolean, detail text) on commit drop;
  delete from _eng9_res;

  select count(*) into v_n from public.ob_eng_routines where status = 'active';
  if v_n <> 0 then
    raise exception 'AMBIENTE IMPROPRIO: % rotina(s) ATIVAS.', v_n;
  end if;

  -- ============================== SETUP ===================================
  -- janela sempre aberta: o teste nao pode depender da hora em que roda.
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values ('_eng9open',  'America/New_York', 0, 24, false, true),
         ('_eng9other', 'America/Sao_Paulo', 0, 24, false, true);

  insert into public.li_senders (unipile_account_id, display_name, market, active, daily_react_cap)
  values (c_a,   'ENG9 Alfa',  '_eng9open',  true,  80),
         (c_b,   'ENG9 Beta',  '_eng9open',  true,  80),
         (c_off, 'ENG9 Off',   '_eng9open',  false, 80),
         (c_x,   'ENG9 Outro', '_eng9other', true,   1);
  -- contrato #61: sem read_tokens semeado a conta nunca varre.
  update public.li_senders set read_tokens = 20, read_tokens_max = 20, read_tokens_refilled_at = now()
   where unipile_account_id like '\_eng9\_%';

  -- duas empresas bloqueadas REAIS, so lidas (a supressao do RF-09 tem de ser
  -- exercitada contra o mesmo predicado que roda em producao).
  select company_name, domain_norm into v_bc_name, v_bc_dom
    from public.block_company where blocked and domain_norm is not null
   order by company_name limit 1;
  if v_bc_dom is null then
    raise exception 'a suite precisa de 1 empresa bloqueada com dominio';
  end if;

  insert into public.ob_leads (id, first_name, last_name, email, linkedin_url, company,
                               do_not_contact, unsubscribed, hard_bounced, created_at) values
   (l1,'_eng9','A','_eng9_a@teste.invalid','https://www.linkedin.com/in/_eng9_a','_eng9 Corp',false,false,false, now()-interval '30 hours'),
   (l2,'_eng9','B','_eng9_b@teste.invalid','https://www.linkedin.com/in/_eng9_b','_eng9 Corp',false,false,false, now()-interval '29 hours'),
   (l3,'_eng9','C','_eng9_c@teste.invalid','https://www.linkedin.com/in/_eng9_c','_eng9 Corp',false,false,false, now()-interval '28 hours'),
   (l4,'_eng9','D','_eng9_d@teste.invalid','https://www.linkedin.com/in/_eng9_d','_eng9 Corp',false,false,false, now()-interval '27 hours'),
   -- E: empresa bloqueada (pelo dominio do e-mail)  |  F: pediu para nao receber
   (l5,'_eng9','E','_eng9_e@'||v_bc_dom  ,'https://www.linkedin.com/in/_eng9_e','_eng9 Corp',false,false,false, now()-interval '26 hours'),
   (l6,'_eng9','F','_eng9_f@teste.invalid','https://www.linkedin.com/in/_eng9_f','_eng9 Corp',false,true ,false, now()-interval '25 hours'),
   -- G: sem LinkedIn  |  H: mesma pessoa do A (duplicado por LinkedIn)
   (l7,'_eng9','G','_eng9_g@teste.invalid', null                                ,'_eng9 Corp',false,false,false, now()-interval '24 hours'),
   (l8,'_eng9','H','_eng9_h@teste.invalid','https://www.linkedin.com/in/_eng9_a','_eng9 Corp',false,false,false, now()-interval '23 hours');

  -- ============ BLOCO 1 — Fase 4 da skill: criar (nasce parada) ============
  v_j := public.ob_eng_create_routine(p_name := '_eng9_cria', p_market := '_eng9open',
           p_accounts := array[c_a, c_b, c_off], p_duration_days := 7, p_dry_run := true);
  select count(*) into v_n from public.ob_eng_routines where name = '_eng9_cria';
  insert into _eng9_res values ('01 criar em simulacao nao escreve nada',
    v_n = 0 and (v_j->>'ok') = 'true', v_n::text);

  v_j := public.ob_eng_create_routine(p_name := '_eng9_cria', p_market := '_eng9open',
           p_accounts := array[c_a, c_b, c_off], p_duration_days := 7,
           p_created_by := 'Karime', p_dry_run := false);
  v_r_cria := (v_j->>'routine_id')::uuid;
  select status, starts_at into v_txt, v_ts from public.ob_eng_routines where id = v_r_cria;
  insert into _eng9_res values ('02 a rotina nasce PARADA e sem data de inicio (a skill diz "ainda nao faz nada")',
    v_txt = 'paused' and v_ts is null and (v_j->>'routine_status') = 'paused',
    format('%s / starts_at=%s', v_txt, v_ts));

  -- Fase 0 e Fase 6 imprimem horario e fuso: eles vem daqui, prontos.
  insert into _eng9_res values ('03 criar devolve fuso e janela para a mensagem (Fase 0/6)',
    (v_j#>>'{configuracao,fuso}') = 'America/New_York'
      and (v_j#>>'{configuracao,janela}') is not null
      and (v_j#>>'{configuracao,reacao}') = 'linkedin_like',
    v_j->>'configuracao');

  -- bloco CONTA-INDISPONIVEL
  select count(*) into v_n from jsonb_array_elements(v_j->'contas_fora') c
   where c->>'unipile_account_id' = c_off and c->>'motivo' is not null;
  insert into _eng9_res values ('04 conta desconectada sai com MOTIVO (bloco CONTA-INDISPONIVEL)',
    v_n = 1 and (v_j->>'contas_no_pool')::int = 2, format('fora=%s pool=%s', v_n, v_j->>'contas_no_pool'));

  -- bloco AVISO-MERCADO: a janela vem da CONTA, nunca do publico
  v_j2 := public.ob_eng_create_routine(p_name := '_eng9_mkt', p_market := '_eng9open',
            p_accounts := array[c_a, c_x], p_dry_run := true);
  select count(*) into v_n from jsonb_array_elements_text(v_j2->'avisos') a
   where a = 'contas_de_outro_mercado';
  insert into _eng9_res values ('05 conta de outro mercado avisa (bloco AVISO-MERCADO)',
    v_n = 1, v_j2->>'avisos');

  -- a skill resolve rotina pelo NOME: dois objetos vivos com o mesmo nome seriam ambiguos
  v_j2 := public.ob_eng_create_routine(p_name := '_eng9_cria', p_market := '_eng9open',
            p_accounts := array[c_a], p_dry_run := true);
  insert into _eng9_res values ('06 nome repetido de rotina viva e recusado com motivo legivel',
    (v_j2->>'ok') = 'false' and (v_j2->>'motivo') = 'nome_duplicado', v_j2->>'motivo');

  -- ====== BLOCO 2 — a ORDEM da skill: criar -> carregar -> ativar =========
  v_j := public.ob_eng_activate(v_r_cria, true);
  insert into _eng9_res values ('07 ativar antes de carregar e recusado (a Fase 6 vem depois da 5)',
    (v_j->>'ok') = 'false' and (v_j->>'motivo') = 'sem_alvo', v_j->>'motivo');

  v_j := public.ob_eng_load_targets(v_r_cria, array[l1,l2,l3,l4,l5,l6,l7,l8], true);
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r_cria;
  insert into _eng9_res values ('08 carregar em simulacao nao coloca ninguem na rotina',
    v_n = 0 and (v_j->>'ok') = 'true', v_n::text);

  -- bloco RESUMO-CARGA: as cinco linhas da tabela de exclusao
  insert into _eng9_res values ('09 a simulacao traz os cinco motivos de exclusao (bloco RESUMO-CARGA)',
    (v_j#>>'{suprimidos,empresa_bloqueada}') is not null
      and (v_j#>>'{suprimidos,opt_out}') is not null
      and (v_j#>>'{suprimidos,ja_respondeu}') is not null
      and (v_j#>>'{suprimidos,sem_linkedin}') is not null
      and (v_j#>>'{suprimidos,duplicado_pessoa}') is not null
      and (v_j->>'suprimidos_total')::int = 4,
    v_j->>'suprimidos');

  select count(*) into v_n from jsonb_array_elements(v_j->'empresas_bloqueadas') e
   where e->>'company_name' is not null and (e->>'pessoas')::int >= 1;
  insert into _eng9_res values ('10 a empresa bloqueada sai com nome e quantidade (a skill lista)',
    v_n >= 1, v_j->>'empresas_bloqueadas');

  v_j2 := public.ob_eng_load_targets(v_r_cria, array[l1,l2,l3,l4,l5,l6,l7,l8], false);
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r_cria and status = 'active';
  insert into _eng9_res values ('11 o numero da simulacao e o mesmo do real (o resumo do RF-16 nao mente)',
    (v_j->>'criados')::int = (v_j2->>'criados')::int and v_n = (v_j2->>'criados')::int and v_n = 4,
    format('simulou=%s aplicou=%s no banco=%s', v_j->>'criados', v_j2->>'criados', v_n));

  -- "como ficou dividido entre os perfis"
  select count(*) into v_n from jsonb_array_elements(v_j2->'distribuicao') d
   where d->>'display_name' is not null and (d->>'nesta_rotina')::int >= 0;
  insert into _eng9_res values ('12 a divisao por perfil vem pronta, com nome (a skill mostra)',
    v_n = 2, v_j2->>'distribuicao');

  -- bloco ROTINA-NO-AR: mexer em rotina no ar dispara em minutos
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at)
  values ('_eng9_viva','active','_eng9open',7, now()-interval '1 hour') returning id into v_r_viva;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r_viva, c_a);
  -- com alvo: e ela que prova o par pausar/religar na asercao 26 (religar rotina
  -- vazia seria recusado por sem_alvo, e o teste mediria outra coisa).
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id) values (v_r_viva, l4, c_a);
  v_j := public.ob_eng_load_targets(v_r_viva, array[l1], true);
  select count(*) into v_n from jsonb_array_elements_text(v_j->'avisos') a
   where a = 'rotina_no_ar_dispara_no_proximo_ciclo';
  insert into _eng9_res values ('13 carga em rotina no ar avisa que dispara ja (bloco ROTINA-NO-AR)',
    v_n = 1, v_j->>'avisos');

  -- ========= BLOCO 3 — Fase 6: o resumo de seguranca (RF-16) ==============
  v_j := public.ob_eng_activate(v_r_cria, true);
  select status into v_txt from public.ob_eng_routines where id = v_r_cria;
  insert into _eng9_res values ('14 o resumo de seguranca e uma SIMULACAO: nao coloca no ar',
    v_txt = 'paused' and (v_j->>'ok') = 'true' and (v_j->>'aplicou') = 'false', v_txt);

  v_res := v_j->'resumo';
  insert into _eng9_res values ('15 o resumo traz TODAS as linhas do bloco RESUMO-ATIVACAO',
    (v_res->>'alvos_ativos')::int = 4
      and jsonb_array_length(v_res->'contas') = 2
      and (v_res->>'reacao') is not null
      and (v_res->>'duracao_dias')::int = 7
      and (v_res->>'ends_at') is not null
      and (v_res->>'triagem_ia') is not null
      and (v_res->>'max_por_lead')::int >= 1
      and (v_res->>'max_por_lead_por_dia')::int >= 1
      and (v_res#>>'{contas,0,daily_react_cap}') is not null
      -- e o que ele NAO traz, que e o que obriga a skill a buscar a janela por conta:
      -- o horario NUNCA sai daqui, e o `configuracao.fuso` da criacao e o mercado da
      -- ROTINA (um rotulo), nao o de quem reage (contratos #21/#54).
      and (v_res->'business_tz') is null and (v_res->'janela') is null
      and (v_res->'hour_start') is null,
    v_res::text);

  -- a frase que nenhuma tela pode omitir
  insert into _eng9_res values ('16 o aviso de irreversibilidade vem pronto e nao vazio (RF-16)',
    (v_res->>'irreversivel') = 'true'
      and length(coalesce(v_res->>'aviso_irreversibilidade','')) > 60
      and v_res->>'aviso_irreversibilidade' ilike '%nao consegue desfaze-las%',
    left(coalesce(v_res->>'aviso_irreversibilidade','(vazio)'), 60));

  -- alcance realista: dizer "N pessoas" sem isto e prometer o que a rotina nao faz
  insert into _eng9_res values ('17 a capacidade estimada vem junto do numero de pessoas',
    (v_j#>>'{capacidade,alvos_alcancaveis_estimado}') is not null
      and (v_j#>>'{capacidade,reacoes_possiveis_ate_o_fim}')::bigint >= 1,
    v_j->>'capacidade');

  -- a mesma conta, agora com teto 1/dia e 1 dia: a capacidade fica menor que a lista
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at)
  values ('_eng9_cap','paused','_eng9other',1, null) returning id into v_r_cap;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r_cap, c_x);
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id)
  values (v_r_cap,l1,c_x),(v_r_cap,l2,c_x),(v_r_cap,l3,c_x),(v_r_cap,l4,c_x);
  v_j := public.ob_eng_activate(v_r_cap, true);
  select count(*) into v_n from jsonb_array_elements_text(v_j->'avisos') a
   where a = 'capacidade_menor_que_alvos';
  insert into _eng9_res values ('18 quando o alcance nao cobre a lista, o aviso sai (a skill diz na cara)',
    v_n = 1 and (v_j#>>'{capacidade,alvos_alcancaveis_estimado}')::bigint < 4,
    format('%s / %s', v_j->>'avisos', v_j->>'capacidade'));

  -- prazo vencido: a skill oferece "estender e ativar"
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at)
  values ('_eng9_venc','paused','_eng9open',1, now()-interval '240 hours') returning id into v_r_venc;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r_venc, c_a);
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id) values (v_r_venc,l1,c_a);
  v_j := public.ob_eng_activate(v_r_venc, true);
  insert into _eng9_res values ('19 prazo vencido recusa com motivo (a skill oferece estender)',
    (v_j->>'ok') = 'false' and (v_j->>'motivo') = 'duracao_vencida' and (v_j->>'sugestao') is not null,
    v_j->>'motivo');

  -- ============ BLOCO 4 — status (RF-14) e o pedido de desfazer ===========
  insert into public.ob_eng_routines (name,status,market,duration_days,starts_at,max_per_lead)
  values ('_eng9_status','active','_eng9open',7, now()-interval '2 hours',3) returning id into v_r_status;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r_status,c_a),(v_r_status,c_b);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_r_status,l1,c_a) returning id into t1;
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_r_status,l2,c_b) returning id into t2;
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_r_status,l3,c_a) returning id into t3;
  insert into public.ob_eng_actions (routine_id,target_id,lead_id,unipile_account_id,post_id,post_url,reaction_type,status,reacted_at)
  values (v_r_status,t1,l1,c_a,'urn:li:activity:eng9p1','https://li.invalid/p1','linkedin_like','reacted',now()-interval '3 hours'),
         (v_r_status,t2,l2,c_b,'urn:li:activity:eng9p2','https://li.invalid/p2','linkedin_like','reacted',now()-interval '2 hours');
  -- uma linha SEM endereco: e o caso que o coalesce do contrato #77 cobre
  insert into public.ob_eng_actions (routine_id,target_id,lead_id,unipile_account_id,post_id,reaction_type,status,reacted_at)
  values (v_r_status,t1,l1,c_a,'urn:li:activity:eng9p3','linkedin_like','reacted',now()-interval '1 hour');

  -- DIVERGENCIA DELIBERADA (review da 9.0): o alvo passa a ser atendido por outra
  -- conta, como acontece depois de ob_eng_edit_accounts(remove) redistribuir (#76).
  -- O ledger continua dizendo que quem curtiu foi c_a. E dele que a lista de remocao
  -- manual tem de sair - so quem curtiu consegue descurtir.
  update public.ob_eng_targets set assigned_account_id = c_b where id = t1;

  v_j := public.ob_eng_status(v_r_status);
  insert into _eng9_res values ('20 o status entrega os quatro blocos do RF-14',
    (v_j->'progresso') is not null and (v_j->'volume') is not null
      and (v_j->'detalhe_por_lead') is not null and (v_j->'saude') is not null
      and (v_j#>>'{progresso,dias_restantes}') is not null
      and (v_j#>>'{volume,leads_alcancados}')::int = 2,
    format('leads=%s', v_j#>>'{volume,leads_alcancados}'));

  -- a lista de remocao manual so serve com link E com a conta que curtiu
  select count(*) into v_n
    from jsonb_array_elements(v_j->'detalhe_por_lead') d,
         jsonb_array_elements(d->'publicacoes') p
   where coalesce(p->>'post_url','') = '' or coalesce(p->>'conta_nome','') = '';
  insert into _eng9_res values ('21 toda publicacao tem endereco e o NOME de quem curtiu',
    v_n = 0, format('publicacoes sem url ou sem nome=%s', v_n));

  -- O dano que a asercao anterior nao pegava: com a conta atribuida trocada, o nome
  -- do LEAD aponta para o perfil errado. Mandar descurtir por ele nao funciona, e a
  -- curtida fica publica para sempre com uma instrucao inutil.
  select count(*) into v_n
    from jsonb_array_elements(v_j->'detalhe_por_lead') d,
         jsonb_array_elements(d->'publicacoes') p
   where d->>'lead_id' = l1::text and p->>'conta_nome' = 'ENG9 Alfa';
  select count(*) into v_n2 from jsonb_array_elements(v_j->'detalhe_por_lead') d
   where d->>'lead_id' = l1::text and d->>'conta_atribuida_nome' = 'ENG9 Beta';
  insert into _eng9_res values ('29 quem CURTIU vem do registro, nao da conta atribuida hoje',
    v_n = 2 and v_n2 = 1 and (v_j#>>'{detalhe_por_lead,0,conta_nome}') is null,
    format('publicacoes com quem curtiu=%s lead com conta atribuida=%s', v_n, v_n2));

  insert into _eng9_res values ('22 a linha gravada sem endereco e denunciada, nao escondida (#77)',
    (v_j#>>'{remocao_manual,sem_url_no_ledger}')::int = 1
      and (v_j#>>'{remocao_manual,total_no_ar}')::int = 3
      and (v_j#>>'{remocao_manual,como}') ilike '%manual%',
    v_j->>'remocao_manual');

  -- a chamada do pedido de desfazer (9.3b): uma pessoa so
  v_j2 := public.ob_eng_status(v_r_status, l1);
  insert into _eng9_res values ('23 o pedido de desfazer filtra a pessoa sem acusar lista cortada',
    jsonb_array_length(v_j2->'detalhe_por_lead') = 1
      and (v_j2->>'detalhe_truncado') = 'false'
      and jsonb_array_length(v_j2#>'{detalhe_por_lead,0,publicacoes}') = 2,
    format('leads=%s truncado=%s', jsonb_array_length(v_j2->'detalhe_por_lead'), v_j2->>'detalhe_truncado'));

  -- bloco POR-QUE-PARADA: o diagnostico ja vem traduzivel, por conta
  select count(*) into v_n from jsonb_array_elements(v_j->'saude'->'contas') c
   where c->>'pode_agir_agora' is not null and c->>'janela_horaria_aberta' is not null
     and c->>'sem_balde_de_leitura' is not null and c->>'left_today' is not null;
  insert into _eng9_res values ('24 o status traz o diagnostico por perfil (bloco POR-QUE-PARADA)',
    v_n = 2, v_n::text);

  -- ================== BLOCO 5 — parar e editar ============================
  v_j := public.ob_eng_stop(v_r_status, true, 'pausar');
  select status into v_txt from public.ob_eng_routines where id = v_r_status;
  insert into _eng9_res values ('25 parar em simulacao ja diz quantas reacoes ficam no ar (bloco PARAR)',
    v_txt = 'active' and (v_j->>'aplicou') = 'false' and (v_j->>'status_depois') = 'paused'
      and (v_j->>'reacoes_no_ar')::int = 3 and (v_j->>'leads_com_reacao')::int = 2
      and (v_j#>>'{remocao_manual,observacao}') is not null,
    format('no_ar=%s leads=%s', v_j->>'reacoes_no_ar', v_j->>'leads_com_reacao'));

  -- pausar e reversivel; encerrar e definitivo (os dois gestos da skill)
  perform public.ob_eng_stop(v_r_viva, false, 'pausar');
  v_j  := public.ob_eng_activate(v_r_viva, false);
  select status into v_txt from public.ob_eng_routines where id = v_r_viva;
  v_j2 := public.ob_eng_stop(v_r_viva, false, 'encerrar');
  select status into v_txt from public.ob_eng_routines where id = v_r_viva;
  insert into _eng9_res values ('26 pausar volta atras, encerrar nao (os dois gestos)',
    (v_j->>'ok') = 'true' and v_txt = 'completed' and (v_j2->>'reversivel') = 'false',
    format('religou=%s depois=%s', v_j->>'ok', v_txt));

  -- editar pessoas: quem a maquina pulou NAO volta pela porta dos fundos (#72/#78)
  -- o CHECK de error_reason so aceita os tres motivos canonicos ou o prefixo 'err:'
  update public.ob_eng_targets set status = 'skipped', error_reason = 'err:opt_out'
   where routine_id = v_r_status and lead_id = l3;
  v_j := public.ob_eng_edit_leads(v_r_status, '{}'::uuid[], array[l3], true);
  select count(*) into v_n from jsonb_array_elements(v_j->'nao_removidos') x where x->>'motivo' is not null;
  v_j2 := public.ob_eng_edit_leads(v_r_status, array[l3], '{}'::uuid[], true);
  select count(*) into v_n2 from jsonb_array_elements(v_j2->'nao_reativados') x where x->>'motivo' is not null;
  insert into _eng9_res values ('27 quem foi suprimido sai com MOTIVO nos dois sentidos (a skill nunca diz so "adicionei")',
    v_n = 1 and v_n2 = 1 and (v_j2->>'reativados')::int = 0,
    format('nao_removidos=%s nao_reativados=%s', v_j->>'nao_removidos', v_j2->>'nao_reativados'));

  -- editar perfis e triagem: as duas mensagens que a skill e obrigada a dar
  v_j := public.ob_eng_edit_accounts(v_r_status, '{}'::text[], array[c_a, c_b], true);
  insert into public.ob_eng_routines (name,status,market,duration_days,screen_enabled)
  values ('_eng9_edit','paused','_eng9open',5,false) returning id into v_r_edit;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r_edit, c_a);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id) values (v_r_edit,l1,c_a) returning id into t1;
  insert into public.ob_eng_post_candidates (routine_id,target_id,lead_id,post_id,post_url,posted_at,screen_safe,screen_source,screened_at)
  values (v_r_edit,t1,l1,'urn:li:activity:eng9c1','https://li.invalid/c1',now(),null,'disabled',now()),
         (v_r_edit,t1,l1,'urn:li:activity:eng9c2','https://li.invalid/c2',now(),null,'disabled',now());
  v_j2 := public.ob_eng_edit_routine(v_r_edit, p_screen_enabled := true, p_dry_run := true);
  insert into _eng9_res values ('28 tirar o ultimo perfil e recusado; ligar a triagem devolve os posts ao filtro',
    (v_j->>'ok') = 'false' and (v_j->>'motivo') = 'sem_conta_restante'
      and (v_j2#>>'{efeitos,candidatos_para_retriagem}')::int = 2,
    format('%s / retriagem=%s', v_j->>'motivo', v_j2#>>'{efeitos,candidatos_para_retriagem}'));

  -- o aviso DINAMICO: a edicao devolve ok:true sem ter feito nada, e so o aviso
  -- (com o motivo colado depois de ':') impede a skill de anunciar sucesso.
  v_j := public.ob_eng_edit_leads(v_r_viva, array[l2], '{}'::uuid[], true);
  select count(*) into v_n from jsonb_array_elements_text(v_j->'avisos') a
   where a like 'carga_recusada:%';
  insert into _eng9_res values ('30 edicao que a carga recusou avisa com o motivo colado (prefixo, nao nome fixo)',
    (v_j->>'ok') = 'true' and v_n = 1
      and (v_j->>'reativados')::int = 0
      and (v_j#>>'{carga,motivo}') = 'rotina_encerrada',
    format('avisos=%s', v_j->>'avisos'));

  -- e o progresso traz a duracao, que o relatorio imprime como "dia X de N"
  v_j := public.ob_eng_status(v_r_status);
  insert into _eng9_res values ('31 progresso traz duracao_dias (o relatorio nao precisa inventar)',
    (v_j#>>'{progresso,duracao_dias}')::int = 7, v_j#>>'{progresso,duracao_dias}');

  -- ============================= LIMPEZA ==================================
  v_todas := array[v_r_cria, v_r_carga, v_r_viva, v_r_cap, v_r_venc, v_r_status, v_r_edit, v_r_dup];
  delete from public.ob_eng_events          where routine_id = any (v_todas);
  delete from public.ob_eng_actions         where routine_id = any (v_todas);
  delete from public.ob_eng_post_candidates where routine_id = any (v_todas);
  delete from public.ob_eng_targets         where routine_id = any (v_todas);
  delete from public.ob_eng_accounts        where routine_id = any (v_todas);
  delete from public.ob_eng_routines        where id         = any (v_todas);
  -- RECORTADO POR ROTINA (contrato #49): um like solto apagaria evento de producao.
  delete from public.ob_alert_log
   where alert_key like 'eng_lifecycle:%'
     and split_part(alert_key, ':', 3) = any (array(select x::text from unnest(v_todas) x));
  delete from public.ob_leads         where email like '%@teste.invalid' and first_name = '_eng9';
  delete from public.ob_leads         where id in (l5);
  delete from public.li_senders       where unipile_account_id like '\_eng9\_%';
  delete from public.li_market_config where market in ('_eng9open', '_eng9other');

  -- ==================== PLACAR, com guarda (contrato #48) =================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _eng9_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass+v_fail, c_total, v_pass;
  end if;

  select count(*) into v_n  from public.li_senders      where unipile_account_id like '\_eng9\_%';
  select count(*) into v_n2 from public.ob_eng_routines where name like '\_eng9\_%';
  if v_n <> 0 or v_n2 <> 0 then raise exception 'RESIDUO: senders=% rotinas=%', v_n, v_n2; end if;
  select count(*) into v_n from public.ob_leads where first_name = '_eng9';
  if v_n <> 0 then raise exception 'RESIDUO em ob_leads: % linha(s)', v_n; end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n') into v_msgs from _eng9_res where not ok;
  raise exception E'PLACAR 9.0 (contrato da skill com as RPCs): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
