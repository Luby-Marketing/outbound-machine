-- =============================================================================
-- 033_ob_engine_alerts_li_engage_v2_review.test.sql  |  Tarefa 8.0 (tratamento do review)
--   SUPERSEDE a suite da 032. Cobre as 4 condicoes novas do detector JA CORRIGIDAS
--   (C1 na 18; M1 e M2 na 15) e prova que 1-14, 16 e 17 nao foram tocadas.
--
-- COMO RODAR: cole o arquivo INTEIRO num execute_sql. Roda numa transacao que ABORTA
--   no fim (#51): o `raise exception` do placar desfaz tudo. Nada fica.
--   Fora da janela de manutencao: so toca contas, mercados e campanhas SINTETICAS
--   (prefixo `_t33`), e toda assercao filtra por elas.
--
-- AS TRES ASSERCOES QUE NASCERAM DO REVIEW:
--   * 14 e 15 — M1: UMA recusa abre, e a taxa geral (1/7 = 14%) nao abriria.
--   * 17 e 18 — M2: comentario 3/5 abre mesmo com 12 visitas boas diluindo (3/17 = 17,6%).
--   * 40      — C1: matricula que ACABOU de chegar ao passo depois de um `wait` de 3 dias,
--                numa campanha cujo registro esta fresco, NAO abre. Era o falso positivo
--                vermelho com diagnostico errado.
--
-- JANELA DA CONTA: o mercado sintetico e montado para que "agora" seja MEIO-DIA local
--   (Etc/GMT+N calculado na hora), com hour_start 9 - assim `ob_li_in_window` e true e
--   `horas_abertas` = 3 em QUALQUER hora UTC e em QUALQUER dia (days_mon_fri = false).
--
-- ⚠️ ob_enrollments tem UNIQUE(lead_id, campaign_id) — leads diferentes por campanha,
--    mas o MESMO lead pode aparecer em campanhas diferentes.
--
-- PLACAR DE FECHAMENTO: 50/50 (2026-09-21, rodado deste arquivo depois da 033).
-- =============================================================================

begin;

do $suite$
declare
  v_src text; v_a15 text; v_a16 text; v_a18 text;
  v_p15 int; v_p16 int; v_p18 int; v_recon text;
  v_off int; v_tz text; v_now timestamptz := now(); v_n int; v_txt text;
  v_res jsonb; v_eng uuid; v_pass int; v_fail int; v_lista text;
  v_c_act bigint; v_c_eng bigint; v_c_send bigint; v_c_camp bigint;
  c_campA uuid := '00000000-0000-4000-8000-0000000c3301';  -- cond. 16 e 17
  c_campC uuid := '00000000-0000-4000-8000-0000000c3303';  -- 18: registro PARADO -> abre
  c_campD uuid := '00000000-0000-4000-8000-0000000c3304';  -- 18: registro FRESCO -> C1
  c_campE uuid := '00000000-0000-4000-8000-0000000c3305';  -- 18: registro VAZIO -> limite
  c_campF uuid := '00000000-0000-4000-8000-0000000c3306';  -- 18: chave desligada
  c_seqA uuid := '00000000-0000-4000-8000-0000000f3301';
  c_seqC uuid := '00000000-0000-4000-8000-0000000f3303';
  c_seqD uuid := '00000000-0000-4000-8000-0000000f3304';
  c_seqE uuid := '00000000-0000-4000-8000-0000000f3305';
  c_seqF uuid := '00000000-0000-4000-8000-0000000f3306';
  c_stComA uuid := '00000000-0000-4000-8000-0000000a3301';
  c_stVisA uuid := '00000000-0000-4000-8000-0000000a3302';
  c_stComC uuid := '00000000-0000-4000-8000-0000000a3303';
  c_stVisC uuid := '00000000-0000-4000-8000-0000000a3304';
  c_stComD uuid := '00000000-0000-4000-8000-0000000a3305';
  c_stComE uuid := '00000000-0000-4000-8000-0000000a3306';
  c_stComF uuid := '00000000-0000-4000-8000-0000000a3307';
  c_lead uuid := '00000000-0000-4000-8000-0000000d3301';
  c_enr  uuid := '00000000-0000-4000-8000-0000000e3301';
begin
  create temp table _r(num text, ok boolean, msg text) on commit drop;
  create temp table _d(alert_key text, severity text, title text, detail text, notify boolean) on commit drop;

  select count(*) into v_c_act  from ob_activities;
  select count(*) into v_c_eng  from ob_li_engagements;
  select count(*) into v_c_send from li_senders;
  select count(*) into v_c_camp from ob_campaigns;

  -- ==========================================================================
  -- BLOCO A - o corpo vivo: 18 ramos; 1-14, 16 e 17 INTACTAS
  -- ==========================================================================
  select p.prosrc into v_src from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'ob_engine_alerts';

  v_a15 := E'\n  -- =========================================================================\n'
        || E'  -- 15) ENGAJAMENTO DE CAMPANHA - TAXA de falha dos passos novos em 2h - NOTIFICA\n';
  v_a16 := E'\n  -- =========================================================================\n'
        || E'  -- 16) ENGAJAMENTO DE CAMPANHA - comentario sem reconciliar ha >1h - NOTIFICA\n';
  v_a18 := E'\n  -- =========================================================================\n'
        || E'  -- 18) ENGAJAMENTO DE CAMPANHA - passo de curtir/comentar sem progresso - NOTIFICA\n';
  v_p15 := strpos(v_src, v_a15); v_p16 := strpos(v_src, v_a16); v_p18 := strpos(v_src, v_a18);

  insert into _r values ('01',
    (length(v_src) - length(replace(v_src, 'union all', ''))) / length('union all') = 17,
    'esperado 17 `union all` (18 ramos), achei ' ||
    ((length(v_src) - length(replace(v_src, 'union all', ''))) / length('union all'))::text);
  insert into _r values ('02', md5(v_src) = '684c0890f6a635647255adead89ef2ef',
    'md5 do corpo vivo = ' || md5(v_src));
  insert into _r values ('03', v_p15 > 0 and v_p16 > v_p15 and v_p18 > v_p16,
    'as tres ancoras existem e estao na ordem 15 < 16 < 18');

  -- PROVA REVERSA (#84): cortar 15-18 e devolver o `;` volta ao corpo de 14 condicoes
  if v_p15 > 0 then
    v_recon := left(v_src, v_p15 - 1);
    v_recon := left(v_recon, length(v_recon) - length(E'    )\n')) || E'    );\n';
    insert into _r values ('04', md5(v_recon) = 'b1671827d4046428c8588eaa578e4942',
      'prova reversa: md5 sem os ramos novos = ' || md5(v_recon));
  else
    insert into _r values ('04', false, 'sem ancora');
  end if;

  -- a 033 mexeu SO na 15 e na 18: a faixa 16+17 tem de ser byte a byte a mesma da 032
  insert into _r values ('05',
    v_p16 > 0 and v_p18 > v_p16
      and md5(substr(v_src, v_p16, v_p18 - v_p16)) = '651633b9e9d8a32354da1236a49c0d69',
    'a faixa das condicoes 16+17 nao foi tocada pela 033 (md5 '
    || coalesce(md5(substr(v_src, v_p16, greatest(v_p18 - v_p16, 0))), '?') || ')');

  insert into _r values ('06',
    (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname='public' and p.proname='ob_engine_alerts'
        and p.prosecdef and p.proconfig @> array['search_path=public']) = 1,
    'blindagem preservada (#117)');

  -- ==========================================================================
  -- FIXTURES
  -- ==========================================================================
  v_off := extract(hour from v_now at time zone 'UTC')::int - 12;
  v_tz  := 'Etc/GMT' || case when v_off >= 0 then '+' else '-' end || abs(v_off)::text;

  insert into li_market_config(market, business_tz, hour_start, hour_end, days_mon_fri, active,
                               discord_webhook_url, discord_template_comment)
  values ('_t33a', v_tz, 9, 18, false, true, 'https://discord.invalido/_t33a', '{text}'),
         ('_t33f', v_tz, 20, 23, false, true, 'https://discord.invalido/_t33f', '{text}');

  insert into li_senders(unipile_account_id, display_name, market, active, provider_id)
  select a, 'T33 ' || a, m, true, 'ACo_' || a
    from (values
      ('_t33_c4','_t33a'), ('_t33_c5a','_t33a'), ('_t33_c5b','_t33a'),
      ('_t33_c29','_t33a'), ('_t33_c30','_t33a'), ('_t33_noop','_t33a'),
      ('_t33_ind','_t33a'), ('_t33_1x429','_t33a'), ('_t33_dil','_t33a'), ('_t33_422','_t33a'),
      ('_t33_u59','_t33a'), ('_t33_u61','_t33a'), ('_t33_uupd','_t33a'),
      ('_t33_wv','_t33a'), ('_t33_wvf','_t33f'), ('_t33_wm','_t33a'), ('_t33_wm2','_t33a'),
      ('_t33_wa61','_t33a'), ('_t33_wa59','_t33a'), ('_t33_wab','_t33a'),
      ('_t33_ws24','_t33a'), ('_t33_ws25','_t33a'),
      ('_t33_p','_t33a'), ('_t33_pf','_t33f'), ('_t33_real','_t33a')
    ) as t(a, m);

  insert into ob_leads(id, first_name, last_name, linkedin_url)
  select ('00000000-0000-4000-8000-0000000d330' || i)::uuid,
         'T33', 'Teste ' || i, 'https://www.linkedin.com/in/_t33_lead' || i || '/'
    from generate_series(1, 9) i;

  insert into ob_campaigns(id, name, status, li_engagement_steps)
  values (c_campA, '_t33 campanha A', 'paused', false),
         (c_campC, '_t33 campanha PARADA', 'paused', false),
         (c_campD, '_t33 campanha SAUDAVEL', 'paused', false),
         (c_campE, '_t33 campanha SEM REGISTRO', 'paused', false),
         (c_campF, '_t33 campanha SEM CHAVE', 'paused', false);
  insert into ob_sequences(id, campaign_id, name, version, is_active)
  values (c_seqA, c_campA, '_t33 seq A', 'A', true), (c_seqC, c_campC, '_t33 seq C', 'A', true),
         (c_seqD, c_campD, '_t33 seq D', 'A', true), (c_seqE, c_campE, '_t33 seq E', 'A', true),
         (c_seqF, c_campF, '_t33 seq F', 'A', true);
  insert into ob_steps(id, sequence_id, sort_order, type, content, is_active)
  values (c_stComA, c_seqA, 1, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb, true),
         (c_stVisA, c_seqA, 2, 'linkedin_visit',        '{}'::jsonb, true),
         (c_stComC, c_seqC, 1, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb, true),
         (c_stVisC, c_seqC, 2, 'linkedin_visit',        '{}'::jsonb, true),
         (c_stComD, c_seqD, 1, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb, true),
         (c_stComE, c_seqE, 1, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb, true),
         (c_stComF, c_seqF, 1, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb, true);

  -- a chave so liga com a campanha pausada e sem matricula (trigger da 2.0, RF-19)
  update ob_campaigns set li_engagement_steps = true
   where id in (c_campA, c_campC, c_campD, c_campE);

  insert into ob_enrollments(id, lead_id, campaign_id, sequence_id, status,
                             assigned_linkedin_account, current_step_id, enrolled_at, launched_at)
  values (c_enr, c_lead, c_campA, c_seqA, 'active', '_t33_real', c_stVisA,
          v_now - interval '10 days', v_now - interval '10 days');
  update ob_campaigns set status = 'active'
   where id in (c_campA, c_campC, c_campD, c_campE, c_campF);

  -- ==========================================================================
  -- BLOCO B - condicao 15: li_engage_error (taxa POR ACAO; recusa abre na 1a)
  -- Payloads com a MESMA forma que ob_li_record_engagement escreve.
  -- ==========================================================================
  -- sucessos de COMENTARIO (denominador da acao 'comment')
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stComA, 'linkedin', 'li_post_commented',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                            'unipile_account_id', a, 'post_id', 'urn:li:activity:1'),
         v_now - interval '30 minutes'
    from (values ('_t33_c5a',4), ('_t33_c5b',3), ('_t33_c29',71), ('_t33_c30',70),
                 ('_t33_dil',2)) t(a,n),
         lateral generate_series(1, t.n);

  -- falhas de COMENTARIO, SEM noop (numerador e denominador da acao 'comment')
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stComA, 'linkedin', 'li_engage_failed',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                            'unipile_account_id', a, 'post_id', 'urn:li:activity:2',
                            'family', 'validacao', 'reason', 'li_engage:texto_reprovado'),
         v_now - interval '30 minutes'
    from (values ('_t33_c4',4), ('_t33_c5a',1), ('_t33_c5b',2), ('_t33_c29',29),
                 ('_t33_c30',30), ('_t33_dil',3)) t(a,n),
         lateral generate_series(1, t.n);

  -- sucessos de VISITA: e o diluente do M2 e do M1 (cota 30/dia, domina o denominador)
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stVisA, 'linkedin', 'li_profile_visited',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'visit',
                            'unipile_account_id', a),
         v_now - interval '30 minutes'
    from (values ('_t33_dil',12), ('_t33_1x429',6)) t(a,n),
         lateral generate_series(1, t.n);

  -- falhas COM noop (RF-15 / #93: nao sao tentativa, nem no numerador nem no denominador)
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stComA, 'linkedin', 'li_engage_failed',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                            'unipile_account_id', '_t33_noop', 'post_id', 'urn:li:activity:3',
                            'noop', 'invalid_post', 'family', 'contexto_post',
                            'reason', 'li_engage:post_indisponivel'),
         v_now - interval '30 minutes' from generate_series(1, 5);

  -- adiamento por conta INDISPONIVEL (conta_recusou=false): fora da taxa (decisao 4)
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stComA, 'linkedin', 'li_engage_deferred',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                            'unipile_account_id', '_t33_ind', 'post_id', 'urn:li:activity:4',
                            'classe', 'indisponivel', 'conta_recusou', false,
                            'status', 401, 'motivo', 'account_unavailable', 'trava_do_dia', true),
         v_now - interval '30 minutes' from generate_series(1, 5);

  -- M1: UM unico 429. A trava do dia impede que exista um segundo no mesmo dia/acao/conta,
  -- entao o limiar de 5 tentativas era inalcancavel para recusa.
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  values (c_enr, c_lead, c_campA, c_stComA, 'linkedin', 'li_engage_deferred',
          jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                             'unipile_account_id', '_t33_1x429', 'post_id', 'urn:li:activity:5',
                             'classe', 'recusou', 'conta_recusou', true,
                             'status', 429, 'type', 'errors/too_many_requests',
                             'motivo', 'limite_429', 'trava_do_dia', true),
          v_now - interval '30 minutes');

  -- 4xx de `type` desconhecido: abre na PRIMEIRA ocorrencia (decisoes 5 e 6)
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  values (c_enr, c_lead, c_campA, c_stComA, 'linkedin', 'li_engage_deferred',
          jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                             'unipile_account_id', '_t33_422', 'post_id', 'urn:li:activity:6',
                             'classe', '422_desconhecido', 'conta_recusou', true,
                             'status', 400, 'type', 'errors/quota_exhausted',
                             'motivo', '422_type_desconhecido',
                             'corpo', '{"type":"errors/quota_exhausted","title":"daily quota"}',
                             'trava_do_dia', true),
          v_now - interval '30 minutes');

  -- fora da janela de 2h: nao conta
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stComA, 'linkedin', 'li_engage_failed',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                            'unipile_account_id', '_t33_c4', 'post_id', 'urn:li:activity:7',
                            'reason', 'li_engage:antigo'),
         v_now - interval '3 hours' from generate_series(1, 20);

  delete from _d; insert into _d select * from ob_engine_alerts();

  insert into _r values ('07', not exists (select 1 from _d where alert_key = 'li_engage_error:_t33_c4'),
    'comentario 4/4 (100%) NAO abre: o limiar de 5 mata o "1 de 1"');
  insert into _r values ('08', not exists (select 1 from _d where alert_key = 'li_engage_error:_t33_c5a'),
    'comentario 1/5 (20%) NAO abre');
  insert into _r values ('09', exists (select 1 from _d where alert_key = 'li_engage_error:_t33_c5b'),
    'comentario 2/5 (40%) ABRE');
  insert into _r values ('10', not exists (select 1 from _d where alert_key = 'li_engage_error:_t33_c29'),
    'comentario 29/100 (29%) NAO abre');
  insert into _r values ('11', exists (select 1 from _d where alert_key = 'li_engage_error:_t33_c30'),
    'comentario 30/100 (30%) ABRE - o limiar e >=, nao >');
  insert into _r values ('12', not exists (select 1 from _d where alert_key = 'li_engage_error:_t33_noop'),
    'no-op excluido do numerador E do denominador (#93, RF-15)');
  insert into _r values ('13', not exists (select 1 from _d where alert_key = 'li_engage_error:_t33_ind'),
    'conta indisponivel (conta_recusou=false) NAO abre: ja tem o li_account_down (decisao 4)');

  -- M1
  insert into _r values ('14', exists (select 1 from _d where alert_key = 'li_engage_error:_t33_1x429'),
    'M1: UMA unica recusa (429) ABRE. A trava do dia poe reserved_count = cap cheio, entao '
    'nunca existe um segundo 429 no mesmo dia/acao/conta e o limiar de 5 era inalcancavel');
  select detail into v_txt from _d where alert_key = 'li_engage_error:_t33_1x429';
  insert into _r values ('15',
    v_txt like '%comment 1/1%' and v_txt like '%visit 0/6%' and v_txt like '%A CONTA RECUSOU%',
    'M1: e a RECUSA que abre, nao a taxa - a taxa geral seria 1/7 = 14%. detail = '
    || coalesce(v_txt,'(nulo)'));

  -- M2
  insert into _r values ('16', exists (select 1 from _d where alert_key = 'li_engage_error:_t33_dil'),
    'M2: comentario 3/5 (60%) ABRE mesmo com 12 visitas boas na mesma conta');
  select detail into v_txt from _d where alert_key = 'li_engage_error:_t33_dil';
  insert into _r values ('17',
    v_txt like '%comment 3/5 (60%%) <<%' and v_txt like '%visit 0/12 (0%%)%'
    and v_txt not like '%visit 0/12 (0%%) <<%',
    'M2: o detail marca SO a acao que estourou; a taxa geral seria 3/17 = 17,6% e nao abriria. '
    'detail = ' || coalesce(v_txt,'(nulo)'));

  insert into _r values ('18', exists (select 1 from _d where alert_key = 'li_engage_error:_t33_422'),
    'UM 4xx de type desconhecido abre na hora (decisao 5)');
  select detail into v_txt from _d where alert_key = 'li_engage_error:_t33_422';
  insert into _r values ('19',
    v_txt like '%status 400%' and v_txt like '%errors/quota_exhausted%' and v_txt like '%daily quota%',
    'o embed traz status REAL, type e corpo truncado (decisao 6): ' || coalesce(v_txt,'(nulo)'));

  insert into _r values ('20',
    (select count(*) from _d where alert_key like 'li_engage_error:_t33%') = 5,
    'uma linha por chave (#89): 5 contas abrem (c5b, c30, 1x429, dil, 422), achei '
    || (select count(*) from _d where alert_key like 'li_engage_error:_t33%')::text);
  insert into _r values ('21',
    (select bool_and(severity = 'error' and notify) from _d where alert_key like 'li_engage_error:_t33%'),
    'as linhas da 15 sao error e NOTIFICAM');

  -- ==========================================================================
  -- BLOCO C - condicao 16: li_comment_uncertain (nao mudou na 033)
  -- ==========================================================================
  insert into ob_li_engagements(action, campaign_id, enrollment_id, step_id, lead_id,
                                unipile_account_id, post_id, post_url, status,
                                comment_text, comment_language, payload, updated_at)
  values
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_u59', 'urn:li:activity:5901',
     'https://x/1', 'uncertain', 'texto', 'pt-BR',
     jsonb_build_object('incerto_desde', v_now - interval '59 minutes'), v_now - interval '59 minutes'),
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_u61', 'urn:li:activity:6101',
     'https://x/2', 'uncertain', 'texto', 'pt-BR',
     jsonb_build_object('incerto_desde', v_now - interval '61 minutes'), v_now - interval '61 minutes'),
    -- reconcile_miss reescreve a linha a cada busca: updated_at e AGORA, so incerto_desde conta
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_uupd', 'urn:li:activity:6201',
     'https://x/3', 'uncertain', 'texto', 'pt-BR',
     jsonb_build_object('incerto_desde', v_now - interval '5 hours',
                        'reconcile_buscas', 3, 'reconcile_ultima', v_now), v_now),
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_uupd', 'urn:li:activity:6202',
     'https://x/4', 'uncertain', 'texto', 'pt-BR',
     jsonb_build_object('incerto_desde', v_now - interval '4 hours'), v_now);

  delete from _d; insert into _d select * from ob_engine_alerts();

  insert into _r values ('22', not exists (select 1 from _d where alert_key = 'li_comment_uncertain:_t33_u59'),
    'incerto ha 59 min NAO abre');
  insert into _r values ('23', exists (select 1 from _d where alert_key = 'li_comment_uncertain:_t33_u61'),
    'incerto ha 61 min ABRE');
  insert into _r values ('24', exists (select 1 from _d where alert_key = 'li_comment_uncertain:_t33_uupd'),
    'ANCORA incerto_desde e nao updated_at: linha reescrita agora, incerta ha 5h, ABRE');
  insert into _r values ('25',
    (select count(*) from _d where alert_key = 'li_comment_uncertain:_t33_uupd') = 1,
    'uma linha por chave com 2 incertos na mesma conta');
  update ob_li_engagements set status = 'done', comment_id = 'c1', done_at = v_now
   where unipile_account_id = '_t33_u61';
  delete from _d; insert into _d select * from ob_engine_alerts();
  insert into _r values ('26', not exists (select 1 from _d where alert_key = 'li_comment_uncertain:_t33_u61'),
    'RECUPERA: reconciliado vira done e a chave some');

  -- ==========================================================================
  -- BLOCO D - condicao 17: li_comment_watch (nao mudou na 033)
  -- ==========================================================================
  insert into ob_li_engagements(action, campaign_id, enrollment_id, step_id, lead_id,
                                unipile_account_id, post_id, post_url, status, comment_id,
                                comment_text, comment_language, done_at,
                                watch_until, next_watch_at, lead_replied_at, reply_notified_at, payload)
  values
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_wv', 'urn:li:activity:7001', 'https://x/a',
     'done', 'cwv', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', v_now - interval '3 hours', null, null, '{}'::jsonb),
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_wvf', 'urn:li:activity:7002', 'https://x/b',
     'done', 'cwvf', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', v_now - interval '3 hours', null, null, '{}'::jsonb),
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_wm', 'urn:li:activity:7003', 'https://x/c',
     'done', 'cwm', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', v_now + interval '20 hours', null, null,
     jsonb_build_object('watch_despachos', 3, 'watch_leituras_provadas', 0)),
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_wm2', 'urn:li:activity:7004', 'https://x/d',
     'done', 'cwm2', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', v_now + interval '20 hours', null, null,
     jsonb_build_object('watch_despachos', 2, 'watch_leituras_provadas', 0)),
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_wa61', 'urn:li:activity:7005', 'https://x/e',
     'done', 'cwa61', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', null, v_now - interval '61 minutes', null,
     jsonb_build_object('resposta_detectada_em', v_now - interval '61 minutes')),
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_wa59', 'urn:li:activity:7006', 'https://x/f',
     'done', 'cwa59', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', null, v_now - interval '59 minutes', null,
     jsonb_build_object('resposta_detectada_em', v_now - interval '59 minutes')),
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_wab', 'urn:li:activity:7007', 'https://x/g',
     'done', 'cwab', 'texto', 'pt-BR', v_now - interval '5 days',
     v_now + interval '9 days', null, v_now - interval '4 days', null,
     jsonb_build_object('resposta_detectada_em', v_now - interval '4 days',
                        'aviso_abandonado', 'prazo', 'aviso_abandonado_em', v_now - interval '1 day')),
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_ws24', 'urn:li:activity:7008', 'https://x/h',
     'done', 'cws24', 'texto', 'pt-BR', v_now - interval '15 days',
     v_now - interval '1 day', null, null, null,
     jsonb_build_object('watch_encerrado', 'sem_leitura_provada',
                        'watch_encerrado_em', v_now - interval '2 hours')),
    ('comment', c_campA, c_enr, c_stComA, c_lead, '_t33_ws25', 'urn:li:activity:7009', 'https://x/i',
     'done', 'cws25', 'texto', 'pt-BR', v_now - interval '15 days',
     v_now - interval '1 day', null, null, null,
     jsonb_build_object('watch_encerrado', 'sem_leitura_provada',
                        'watch_encerrado_em', v_now - interval '25 hours'));

  delete from _d; insert into _d select * from ob_engine_alerts();

  insert into _r values ('27', exists (select 1 from _d where alert_key = 'li_comment_watch:_t33_wv'),
    'checagem vencida >2h com janela ABERTA abre');
  insert into _r values ('28', not exists (select 1 from _d where alert_key = 'li_comment_watch:_t33_wvf'),
    'a mesma com janela FECHADA nao abre');
  insert into _r values ('29', exists (select 1 from _d where alert_key = 'li_comment_watch:_t33_wm'),
    '3 despachos e ZERO leitura provada abre (unico sinal que pega o 502, #151)');
  insert into _r values ('30', not exists (select 1 from _d where alert_key = 'li_comment_watch:_t33_wm2'),
    '2 despachos ainda NAO abre');
  insert into _r values ('31', exists (select 1 from _d where alert_key = 'li_comment_watch:_t33_wa61'),
    'aviso pendente ha 61 min abre (RF-40)');
  insert into _r values ('32', not exists (select 1 from _d where alert_key = 'li_comment_watch:_t33_wa59'),
    'aviso pendente ha 59 min nao abre');
  insert into _r values ('33', not exists (select 1 from _d where alert_key = 'li_comment_watch:_t33_wab'),
    'aviso ABANDONADO nao abre (#151, #157)');
  insert into _r values ('34', exists (select 1 from _d where alert_key = 'li_comment_watch:_t33_ws24'),
    'agenda sem_leitura_provada ha 2h abre');
  insert into _r values ('35', not exists (select 1 from _d where alert_key = 'li_comment_watch:_t33_ws25'),
    'a mesma ha 25h NAO abre (janela de 24h faz recuperar)');

  -- ==========================================================================
  -- BLOCO E - condicao 18: li_engage_sem_progresso, com a ancora CORRIGIDA (C1)
  -- ==========================================================================
  -- ⚠️ as matriculas ENTRAM PRIMEIRO: ob_li_engagements tem FK para ob_enrollments
  insert into ob_enrollments(id, lead_id, campaign_id, sequence_id, status,
                             assigned_linkedin_account, current_step_id, enrolled_at, launched_at)
  -- (a) parada ha 5h em passo de COMENTAR, sem NENHUMA linha, janela aberta -> ABRE
  values ('00000000-0000-4000-8000-0000000e3303', '00000000-0000-4000-8000-0000000d3303'::uuid,
          c_campC, c_seqC, 'active', '_t33_p', c_stComC, v_now - interval '9 days', v_now - interval '9 days'),
  -- (b) mesma coisa, mas COM linha no ledger: o caminho normal (desistencia/vaga) cuida
         ('00000000-0000-4000-8000-0000000e3302', '00000000-0000-4000-8000-0000000d3302'::uuid,
          c_campC, c_seqC, 'active', '_t33_p', c_stComC, v_now - interval '9 days', v_now - interval '9 days'),
  -- (c) passo de VISITA -> nao conta (a visita cria a linha no mesmo tick, #144)
         ('00000000-0000-4000-8000-0000000e3304', '00000000-0000-4000-8000-0000000d3304'::uuid,
          c_campC, c_seqC, 'active', '_t33_p', c_stVisC, v_now - interval '9 days', v_now - interval '9 days'),
  -- (d) janela da conta FECHADA -> nao conta
         ('00000000-0000-4000-8000-0000000e3305', '00000000-0000-4000-8000-0000000d3305'::uuid,
          c_campC, c_seqC, 'active', '_t33_pf', c_stComC, v_now - interval '9 days', v_now - interval '9 days'),
  -- (e) A MATRICULA DO C1: acabou de chegar ao passo depois de um `wait` de 3 dias.
  --     Sem linha, e o ultimo evento dela e o convite de 3 dias atras. Na versao anterior
  --     isso abria "PARADA ha 72h"; agora o relogio e o da CAMPANHA, que gravou ha 10 min.
         ('00000000-0000-4000-8000-0000000e3307', '00000000-0000-4000-8000-0000000d3307'::uuid,
          c_campD, c_seqD, 'active', '_t33_p', c_stComD, v_now - interval '9 days', v_now - interval '9 days'),
         ('00000000-0000-4000-8000-0000000e3306', '00000000-0000-4000-8000-0000000d3306'::uuid,
          c_campD, c_seqD, 'active', '_t33_p', c_stComD, v_now - interval '9 days', v_now - interval '9 days'),
  -- (f) registro VAZIO, matricula parada -> limite conhecido, NAO abre
         ('00000000-0000-4000-8000-0000000e3308', '00000000-0000-4000-8000-0000000d3308'::uuid,
          c_campE, c_seqE, 'active', '_t33_p', c_stComE, v_now - interval '9 days', v_now - interval '9 days'),
  -- (g) chave DESLIGADA -> nunca abre (RF-19)
         ('00000000-0000-4000-8000-0000000e3309', '00000000-0000-4000-8000-0000000d3309'::uuid,
          c_campF, c_seqF, 'active', '_t33_p', c_stComF, v_now - interval '9 days', v_now - interval '9 days');

  -- campC: registro PARADO ha 5h (uma linha antiga, de outra matricula, segura o relogio).
  -- campD: registro FRESCO (10 min) - a campanha esta saudavel e gravando.
  insert into ob_li_engagements(action, campaign_id, enrollment_id, step_id, lead_id,
                                unipile_account_id, post_id, post_url, status,
                                comment_text, comment_language, created_at, updated_at)
  values ('comment', c_campC, '00000000-0000-4000-8000-0000000e3302',
          c_stComC, '00000000-0000-4000-8000-0000000d3302'::uuid,
          '_t33_p', 'urn:li:activity:8001', 'https://x/c1', 'ready', 'texto', 'pt-BR',
          v_now - interval '5 hours', v_now - interval '5 hours'),
         ('comment', c_campD, '00000000-0000-4000-8000-0000000e3306',
          c_stComD, '00000000-0000-4000-8000-0000000d3306'::uuid,
          '_t33_p', 'urn:li:activity:8002', 'https://x/d1', 'ready', 'texto', 'pt-BR',
          v_now - interval '10 minutes', v_now - interval '10 minutes');

  -- o ultimo evento da matricula do C1: um convite de 3 dias atras (a cadencia normal)
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  values ('00000000-0000-4000-8000-0000000e3307', '00000000-0000-4000-8000-0000000d3307'::uuid,
          c_campD, c_stComD, 'linkedin', 'li_invite_sent', '{}'::jsonb, v_now - interval '3 days');

  delete from _d; insert into _d select * from ob_engine_alerts();

  insert into _r values ('36', exists (select 1 from _d where alert_key = 'li_engage_sem_progresso:' || c_campC::text),
    'campanha que nao grava NADA no registro ha 5h, com matricula parada em comentar: ABRE');
  select detail into v_txt from _d where alert_key = 'li_engage_sem_progresso:' || c_campC::text;
  insert into _r values ('37', v_txt like '%1 matricula(s)%' and v_txt like '%ha 5h%',
    'so UMA matricula entra (com linha / visita / janela fechada ficam de fora) e o relogio e o '
    'da campanha: ' || coalesce(v_txt,'(nulo)'));
  insert into _r values ('38', not exists (select 1 from _d where alert_key = 'li_engage_sem_progresso:' || c_campE::text),
    'LIMITE CONHECIDO: campanha que NUNCA gravou nada no registro nao abre (l.ultimo is null)');
  insert into _r values ('39', not exists (select 1 from _d where alert_key = 'li_engage_sem_progresso:' || c_campF::text),
    'campanha SEM a chave nunca abre (RF-19)');

  -- ★ A ASSERCAO DO C1 ★
  insert into _r values ('40', not exists (select 1 from _d where alert_key = 'li_engage_sem_progresso:' || c_campD::text),
    'C1: matricula que ACABOU de chegar ao passo depois de um wait de 3 dias, sem linha e com o '
    'ultimo evento ha 72h, NAO abre porque a CAMPANHA gravou ha 10 min. Antes da 033 isso abria '
    '"parada ha 72h" com diagnostico errado');

  -- recupera quando a campanha volta a gravar
  update ob_li_engagements set updated_at = v_now
   where campaign_id = c_campC and post_id = 'urn:li:activity:8001';
  delete from _d; insert into _d select * from ob_engine_alerts();
  insert into _r values ('41', not exists (select 1 from _d where alert_key = 'li_engage_sem_progresso:' || c_campC::text),
    'RECUPERA: a campanha volta a gravar no registro e a chave some');

  -- ==========================================================================
  -- BLOCO F - o payload real do produtor, e o ciclo do pipeline
  -- ==========================================================================
  -- (#77, #115) evento pelo CAMINHO REAL: ob_li_record_engagement com o corpo que a edge
  -- manda no adiamento por 429 (cenario `like_limite_429` de ob-li-engage.ledger-bodies.json)
  v_res := ob_li_record_engagement(null, 'queued', jsonb_build_object(
             'action', 'like', 'campaign_id', c_campA, 'enrollment_id', c_enr,
             'step_id', c_stComA, 'lead_id', c_lead, 'unipile_account_id', '_t33_real',
             'post_id', 'urn:li:activity:9001',
             'post_url', 'https://www.linkedin.com/feed/update/urn:li:activity:9001/',
             'posted_at', v_now - interval '2 days', 'reaction_type', 'linkedin_like'));
  v_eng := (v_res->>'engagement_id')::uuid;
  perform ob_li_record_engagement(v_eng, 'in_flight', '{}'::jsonb);
  perform ob_li_record_engagement(v_eng, 'requeue', jsonb_build_object(
             'reason', 'li_engage:limite_429',
             'adiamento', jsonb_build_object('classe','recusou','status',429,
               'type','errors/too_many_requests','motivo','limite_429','grita',false,
               'corpo','{"type":"errors/too_many_requests"}')));

  select payload into v_res from ob_activities
   where event_type = 'li_engage_deferred' and payload->>'unipile_account_id' = '_t33_real'
   order by created_at desc limit 1;
  insert into _r values ('42', v_res is not null and v_res ? 'unipile_account_id'
      and v_res ? 'conta_recusou' and v_res ? 'classe' and v_res ? 'action',
    'o payload REAL do produtor tem as 4 chaves que a 15 le (inclusive `action`, que a 033 passou '
    'a usar para separar a taxa): '
    || coalesce((select string_agg(k, ',' order by k) from jsonb_object_keys(v_res) k), '(nulo)'));
  insert into _r values ('43', v_res->>'conta_recusou' = 'true' and v_res->>'action' = 'like',
    'conta_recusou vem como texto `true` e action como `like` - exatamente o que a 15 compara');
  insert into _r values ('44',
    exists (select 1 from ob_engine_alerts() where alert_key = 'li_engage_error:_t33_real'),
    'e essa UNICA recusa REAL, escrita pelo produtor de verdade, ja abre o alerta sozinha '
    '(o M1 provado de ponta a ponta, e nao so com insert direto)');

  -- ciclo do pipeline: abre -> nao repete -> recupera, na chave sintetica
  delete from ob_alert_state where alert_key like '%_t33%';
  perform ob_engine_alert_reconcile();
  select count(*) into v_n from ob_alert_state where alert_key = 'li_engage_error:_t33_1x429';
  insert into _r values ('45', v_n = 1, 'ABRE: a chave entrou em ob_alert_state');
  select count(*) into v_n from ob_alert_log
   where alert_key = 'li_engage_error:_t33_1x429' and transition = 'open';
  insert into _r values ('46', v_n = 1, 'e registrou UMA transicao open');
  perform ob_engine_alert_reconcile();
  select count(*) into v_n from ob_alert_log
   where alert_key = 'li_engage_error:_t33_1x429' and transition = 'open';
  insert into _r values ('47', v_n = 1, 'NAO REPETE no segundo reconcile');
  delete from ob_activities where payload->>'unipile_account_id' = '_t33_1x429';
  perform ob_engine_alert_reconcile();
  select count(*) into v_n from ob_alert_state where alert_key = 'li_engage_error:_t33_1x429';
  insert into _r values ('48', v_n = 0, 'RECUPERA: sumindo a causa, a chave sai de ob_alert_state');
  select count(*) into v_n from ob_alert_log
   where alert_key = 'li_engage_error:_t33_1x429' and transition = 'recover';
  insert into _r values ('49', v_n = 1, 'e registrou a transicao recover ("voltou")');

  delete from _d; insert into _d select * from ob_engine_alerts();
  select count(*) into v_n from (select alert_key from _d group by alert_key having count(*) > 1) x;
  insert into _r values ('50', v_n = 0,
    'NENHUMA chave duplicada no detector inteiro (18 ramos) - duas linhas com a mesma chave '
    'derrubam o ciclo do motor inteiro (#89)');

  -- ==========================================================================
  -- PLACAR
  -- ==========================================================================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _r;
  select string_agg(num || ') ' || msg, E'\n  ' order by num) into v_lista from _r where not ok;
  raise notice '=====================================================================';
  raise notice 'PLACAR 033: %/% PASS', v_pass, v_pass + v_fail;
  if v_fail > 0 then raise notice 'FALHARAM:%', E'\n  ' || v_lista; end if;
  raise notice 'guarda: ob_activities +% | ob_li_engagements +% | li_senders +% | ob_campaigns +%',
    (select count(*) from ob_activities) - v_c_act,
    (select count(*) from ob_li_engagements) - v_c_eng,
    (select count(*) from li_senders) - v_c_send,
    (select count(*) from ob_campaigns) - v_c_camp;
  raise notice '=====================================================================';
  raise exception 'SUITE 033 ENCERRADA COM ROLLBACK (placar %/%)', v_pass, v_pass + v_fail;
end
$suite$;

rollback;
