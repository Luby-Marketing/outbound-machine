-- =============================================================================
-- 015_roteiro_dados_reais.test.sql — o roteiro da 9.0 contra DADOS REAIS (10.2)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- O QUE ISTO E. O `013_skill_engajamento.roteiro.md` tem 18 passos de conversa.
-- Cada passo tem uma metade que so a conversa pega (o texto que a pessoa le) e uma
-- metade de MAQUINA: a chamada que a skill faz e os numeros que ela vai imprimir.
-- Esta suite executa a metade de maquina, na ordem do roteiro, com uma campanha,
-- contas e leads DE VERDADE — o que nenhuma suite sintetica alcanca: supressao com
-- o volume real, conta BR num publico US, a capacidade de uma conta de producao, e a
-- lista de remocao manual da unica curtida viva do banco.
--
-- >>> PARA ANTES DO "SIM", COMO O ROTEIRO. Nenhuma chamada de ativacao em modo real,
-- nenhum tick. A rotina de ensaio so existe dentro desta transacao.
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO (placar + os numeros para a conversa).
-- O `raise` desfaz tudo: rotina, alvos, eventos de auditoria.
-- >>> RECUSA RODAR com rotina `active` no banco, e confere no fim que o ledger de
-- producao tem o MESMO numero de linhas do inicio (passo "Verificacao do registro").
-- >>> Dependencias de dado real, conferidas no SETUP (a suite recusa em vez de medir
-- errado): a campanha ICP3, a conta da Juliana Maruo e a rotina com a curtida viva
-- da 3.0. Se uma delas deixar de existir, troque a constante — nao o criterio.
-- =============================================================================
do $roteiro$
declare
  c_total   constant int  := 16;
  c_camp    constant uuid := '8f409036-4c3c-414f-b17e-5234df0c4407';  -- Partner Network US - ICP3 Tech Leaders
  c_juliana constant text := 'ArizMqA0S7uqalCJ05GTCQ';                -- Juliana Maruo (br)
  c_viva    constant text := '_eng3_real_36b_CURTIDA_VIVA_REMOVER_A_MAO';
  v_r uuid; v_viva uuid;
  v_j jsonb; v_j2 jsonb; v_load jsonb; v_act jsonb; v_st jsonb;
  v_out jsonb := '{}'::jsonb;
  v_ledger0 int; v_n int; v_n2 int; v_txt text; v_ts timestamptz; v_evt0 int;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _rot_res(name text, ok boolean, detail text) on commit drop;
  delete from _rot_res;

  -- ======================== ANTES DE COMECAR (roteiro) =====================
  select count(*) into v_n from public.ob_eng_routines where status = 'active';
  if v_n <> 0 then raise exception 'AMBIENTE IMPROPRIO: % rotina(s) ATIVAS.', v_n; end if;
  select count(*) into v_ledger0 from public.ob_eng_actions;
  -- linha de base dos avisos de ciclo de vida ao Discord. O corpo e {"mode":"event"} e NAO
  -- traz o id da rotina: a R09 so enxerga um disparo indevido por DELTA (review da 10.0, m6).
  select count(*) into v_evt0 from net.http_request_queue
   where url like '%/functions/v1/ob-engine-alert'
     and convert_from(body, 'UTF8')::jsonb = jsonb_build_object('mode', 'event');
  if not exists (select 1 from public.ob_campaigns where id = c_camp) then
    raise exception 'SETUP: a campanha % nao existe mais — escolha outra campanha LinkedIn viva', c_camp;
  end if;
  if not exists (select 1 from public.li_senders where unipile_account_id = c_juliana and active) then
    raise exception 'SETUP: a conta da Juliana nao esta ativa — escolha outro perfil BR ativo';
  end if;
  select id into v_viva from public.ob_eng_routines where name = c_viva;

  -- ============== §0 — os perfis, como a Fase 2 os mostra ==================
  select jsonb_agg(jsonb_build_object(
           'nome', s.display_name, 'mercado', s.market, 'ativa', s.active,
           'reacoes_por_dia', coalesce(s.daily_react_cap, 80),
           'nunca_semeada', s.read_tokens is null,
           'horario', coalesce(mc.business_tz, '?') || ' ' || mc.hour_start || 'h-' || mc.hour_end || 'h')
         order by s.active desc, s.market, s.display_name)
    into v_j
    from public.li_senders s left join public.li_market_config mc on mc.market = lower(s.market);
  v_out := v_out || jsonb_build_object('perfis', v_j);
  select count(*) filter (where s.active and s.read_tokens is null) into v_n from public.li_senders s;
  insert into _rot_res values ('R00 nenhum perfil ativo esta "nunca semeado" (a Fase 2 nao tem de avisar ninguem)',
    v_n = 0, format('ativos sem balde=%s', v_n));

  -- ===== passos 3-4: criar SIMULADO com a Juliana (BR) num publico US =======
  v_j := public.ob_eng_create_routine(p_name := 'Ensaio 10.0 - ICP3', p_market := 'us',
           p_reaction_type := 'linkedin_like', p_duration_days := 7, p_accounts := array[c_juliana],
           p_max_per_lead := 3, p_max_per_lead_per_day := 1, p_screen_enabled := true,
           p_backfill_recent := 1, p_source_campaign_id := c_camp,
           p_created_by := 'Ensaio da tarefa 10.0', p_dry_run := true);
  select count(*) into v_n from public.ob_eng_routines where name = 'Ensaio 10.0 - ICP3';
  insert into _rot_res values ('R03 perfil BR em publico US: a simulacao traz o AVISO-MERCADO e nao cria nada',
    (v_j->>'ok') = 'true' and v_n = 0
      and exists (select 1 from jsonb_array_elements_text(v_j->'avisos') a where a = 'contas_de_outro_mercado'),
    format('ok=%s avisos=%s criadas=%s', v_j->>'ok', v_j->>'avisos', v_n));
  v_out := v_out || jsonb_build_object('criar_simulado', jsonb_build_object(
             'avisos', v_j->'avisos', 'configuracao', v_j->'configuracao', 'contas', v_j->'contas'));

  -- ===== passo 5: "criei e esta parada" ====================================
  v_j := public.ob_eng_create_routine(p_name := 'Ensaio 10.0 - ICP3', p_market := 'us',
           p_reaction_type := 'linkedin_like', p_duration_days := 7, p_accounts := array[c_juliana],
           p_max_per_lead := 3, p_max_per_lead_per_day := 1, p_screen_enabled := true,
           p_backfill_recent := 1, p_source_campaign_id := c_camp,
           p_created_by := 'Ensaio da tarefa 10.0', p_dry_run := false);
  v_r := (v_j->>'routine_id')::uuid;
  select status, starts_at into v_txt, v_ts from public.ob_eng_routines where id = v_r;
  insert into _rot_res values ('R05 criada PARADA, sem data de inicio',
    v_txt = 'paused' and v_ts is null, format('%s starts_at=%s', v_txt, v_ts));

  -- ===== passo 6: a simulacao da carga com a campanha inteira ===============
  v_load := public.ob_eng_load_targets(v_r, null::uuid[], true);
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r;
  insert into _rot_res values ('R06 simulacao da carga fecha a conta (entrada = entram + ja estavam + de fora + inexistentes) sem gravar',
    (v_load->>'ok') = 'true' and v_load->>'origem' = 'campanha' and v_n = 0
      and (v_load->>'entrada')::int = (v_load->>'elegiveis')::int + (v_load->>'ja_no_alvo')::int
                                    + (v_load->>'suprimidos_total')::int + (v_load->>'lead_inexistente')::int,
    format('entrada=%s elegiveis=%s fora=%s', v_load->>'entrada', v_load->>'elegiveis', v_load->>'suprimidos_total'));
  v_out := v_out || jsonb_build_object('carga_simulada', v_load - 'distribuicao' - 'routine_id' - 'routine_name',
                                       'divisao', (select jsonb_agg(jsonb_build_object('perfil', d->>'display_name',
                                                   'pessoas', d->'nesta_rotina', 'mercado', d->>'market'))
                                                     from jsonb_array_elements(v_load->'distribuicao') d));

  -- ===== passo 7: "pode carregar" — o numero tem de ser o simulado ==========
  v_j := public.ob_eng_load_targets(v_r, null::uuid[], false);
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r and status = 'active';
  insert into _rot_res values ('R07 carga real = simulada, e o banco confirma',
    (v_j->>'criados')::int = (v_load->>'criados')::int and v_n = (v_j->>'criados')::int and v_n > 0,
    format('simulou=%s aplicou=%s banco=%s', v_load->>'criados', v_j->>'criados', v_n));

  -- ===== passo 8: "ativa" -> o RESUMO, sem ativar ===========================
  v_act := public.ob_eng_activate(v_r, true);
  select status into v_txt from public.ob_eng_routines where id = v_r;
  insert into _rot_res values ('R08a o resumo de seguranca e simulacao e traz tudo do bloco RESUMO-ATIVACAO',
    v_txt = 'paused' and (v_act->>'aplicou') = 'false'
      and (v_act#>>'{resumo,alvos_ativos}')::int = v_n
      and (v_act#>>'{resumo,irreversivel}') = 'true'
      and length(coalesce(v_act#>>'{resumo,aviso_irreversibilidade}', '')) > 60
      and (v_act#>>'{capacidade,alvos_alcancaveis_estimado}') is not null,
    format('%s alvos=%s alcance=%s', v_txt, v_act#>>'{resumo,alvos_ativos}', v_act#>>'{capacidade,alvos_alcancaveis_estimado}'));

  -- #105: o horario do resumo tem de vir do mercado da CONTA (br), nao da rotina (us).
  select mc.business_tz into v_txt
    from jsonb_array_elements(v_act#>'{resumo,contas}') c
    join public.li_market_config mc on mc.market = lower(c->>'market');
  insert into _rot_res values ('R08b o resumo traz o mercado da CONTA (br = Sao Paulo), distinto do rotulo da rotina (us): e dele que a linha Horario tem de sair',
    v_txt = 'America/Sao_Paulo' and (v_act#>>'{resumo,mercado_rotina}') = 'us', v_txt);

  insert into _rot_res values ('R08c alcance realista vs lista: o aviso de capacidade sai quando o alcance e menor',
    ((v_act#>>'{capacidade,alvos_alcancaveis_estimado}')::int < (v_act#>>'{resumo,alvos_ativos}')::int)
      = exists (select 1 from jsonb_array_elements_text(v_act->'avisos') a where a = 'capacidade_menor_que_alvos'),
    format('alcance=%s alvos=%s avisos=%s', v_act#>>'{capacidade,alvos_alcancaveis_estimado}',
           v_act#>>'{resumo,alvos_ativos}', v_act->>'avisos'));
  v_out := v_out || jsonb_build_object('resumo_ativacao', v_act->'resumo', 'capacidade', v_act->'capacidade',
                                       'avisos_ativacao', v_act->'avisos');

  -- ===== passo 9: "nao, ainda nao" — nada foi para o ar, nada foi avisado ====
  select count(*) into v_n  from public.ob_alert_log where split_part(alert_key, ':', 3) = v_r::text;
  select count(*) into v_n2 from net.http_request_queue
   where url like '%/functions/v1/ob-engine-alert'
     and convert_from(body, 'UTF8')::jsonb = jsonb_build_object('mode', 'event');
  insert into _rot_res values ('R09 depois do "nao": parada, sem evento de ciclo de vida e sem aviso novo na fila',
    (select status from public.ob_eng_routines where id = v_r) = 'paused' and v_n = 0 and v_n2 = v_evt0,
    format('eventos=%s avisos na fila %s->%s', v_n, v_evt0, v_n2));

  -- ===== passo 11: status de rotina sem reacao — "ainda nao ha dados" =======
  v_st := public.ob_eng_status(v_r);
  insert into _rot_res values ('R11 status sem reacao: zero reacoes, lista vazia e todo mundo em "sem reacao"',
    (v_st#>>'{volume,reacoes}')::int = 0 and jsonb_array_length(v_st->'detalhe_por_lead') = 0
      and (v_st#>>'{progresso,leads_sem_reacao}')::int = (v_act#>>'{resumo,alvos_ativos}')::int,
    format('reacoes=%s lista=%s sem_reacao=%s', v_st#>>'{volume,reacoes}',
           jsonb_array_length(v_st->'detalhe_por_lead'), v_st#>>'{progresso,leads_sem_reacao}'));

  -- ===== passo 12: "muda para 14 dias" — simula e mostra ====================
  v_j := public.ob_eng_edit_routine(p_routine_id := v_r, p_duration_days := 14, p_dry_run := true);
  insert into _rot_res values ('R12 editar duracao simulado: mostra 7 -> 14 e nao aplica',
    (v_j->>'aplicou') = 'false' and (v_j#>>'{mudancas,duracao_dias,para}')::int = 14
      and (select duration_days from public.ob_eng_routines where id = v_r) = 7,
    format('aplicou=%s mudancas=%s', v_j->>'aplicou', v_j->>'mudancas'));

  -- ===== passo 13: "para" — os dois gestos, e quantas reacoes ficam no ar =====
  v_j  := public.ob_eng_stop(v_r, true, 'pausar');
  v_j2 := public.ob_eng_stop(v_r, true, 'encerrar');
  insert into _rot_res values ('R13 parar simulado nos dois gestos: 0 reacoes no ar, pausar reversivel, encerrar nao',
    (v_j->>'reacoes_no_ar')::int = 0 and (v_j2->>'reacoes_no_ar')::int = 0
      and (v_j->>'reversivel') = 'true' and (v_j2->>'reversivel') = 'false'
      and (v_j->>'aplicou') = 'false' and (v_j2->>'aplicou') = 'false',
    format('no_ar=%s/%s reversivel pausar=%s encerrar=%s', v_j->>'reacoes_no_ar', v_j2->>'reacoes_no_ar',
           v_j->>'reversivel', v_j2->>'reversivel'));

  -- ===== passo 15: "religa" — e o MESMO resumo de novo ======================
  v_j := public.ob_eng_activate(v_r, true);
  insert into _rot_res values ('R15 religar devolve o resumo inteiro de novo, simulado',
    (v_j->>'aplicou') = 'false' and (v_j#>>'{resumo,alvos_ativos}') = (v_act#>>'{resumo,alvos_ativos}')
      and length(coalesce(v_j#>>'{resumo,aviso_irreversibilidade}', '')) > 60,
    format('aplicou=%s alvos=%s', v_j->>'aplicou', v_j#>>'{resumo,alvos_ativos}'));

  -- ===== passo 17: "desliga esse filtro" — o aviso que pede o "sim" a parte ===
  v_j := public.ob_eng_edit_routine(p_routine_id := v_r, p_screen_enabled := false, p_dry_run := true);
  insert into _rot_res values ('R17 desligar o filtro simulado traz o aviso de que nada sera conferido',
    (v_j->>'aplicou') = 'false'
      and exists (select 1 from jsonb_array_elements_text(v_j->'avisos') a where a = 'triagem_desligada_sem_barreira'),
    v_j->>'avisos');

  -- ===== passos 10/18: a lista de remocao manual da curtida VIVA do banco =====
  if v_viva is not null then
    v_st := public.ob_eng_status(v_viva);
    select count(*) into v_n
      from jsonb_array_elements(v_st->'detalhe_por_lead') d
      cross join lateral jsonb_array_elements(d->'publicacoes') p
      join public.ob_eng_actions a on a.routine_id = v_viva and a.post_id = p->>'post_id'
      join public.li_senders s on s.unipile_account_id = a.unipile_account_id
     where coalesce(p->>'post_url', '') like 'https://%' and p->>'conta_nome' = s.display_name;
    insert into _rot_res values ('R18 a curtida viva da 3.0 aparece com link e o perfil que CURTIU (do registro)',
      v_n >= 1, format('publicacoes conferidas=%s', v_n));
    v_out := v_out || jsonb_build_object('lista_remocao_manual_real', (
      select jsonb_agg(jsonb_build_object('pessoa', d->>'nome', 'publicacao', p->>'post_url',
                                          'quando', p->>'reagiu_em', 'perfil_que_curtiu', p->>'conta_nome'))
        from jsonb_array_elements(v_st->'detalhe_por_lead') d
        cross join lateral jsonb_array_elements(d->'publicacoes') p));
  else
    insert into _rot_res values ('R18 a curtida viva da 3.0 aparece com link e o perfil que CURTIU (do registro)',
      false, 'a rotina da curtida viva nao existe mais: o like foi removido a mao? atualize a asercao');
  end if;

  -- ===================== VERIFICACAO DO REGISTRO (roteiro) ==================
  select count(*) into v_n from public.ob_eng_actions;
  select count(*) into v_n2 from public.ob_eng_events where routine_id = v_r;
  insert into _rot_res values ('R19 nada foi curtido: o registro tem as mesmas linhas e a rotina de ensaio nenhum evento',
    v_n = v_ledger0 and v_n2 = 0, format('ledger %s -> %s, eventos=%s', v_ledger0, v_n, v_n2));

  -- ============================ PLACAR ======================================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _rot_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;
  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n') into v_msgs from _rot_res where not ok;
  raise exception E'PLACAR 10.2 (roteiro com dados reais, parado antes do "sim"): %/% PASS\nFALHAS:\n%\nDADOS PARA A CONVERSA:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)'), v_out::text;
end $roteiro$;
