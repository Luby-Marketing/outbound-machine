-- =============================================================================
-- ⚠️⚠️ SUPERADA PELA `033_ob_engine_alerts_li_engage_v2_review.test.sql`. NAO E REGRESSAO. ⚠️⚠️
--
--   Esta suite fixa, na assercao 02, o corpo `b8a9f22c2f0b68f345e471a0580bfe4f` do
--   ob_engine_alerts() — que MORREU em 2026-09-21, quando o review da 8.0 aplicou a migration
--   `033` e reescreveu as condicoes 15 e 18 (taxa por (conta, acao); ancora no relogio do
--   registro da campanha). O corpo vivo desde entao e `684c0890f6a635647255adead89ef2ef`.
--   Rodando hoje ela da **40/44** — e esta CERTA em dar: as assercoes 02, 08, 09, 34 e 36
--   descrevem o comportamento anterior, de proposito.
--
--   Quem vale e a `033`: 50/50 contra o corpo atual, com as MESMAS provas estruturais (os 17
--   `union all`, o md5 do corpo vivo, as ancoras das condicoes 15/16/18, a prova reversa de
--   volta a `b1671827…` e a blindagem #117) mais as tres assercoes nascidas do review.
--   Nenhuma cobertura se perdeu. Esta fica como REGISTRO HISTORICO do que a 8.0 entregou.
--
--   (O cabecalho abaixo diz que o placar sai nos logs como `%PLACAR 032%`. Nao sai: o placar
--   dela e o texto da excecao `SUITE 032 ENCERRADA COM ROLLBACK (placar N/M)`.)
-- =============================================================================
-- 032_ob_engine_alerts_li_engage.test.sql  |  Tarefa 8.0 (prd-comentarios-linkedin)
--   Suite das QUATRO condicoes novas do detector ob_engine_alerts():
--     15) li_engage_error:<conta>          - taxa de falha dos passos novos em 2h
--     16) li_comment_uncertain:<conta>     - comentario sem reconciliar ha >1h
--     17) li_comment_watch:<conta>         - leitura das respostas parada (m7 da 6.0)
--     18) li_engage_sem_progresso:<camp>   - preparo que nao progride (decisao 10a)
--   + a prova de que as 14 condicoes ANTERIORES nao mudaram (assercao 04).
--
-- COMO RODAR: cole o arquivo INTEIRO num execute_sql. Roda numa transacao que ABORTA
--   no fim (#51): o `raise exception` do placar desfaz tudo. Nada fica. O placar sai
--   na mensagem da propria excecao, e tambem nos logs do Postgres (`%PLACAR 032%`).
--
-- PODE RODAR FORA DA JANELA DE MANUTENCAO: so toca contas, mercados e campanhas
--   SINTETICAS (prefixo `_t32`), e toda assercao filtra por essas chaves. As 14
--   condicoes anteriores nao sao exercitadas aqui - quem faz isso e a regressao
--   completa (012, 014, 016, motor/ob_engine_alerts_campanha_parada.test.sql).
--
-- FIXTURE ALCANCAVEL PELO PRODUTOR (#77, #115): as assercoes 38 e 39 geram o evento
--   pelo CAMINHO REAL (ob_li_record_engagement com o corpo que a edge manda no 429,
--   cenario `like_limite_429` de ob-li-engage.ledger-bodies.json) e provam que o
--   payload que a condicao 15 le e o payload que a producao escreve. O resto usa
--   insert direto com a MESMA forma, para controlar contagem e relogio.
--
-- JANELA DA CONTA: o mercado sintetico e montado para que "agora" seja MEIO-DIA local
--   (Etc/GMT+N calculado na hora), com hour_start 9. Assim `ob_li_in_window` e true e
--   `horas_abertas` = 3 em QUALQUER hora UTC e em QUALQUER dia (days_mon_fri = false).
--   Sem isso a suite so passaria em parte do dia.
--
-- ⚠️ ob_enrollments tem UNIQUE(lead_id, campaign_id): cada matricula do BLOCO E tem o
--    seu proprio lead (d3201..d3208).
--
-- PLACAR DE FECHAMENTO: 45/45 (2026-09-21, rodado deste arquivo depois da 032).
-- =============================================================================

begin;

do $suite$
declare
  v_src text; v_anchor text; v_pos int; v_cabeca text; v_recon text;
  v_off int; v_tz text; v_now timestamptz := now(); v_n int; v_txt text;
  v_res jsonb; v_eng uuid; v_pass int; v_fail int; v_lista text;
  v_c_act bigint; v_c_eng bigint; v_c_send bigint; v_c_camp bigint;
  c_campA uuid := '00000000-0000-4000-8000-0000000c3201';
  c_campB uuid := '00000000-0000-4000-8000-0000000c3202';
  c_seqA  uuid := '00000000-0000-4000-8000-0000000f3201';
  c_seqB  uuid := '00000000-0000-4000-8000-0000000f3202';
  c_stpComA uuid := '00000000-0000-4000-8000-0000000a3201';
  c_stpVisA uuid := '00000000-0000-4000-8000-0000000a3202';
  c_stpComB uuid := '00000000-0000-4000-8000-0000000a3203';
  c_lead uuid := '00000000-0000-4000-8000-0000000d3201';
  c_enr  uuid := '00000000-0000-4000-8000-0000000e3201';
begin
  create temp table _r(num text, ok boolean, msg text) on commit drop;
  create temp table _d(alert_key text, severity text, title text, detail text, notify boolean) on commit drop;

  select count(*) into v_c_act  from ob_activities;
  select count(*) into v_c_eng  from ob_li_engagements;
  select count(*) into v_c_send from li_senders;
  select count(*) into v_c_camp from ob_campaigns;

  -- ==========================================================================
  -- BLOCO A - o corpo vivo: 18 ramos, e as 14 anteriores INTACTAS
  -- ==========================================================================
  select p.prosrc into v_src from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'ob_engine_alerts';

  insert into _r values ('01',
    (length(v_src) - length(replace(v_src, 'union all', ''))) / length('union all') = 17,
    'esperado 17 `union all` (18 ramos), achei ' ||
    ((length(v_src) - length(replace(v_src, 'union all', ''))) / length('union all'))::text);
  insert into _r values ('02', md5(v_src) = 'b8a9f22c2f0b68f345e471a0580bfe4f',
    'md5 do corpo vivo = ' || md5(v_src));

  -- PROVA REVERSA (#84): recortando os ramos 15-18 e devolvendo o `;` terminador, volta
  -- EXATAMENTE o corpo de 14 condicoes aplicado em 2026-09-14. E a prova de que a
  -- reescrita nao encostou em nenhuma das anteriores.
  v_anchor := E'\n  -- =========================================================================\n'
           || E'  -- 15) ENGAJAMENTO DE CAMPANHA - TAXA de falha dos passos novos em 2h - NOTIFICA\n';
  v_pos := strpos(v_src, v_anchor);
  insert into _r values ('03', v_pos > 0, 'ancora do ramo 15 encontrada');
  if v_pos > 0 then
    v_cabeca := left(v_src, v_pos - 1);
    v_recon  := left(v_cabeca, length(v_cabeca) - length(E'    )\n')) || E'    );\n';
    insert into _r values ('04', md5(v_recon) = 'b1671827d4046428c8588eaa578e4942',
      'prova reversa: md5 sem os ramos novos = ' || md5(v_recon));
  else
    insert into _r values ('04', false, 'sem ancora');
  end if;
  insert into _r values ('05',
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
  values ('_t32a', v_tz, 9, 18, false, true, 'https://discord.invalido/_t32a', '{text}'),
         ('_t32f', v_tz, 20, 23, false, true, 'https://discord.invalido/_t32f', '{text}');

  -- uma conta por caso: assim UMA chamada ao detector cobre varios limiares de uma vez
  insert into li_senders(unipile_account_id, display_name, market, active, provider_id)
  select a, 'T32 ' || a, m, true, 'ACo_' || a
    from (values
      ('_t32_e4','_t32a'), ('_t32_e5a','_t32a'), ('_t32_e5b','_t32a'),
      ('_t32_e29','_t32a'), ('_t32_e30','_t32a'), ('_t32_noop','_t32a'),
      ('_t32_ind','_t32a'), ('_t32_429','_t32a'), ('_t32_422','_t32a'),
      ('_t32_u59','_t32a'), ('_t32_u61','_t32a'), ('_t32_uupd','_t32a'),
      ('_t32_wv','_t32a'), ('_t32_wvf','_t32f'), ('_t32_wm','_t32a'), ('_t32_wm2','_t32a'),
      ('_t32_wa61','_t32a'), ('_t32_wa59','_t32a'), ('_t32_wab','_t32a'),
      ('_t32_ws24','_t32a'), ('_t32_ws25','_t32a'),
      ('_t32_p1','_t32a'), ('_t32_p2','_t32a'), ('_t32_pf','_t32f'), ('_t32_real','_t32a')
    ) as t(a, m);

  -- ob_enrollments tem UNIQUE(lead_id, campaign_id): cada matricula precisa do seu lead
  insert into ob_leads(id, first_name, last_name, linkedin_url)
  select ('00000000-0000-4000-8000-0000000d320' || i)::uuid,
         'T32', 'Teste ' || i, 'https://www.linkedin.com/in/_t32_lead' || i || '/'
    from generate_series(1, 8) i;

  insert into ob_campaigns(id, name, status, li_engagement_steps)
  values (c_campA, '_t32 campanha COM chave', 'paused', false),
         (c_campB, '_t32 campanha SEM chave', 'paused', false);
  insert into ob_sequences(id, campaign_id, name, version, is_active)
  values (c_seqA, c_campA, '_t32 seq A', 'A', true),
         (c_seqB, c_campB, '_t32 seq B', 'A', true);
  insert into ob_steps(id, sequence_id, sort_order, type, content, is_active)
  values (c_stpComA, c_seqA, 1, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb, true),
         (c_stpVisA, c_seqA, 2, 'linkedin_visit',        '{}'::jsonb,                   true),
         (c_stpComB, c_seqB, 1, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb, true);

  -- a chave so liga com a campanha pausada e sem matricula (trigger da 2.0, RF-19):
  -- e exatamente a ordem real de montagem. Depois disso o status pode mudar.
  update ob_campaigns set li_engagement_steps = true where id = c_campA;
  insert into ob_enrollments(id, lead_id, campaign_id, sequence_id, status,
                             assigned_linkedin_account, current_step_id, enrolled_at, launched_at)
  values (c_enr, c_lead, c_campA, c_seqA, 'active', '_t32_real', c_stpVisA,
          v_now - interval '10 days', v_now - interval '10 days');
  update ob_campaigns set status = 'active' where id in (c_campA, c_campB);

  -- ==========================================================================
  -- BLOCO B - condicao 15: li_engage_error
  -- Eventos com a MESMA forma de payload que ob_li_record_engagement escreve.
  -- ==========================================================================
  -- sucesso (entra so no denominador)
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stpComA, 'linkedin', 'li_post_liked',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'like',
                            'unipile_account_id', a, 'post_id', 'urn:li:activity:1'),
         v_now - interval '30 minutes'
    from (values ('_t32_e5a',4), ('_t32_e5b',3), ('_t32_e29',71), ('_t32_e30',70)) t(a,n),
         lateral generate_series(1, t.n);

  -- falhas SEM noop (contam no numerador e no denominador)
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stpComA, 'linkedin', 'li_engage_failed',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                            'unipile_account_id', a, 'post_id', 'urn:li:activity:2',
                            'family', 'validacao', 'reason', 'li_engage:texto_reprovado'),
         v_now - interval '30 minutes'
    from (values ('_t32_e4',4), ('_t32_e5a',1), ('_t32_e5b',2), ('_t32_e29',29), ('_t32_e30',30)) t(a,n),
         lateral generate_series(1, t.n);

  -- falhas COM noop (RF-15 / #93: nao sao tentativa, nem no numerador nem no denominador)
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stpComA, 'linkedin', 'li_engage_failed',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                            'unipile_account_id', '_t32_noop', 'post_id', 'urn:li:activity:3',
                            'noop', 'invalid_post', 'family', 'contexto_post',
                            'reason', 'li_engage:post_indisponivel'),
         v_now - interval '30 minutes' from generate_series(1, 5);

  -- adiamento por conta INDISPONIVEL (conta_recusou=false): fora da taxa (decisao 4)
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stpComA, 'linkedin', 'li_engage_deferred',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                            'unipile_account_id', '_t32_ind', 'post_id', 'urn:li:activity:4',
                            'classe', 'indisponivel', 'conta_recusou', false,
                            'status', 401, 'motivo', 'account_unavailable', 'trava_do_dia', true),
         v_now - interval '30 minutes' from generate_series(1, 5);

  -- adiamento por conta que RECUSOU (429): conta como falha E como tentativa
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stpComA, 'linkedin', 'li_engage_deferred',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                            'unipile_account_id', '_t32_429', 'post_id', 'urn:li:activity:5',
                            'classe', 'recusou', 'conta_recusou', true,
                            'status', 429, 'type', 'errors/too_many_requests',
                            'motivo', 'limite_429', 'trava_do_dia', true),
         v_now - interval '30 minutes' from generate_series(1, 5);

  -- UM 4xx de `type` desconhecido: abre na PRIMEIRA ocorrencia (decisoes 5 e 6)
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  values (c_enr, c_lead, c_campA, c_stpComA, 'linkedin', 'li_engage_deferred',
          jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                             'unipile_account_id', '_t32_422', 'post_id', 'urn:li:activity:6',
                             'classe', '422_desconhecido', 'conta_recusou', true,
                             'status', 400, 'type', 'errors/quota_exhausted',
                             'motivo', '422_type_desconhecido',
                             'corpo', '{"type":"errors/quota_exhausted","title":"daily quota"}',
                             'trava_do_dia', true),
          v_now - interval '30 minutes');

  -- fora da janela de 2h: nao conta
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  select c_enr, c_lead, c_campA, c_stpComA, 'linkedin', 'li_engage_failed',
         jsonb_build_object('engagement_id', gen_random_uuid(), 'action', 'comment',
                            'unipile_account_id', '_t32_e4', 'post_id', 'urn:li:activity:7',
                            'reason', 'li_engage:antigo'),
         v_now - interval '3 hours' from generate_series(1, 20);

  delete from _d; insert into _d select * from ob_engine_alerts();

  insert into _r values ('06', not exists (select 1 from _d where alert_key = 'li_engage_error:_t32_e4'),
    '4 tentativas / 4 falhas (100%) NAO abre: limiar de 5');
  insert into _r values ('07', not exists (select 1 from _d where alert_key = 'li_engage_error:_t32_e5a'),
    '5 tentativas / 1 falha (20%) NAO abre');
  insert into _r values ('08', exists (select 1 from _d where alert_key = 'li_engage_error:_t32_e5b'),
    '5 tentativas / 2 falhas (40%) ABRE');
  insert into _r values ('09', not exists (select 1 from _d where alert_key = 'li_engage_error:_t32_e29'),
    '29% NAO abre');
  insert into _r values ('10', exists (select 1 from _d where alert_key = 'li_engage_error:_t32_e30'),
    '30% ABRE (limiar e >=, nao >)');
  insert into _r values ('11', not exists (select 1 from _d where alert_key = 'li_engage_error:_t32_noop'),
    'no-op excluido (#93, RF-15)');
  insert into _r values ('12', not exists (select 1 from _d where alert_key = 'li_engage_error:_t32_ind'),
    'conta indisponivel NAO abre (decisao 4)');
  insert into _r values ('13', exists (select 1 from _d where alert_key = 'li_engage_error:_t32_429'),
    'limite 429 adiado ABRE (#87)');
  insert into _r values ('14', exists (select 1 from _d where alert_key = 'li_engage_error:_t32_422'),
    'UM 4xx de type desconhecido abre na hora (decisao 5)');
  select detail into v_txt from _d where alert_key = 'li_engage_error:_t32_422';
  insert into _r values ('15',
    v_txt like '%status 400%' and v_txt like '%errors/quota_exhausted%' and v_txt like '%daily quota%',
    'embed traz status REAL, type e corpo: ' || coalesce(v_txt,'(nulo)'));
  insert into _r values ('16',
    (select count(*) from _d where alert_key like 'li_engage_error:_t32%') = 4,
    'uma linha por chave (#89): achei '
    || (select count(*) from _d where alert_key like 'li_engage_error:_t32%')::text);
  insert into _r values ('17',
    (select bool_and(severity = 'error' and notify) from _d where alert_key like 'li_engage_error:_t32%'),
    'error + notify');

  -- ==========================================================================
  -- BLOCO C - condicao 16: li_comment_uncertain
  -- ==========================================================================
  insert into ob_li_engagements(action, campaign_id, enrollment_id, step_id, lead_id,
                                unipile_account_id, post_id, post_url, status,
                                comment_text, comment_language, payload, updated_at)
  values
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_u59', 'urn:li:activity:5901',
     'https://x/1', 'uncertain', 'texto', 'pt-BR',
     jsonb_build_object('incerto_desde', v_now - interval '59 minutes'), v_now - interval '59 minutes'),
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_u61', 'urn:li:activity:6101',
     'https://x/2', 'uncertain', 'texto', 'pt-BR',
     jsonb_build_object('incerto_desde', v_now - interval '61 minutes'), v_now - interval '61 minutes'),
    -- a linha que pega o bug classico: reconcile_miss reescreve a linha a cada busca, entao
    -- updated_at e AGORA; so `incerto_desde` conta. Ancorar em updated_at faria o alerta
    -- nunca abrir justamente na linha que esta sendo retentada.
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_uupd', 'urn:li:activity:6201',
     'https://x/3', 'uncertain', 'texto', 'pt-BR',
     jsonb_build_object('incerto_desde', v_now - interval '5 hours',
                        'reconcile_buscas', 3, 'reconcile_ultima', v_now), v_now),
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_uupd', 'urn:li:activity:6202',
     'https://x/4', 'uncertain', 'texto', 'pt-BR',
     jsonb_build_object('incerto_desde', v_now - interval '4 hours'), v_now);

  delete from _d; insert into _d select * from ob_engine_alerts();

  insert into _r values ('18', not exists (select 1 from _d where alert_key = 'li_comment_uncertain:_t32_u59'),
    'incerto ha 59 min NAO abre');
  insert into _r values ('19', exists (select 1 from _d where alert_key = 'li_comment_uncertain:_t32_u61'),
    'incerto ha 61 min ABRE');
  insert into _r values ('20', exists (select 1 from _d where alert_key = 'li_comment_uncertain:_t32_uupd'),
    'ANCORA incerto_desde e nao updated_at: linha reescrita agora, incerta ha 5h, ABRE');
  insert into _r values ('21',
    (select count(*) from _d where alert_key = 'li_comment_uncertain:_t32_uupd') = 1,
    'uma linha por chave com 2 incertos na mesma conta');
  select detail into v_txt from _d where alert_key = 'li_comment_uncertain:_t32_uupd';
  insert into _r values ('22', v_txt like '%2 comentario(s)%' and v_txt like '%5h%',
    'detail: ' || coalesce(v_txt,'(nulo)'));

  update ob_li_engagements set status = 'done', comment_id = 'c1', done_at = v_now
   where unipile_account_id = '_t32_u61';
  delete from _d; insert into _d select * from ob_engine_alerts();
  insert into _r values ('23', not exists (select 1 from _d where alert_key = 'li_comment_uncertain:_t32_u61'),
    'RECUPERA: reconciliado vira done e a chave some');

  -- ==========================================================================
  -- BLOCO D - condicao 17: li_comment_watch  (o buraco m7 da 6.0)
  -- ==========================================================================
  insert into ob_li_engagements(action, campaign_id, enrollment_id, step_id, lead_id,
                                unipile_account_id, post_id, post_url, status, comment_id,
                                comment_text, comment_language, done_at,
                                watch_until, next_watch_at, lead_replied_at, reply_notified_at, payload)
  values
    -- a) checagem vencida ha >2h, JANELA ABERTA -> abre
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_wv', 'urn:li:activity:7001', 'https://x/a',
     'done', 'cwv', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', v_now - interval '3 hours', null, null, '{}'::jsonb),
    -- a') mesma coisa, mas a JANELA DA CONTA esta FECHADA -> nao abre
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_wvf', 'urn:li:activity:7002', 'https://x/b',
     'done', 'cwvf', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', v_now - interval '3 hours', null, null, '{}'::jsonb),
    -- b) 3 despachos, ZERO leitura provada -> abre (a agenda esta em dia: o 502 nao deixa vencida)
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_wm', 'urn:li:activity:7003', 'https://x/c',
     'done', 'cwm', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', v_now + interval '20 hours', null, null,
     jsonb_build_object('watch_despachos', 3, 'watch_leituras_provadas', 0)),
    -- b') so 2 despachos -> nao abre
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_wm2', 'urn:li:activity:7004', 'https://x/d',
     'done', 'cwm2', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', v_now + interval '20 hours', null, null,
     jsonb_build_object('watch_despachos', 2, 'watch_leituras_provadas', 0)),
    -- c) aviso pendente ha 61 min -> abre
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_wa61', 'urn:li:activity:7005', 'https://x/e',
     'done', 'cwa61', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', null, v_now - interval '61 minutes', null,
     jsonb_build_object('resposta_detectada_em', v_now - interval '61 minutes')),
    -- c') aviso pendente ha 59 min -> nao abre
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_wa59', 'urn:li:activity:7006', 'https://x/f',
     'done', 'cwa59', 'texto', 'pt-BR', v_now - interval '3 days',
     v_now + interval '11 days', null, v_now - interval '59 minutes', null,
     jsonb_build_object('resposta_detectada_em', v_now - interval '59 minutes')),
    -- c'') aviso ABANDONADO (prazo ou opt-out) -> nao abre: ja foi decidido
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_wab', 'urn:li:activity:7007', 'https://x/g',
     'done', 'cwab', 'texto', 'pt-BR', v_now - interval '5 days',
     v_now + interval '9 days', null, v_now - interval '4 days', null,
     jsonb_build_object('resposta_detectada_em', v_now - interval '4 days',
                        'aviso_abandonado', 'prazo', 'aviso_abandonado_em', v_now - interval '1 day')),
    -- d) agenda encerrada sem leitura provada ha 2h -> abre
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_ws24', 'urn:li:activity:7008', 'https://x/h',
     'done', 'cws24', 'texto', 'pt-BR', v_now - interval '15 days',
     v_now - interval '1 day', null, null, null,
     jsonb_build_object('watch_encerrado', 'sem_leitura_provada',
                        'watch_encerrado_em', v_now - interval '2 hours')),
    -- d') mesma coisa ha 25h -> nao abre (a chave recupera depois de 24h)
    ('comment', c_campA, c_enr, c_stpComA, c_lead, '_t32_ws25', 'urn:li:activity:7009', 'https://x/i',
     'done', 'cws25', 'texto', 'pt-BR', v_now - interval '15 days',
     v_now - interval '1 day', null, null, null,
     jsonb_build_object('watch_encerrado', 'sem_leitura_provada',
                        'watch_encerrado_em', v_now - interval '25 hours'));

  delete from _d; insert into _d select * from ob_engine_alerts();

  insert into _r values ('24', exists (select 1 from _d where alert_key = 'li_comment_watch:_t32_wv'),
    'checagem vencida >2h com janela ABERTA abre');
  insert into _r values ('25', not exists (select 1 from _d where alert_key = 'li_comment_watch:_t32_wvf'),
    'a mesma com janela FECHADA nao abre');
  insert into _r values ('26', exists (select 1 from _d where alert_key = 'li_comment_watch:_t32_wm'),
    '3 despachos e ZERO leitura provada abre (unico sinal que pega o 502, #151)');
  insert into _r values ('27', not exists (select 1 from _d where alert_key = 'li_comment_watch:_t32_wm2'),
    '2 despachos ainda NAO abre');
  insert into _r values ('28', exists (select 1 from _d where alert_key = 'li_comment_watch:_t32_wa61'),
    'aviso pendente ha 61 min abre (RF-40)');
  insert into _r values ('29', not exists (select 1 from _d where alert_key = 'li_comment_watch:_t32_wa59'),
    'aviso pendente ha 59 min nao abre');
  insert into _r values ('30', not exists (select 1 from _d where alert_key = 'li_comment_watch:_t32_wab'),
    'aviso ABANDONADO nao abre (#151, #157)');
  insert into _r values ('31', exists (select 1 from _d where alert_key = 'li_comment_watch:_t32_ws24'),
    'agenda sem_leitura_provada ha 2h abre');
  insert into _r values ('32', not exists (select 1 from _d where alert_key = 'li_comment_watch:_t32_ws25'),
    'a mesma ha 25h NAO abre (janela de 24h faz recuperar)');
  select detail into v_txt from _d where alert_key = 'li_comment_watch:_t32_wv';
  insert into _r values ('33', v_txt like '%checagem%' and v_txt like '%ob_li_comment_watch%',
    'detail: ' || coalesce(v_txt,'(nulo)'));

  -- ==========================================================================
  -- BLOCO E - condicao 18: li_engage_sem_progresso (decisao 10a)
  -- ==========================================================================
  insert into ob_enrollments(id, lead_id, campaign_id, sequence_id, status,
                             assigned_linkedin_account, current_step_id, enrolled_at, launched_at)
  -- (a) parada ha 5h em passo de COMENTAR, sem NENHUMA linha, janela aberta -> ABRE
  values ('00000000-0000-4000-8000-0000000e3202', '00000000-0000-4000-8000-0000000d3202'::uuid,
          c_campA, c_seqA, 'active', '_t32_p1', c_stpComA, v_now - interval '9 days', v_now - interval '5 hours'),
  -- (b) mesma coisa, mas COM linha no ledger: o caminho normal (desistencia/vaga) cuida
         ('00000000-0000-4000-8000-0000000e3203', '00000000-0000-4000-8000-0000000d3203'::uuid,
          c_campA, c_seqA, 'active', '_t32_p2', c_stpComA, v_now - interval '9 days', v_now - interval '5 hours'),
  -- (c) parada so ha 2h -> nao abre
         ('00000000-0000-4000-8000-0000000e3204', '00000000-0000-4000-8000-0000000d3204'::uuid,
          c_campA, c_seqA, 'active', '_t32_p1', c_stpComA, v_now - interval '9 days', v_now - interval '2 hours'),
  -- (d) janela da conta FECHADA -> nao abre
         ('00000000-0000-4000-8000-0000000e3205', '00000000-0000-4000-8000-0000000d3205'::uuid,
          c_campA, c_seqA, 'active', '_t32_pf', c_stpComA, v_now - interval '9 days', v_now - interval '5 hours'),
  -- (e) passo de VISITA -> nao abre (a visita cria a linha no mesmo tick, #144)
         ('00000000-0000-4000-8000-0000000e3206', '00000000-0000-4000-8000-0000000d3206'::uuid,
          c_campA, c_seqA, 'active', '_t32_p1', c_stpVisA, v_now - interval '9 days', v_now - interval '5 hours'),
  -- (f) campanha SEM a chave -> nao abre (RF-19)
         ('00000000-0000-4000-8000-0000000e3207', '00000000-0000-4000-8000-0000000d3207'::uuid,
          c_campB, c_seqB, 'active', '_t32_p1', c_stpComB, v_now - interval '9 days', v_now - interval '5 hours'),
  -- (g) lancada ha 10 min, matriculada ha 9 dias -> NAO abre. A ancora e launched_at:
  --     campanha montada pausada semanas antes nao pode abrir alerta no primeiro minuto.
         ('00000000-0000-4000-8000-0000000e3208', '00000000-0000-4000-8000-0000000d3208'::uuid,
          c_campA, c_seqA, 'active', '_t32_p1', c_stpComA, v_now - interval '9 days', v_now - interval '10 minutes');

  insert into ob_li_engagements(action, campaign_id, enrollment_id, step_id, lead_id,
                                unipile_account_id, post_id, post_url, status,
                                comment_text, comment_language)
  values ('comment', c_campA, '00000000-0000-4000-8000-0000000e3203', c_stpComA,
          '00000000-0000-4000-8000-0000000d3203'::uuid,
          '_t32_p2', 'urn:li:activity:8001', 'https://x/p2', 'ready', 'texto', 'pt-BR');

  delete from _d; insert into _d select * from ob_engine_alerts();

  insert into _r values ('34', exists (select 1 from _d where alert_key = 'li_engage_sem_progresso:' || c_campA::text),
    'matricula parada ha 5h sem NENHUMA linha, janela aberta: ABRE');
  insert into _r values ('35', not exists (select 1 from _d where alert_key = 'li_engage_sem_progresso:' || c_campB::text),
    'campanha SEM a chave nunca abre (RF-19)');
  select detail into v_txt from _d where alert_key = 'li_engage_sem_progresso:' || c_campA::text;
  insert into _r values ('36', v_txt like '%1 matricula(s)%',
    'so UMA matricula entra (com linha / 2h / janela fechada / visita / lancada ha 10 min ficam fora): '
    || coalesce(v_txt,'(nulo)'));

  -- uma atividade recente daquela matricula prova que ela ANDOU: a chave recupera
  insert into ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload, created_at)
  values ('00000000-0000-4000-8000-0000000e3202', '00000000-0000-4000-8000-0000000d3202'::uuid,
          c_campA, c_stpComA, 'linkedin', 'li_post_commented',
          jsonb_build_object('unipile_account_id', '_t32_p1', 'action', 'comment'),
          v_now - interval '5 minutes');
  delete from _d; insert into _d select * from ob_engine_alerts();
  insert into _r values ('37', not exists (select 1 from _d where alert_key = 'li_engage_sem_progresso:' || c_campA::text),
    'RECUPERA: evento real ha 5 min tira a campanha do alerta');

  -- ==========================================================================
  -- BLOCO F - o payload real do produtor, e o ciclo do pipeline
  -- ==========================================================================
  -- (#77, #115) O evento nasce do CAMINHO REAL: ob_li_record_engagement com o corpo que a
  -- edge manda no adiamento por 429 (cenario `like_limite_429` de ob-li-engage.ledger-bodies.json).
  v_res := ob_li_record_engagement(null, 'queued', jsonb_build_object(
             'action', 'like', 'campaign_id', c_campA, 'enrollment_id', c_enr,
             'step_id', c_stpComA, 'lead_id', c_lead, 'unipile_account_id', '_t32_real',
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
   where event_type = 'li_engage_deferred' and payload->>'unipile_account_id' = '_t32_real'
   order by created_at desc limit 1;
  insert into _r values ('38', v_res is not null and v_res ? 'unipile_account_id'
      and v_res ? 'conta_recusou' and v_res ? 'classe' and v_res ? 'status',
    'payload REAL do produtor tem as chaves que a 15 le: '
    || coalesce((select string_agg(k, ',' order by k) from jsonb_object_keys(v_res) k), '(nulo)'));
  insert into _r values ('39', v_res->>'conta_recusou' = 'true',
    'conta_recusou vem como texto `true`, que e o que a 15 compara');

  -- ciclo do pipeline: abre -> nao repete -> recupera, na chave sintetica
  delete from ob_alert_state where alert_key like '%_t32%';
  perform ob_engine_alert_reconcile();
  select count(*) into v_n from ob_alert_state where alert_key = 'li_engage_error:_t32_429';
  insert into _r values ('40', v_n = 1, 'ABRE: chave entrou em ob_alert_state');
  select count(*) into v_n from ob_alert_log
   where alert_key = 'li_engage_error:_t32_429' and transition = 'open';
  insert into _r values ('41', v_n = 1, 'UMA transicao open');
  perform ob_engine_alert_reconcile();
  select count(*) into v_n from ob_alert_log
   where alert_key = 'li_engage_error:_t32_429' and transition = 'open';
  insert into _r values ('42', v_n = 1, 'NAO REPETE no segundo reconcile');
  delete from ob_activities where payload->>'unipile_account_id' = '_t32_429';
  perform ob_engine_alert_reconcile();
  select count(*) into v_n from ob_alert_state where alert_key = 'li_engage_error:_t32_429';
  insert into _r values ('43', v_n = 0, 'RECUPERA: chave sai de ob_alert_state');
  select count(*) into v_n from ob_alert_log
   where alert_key = 'li_engage_error:_t32_429' and transition = 'recover';
  insert into _r values ('44', v_n = 1, 'transicao recover registrada');

  delete from _d; insert into _d select * from ob_engine_alerts();
  select count(*) into v_n from (select alert_key from _d group by alert_key having count(*) > 1) x;
  insert into _r values ('45', v_n = 0, 'NENHUMA chave duplicada no detector inteiro (#89)');

  -- ==========================================================================
  -- PLACAR
  -- ==========================================================================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _r;
  select string_agg(num || ') ' || msg, E'\n  ' order by num) into v_lista from _r where not ok;
  raise notice '=====================================================================';
  raise notice 'PLACAR 032: %/% PASS', v_pass, v_pass + v_fail;
  if v_fail > 0 then raise notice 'FALHARAM:%', E'\n  ' || v_lista; end if;
  -- guarda de contagem (#48): tudo o que a suite criou volta atras no rollback
  raise notice 'guarda: ob_activities +% | ob_li_engagements +% | li_senders +% | ob_campaigns +%',
    (select count(*) from ob_activities) - v_c_act,
    (select count(*) from ob_li_engagements) - v_c_eng,
    (select count(*) from li_senders) - v_c_send,
    (select count(*) from ob_campaigns) - v_c_camp;
  raise notice '=====================================================================';
  raise exception 'SUITE 032 ENCERRADA COM ROLLBACK (placar %/%)', v_pass, v_pass + v_fail;
end
$suite$;

rollback;
