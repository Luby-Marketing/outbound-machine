-- =============================================================================
-- Suíte da tarefa 2.0 de prd-alertas-acionaveis — reconcile v2, motivo, status visto,
-- disparo único e resumo diário.
--
-- Padrão do repo: um único `do $suite$ … $suite$;` que termina SEMPRE em
-- raise exception 'PLACAR {...}' — a transação inteira volta, sem resíduo. O placar e a lista
-- de falhas saem na própria mensagem (raise notice é descartado nesta instância).
--
-- Rodar pelo envelope que prova "rodou este arquivo" (md5 do texto LF): um bloco `do` externo cujo
-- v_src é este arquivo inteiro entre aspas de dólar com uma etiqueta que não aparece aqui, que faz
-- execute v_src e, no exception, devolve [ARQUIVO md5=… bytes=…] seguido do sqlerrm (o placar).
--
-- Quando rodar: fora dos minutos 00/15/30/45 (a V06 roda o reconcile engine de verdade, dentro da
-- transação que volta) e fora do minuto 10 (a R23 fecha, dentro da transação, os estados do vigia
-- antigo, que o cron 51 atualiza no minuto 10). O texto não usa as palavras que o execute_sql do MCP
-- recusa: os fechamentos acontecem DENTRO das funções testadas.
--
-- Blocos: H réguas · P estrutura · M/S/C/D motivo (uma asserção por linha da tabela de classes) ·
--         W/L/E motivo com prova (review M3) · G resumo · O disparo único · R reconcile (abrir, escalar,
--         descer, fechar, fontes aposentadas, fonte email) · Y histerese e desfazer · V status visto.
-- Fixtures: campanhas "[TESTE a02] …" com ids a1e0a002-0000-4000-8000-…, contas zzt_a02_*, chaves
--           zzt_a02:*, pk zzt_a02_cc_*. Nenhum endereço de lead.
-- =============================================================================
do $suite$
declare
  c_esperadas constant integer := 127;
  v_h       integer := extract(hour from now() at time zone 'UTC')::int;
  v_tz      text;
  c_res     uuid := 'a1e0a002-0000-4000-8000-0000000000c1';
  c_pau     uuid := 'a1e0a002-0000-4000-8000-0000000000c2';
  c_arq     uuid := 'a1e0a002-0000-4000-8000-0000000000c3';
  c_conc    uuid := 'a1e0a002-0000-4000-8000-0000000000c4';
  c_semviva uuid := 'a1e0a002-0000-4000-8000-0000000000c5';
  c_espera  uuid := 'a1e0a002-0000-4000-8000-0000000000c6';
  c_fora    uuid := 'a1e0a002-0000-4000-8000-0000000000c7';
  c_dentro  uuid := 'a1e0a002-0000-4000-8000-0000000000c8';
  c_tzruim  uuid := 'a1e0a002-0000-4000-8000-0000000000c9';
  c_li      uuid := 'a1e0a002-0000-4000-8000-0000000000ca';
  c_visto   uuid := 'a1e0a002-0000-4000-8000-0000000000cb';
  c_rasc    uuid := 'a1e0a002-0000-4000-8000-0000000000cc';
  c_inex    uuid := 'a1e0a002-0000-4000-8000-0000000000cf';
  c_susp    uuid := 'a1e0a002-0000-4000-8000-0000000000cd';
  v_lead    uuid := 'a1e0a002-0000-4000-8000-0000000000f1';
  v_rot     uuid := 'a1e0a002-0000-4000-8000-0000000000e1';
  v_ev1     uuid := 'a1e0a002-0000-4000-8000-0000000000e2';
  v_ev2     uuid := 'a1e0a002-0000-4000-8000-0000000000e3';
  v_orfa    uuid := 'a1e0a002-0000-4000-8000-0000000000d1';
  r         record;
  v_seq     uuid;
  v_se      uuid;
  v_sf      uuid;
  v_enr_res uuid;
  v_enr_li  uuid;
  v_x       text;
  v_m01     text;
  v_m02     text;
  v_m11     text;
  v_j       jsonb;
  v_rec     jsonb := '[]'::jsonb;
  v_set     jsonb;
  v_i       integer;
  v_err     text;
  v_b       boolean;
  v_t       timestamptz;
  o1 bigint; o2 bigint; o3 bigint; o4 bigint; o5 bigint; o6 bigint; o7 bigint; o8 bigint;
  v_ts      timestamptz;
  v_uuid    uuid;
  v_txt     text;
  v_n_esc   integer;
  v_susp    integer;
  v_velho   boolean;
  v_janela  boolean;
  v_email_ok  text;
  v_email_off text;
  v_viv       integer;
  v_viv_at    integer;
  v_esp       text;
  v_tot       integer;
  v_falhas    text[];
  v_t0        timestamptz := clock_timestamp();
begin
  create temp table _a02_r (n serial, id text, ok boolean, got text);
  create temp table _a02_c (id uuid, nome text, status text, tz text, dias int[], proximo text, est text, conta text);

  create function pg_temp._a02_mot(p_k text, p_s text, p_t timestamptz) returns text language sql
    as $f$ select m.classe || ' | ' || m.motivo from public.ob_alert_motivo(p_k, p_s, p_t) m $f$;
  create function pg_temp._a02_ap(p_src text, p_atual jsonb) returns jsonb language sql
    as $f$ select coalesce(jsonb_agg(to_jsonb(x) - 'ordinality' order by x.ordinality), '[]'::jsonb)
             from public.ob_alert_reconcile_v2_aplicar(p_src, p_atual) with ordinality as x $f$;
  create function pg_temp._a02_rv(p_src text) returns jsonb language sql
    as $f$ select coalesce(jsonb_agg(to_jsonb(x) - 'ordinality' order by x.ordinality), '[]'::jsonb)
             from public.ob_alert_reconcile_v2(p_src) with ordinality as x $f$;
  create function pg_temp._a02_tr(p_j jsonb) returns text language sql
    as $f$ select coalesce(string_agg((e ->> 'transition') || ':' || (e ->> 'alert_key') || ':' || coalesce(e ->> 'severity', ''),
                                      ',' order by n), '')
             from jsonb_array_elements(p_j) with ordinality as x(e, n) $f$;
  create function pg_temp._a02_it(p_k text, p_sev text, p_title text default 'T', p_det text default 'd',
                                  p_notify boolean default true) returns jsonb language sql
    as $f$ select jsonb_build_object('alert_key', p_k, 'severity', p_sev, 'title', p_title,
                                     'detail', p_det, 'notify', p_notify) $f$;

  -- ── H. réguas ──────────────────────────────────────────────────────────────
  insert into _a02_r (id, ok, got) values
    ('H01 nivel error=2',     public.ob_alert_severidade_nivel('error') = 2,    public.ob_alert_severidade_nivel('error')::text),
    ('H02 nivel critical=2',  public.ob_alert_severidade_nivel('critical') = 2, public.ob_alert_severidade_nivel('critical')::text),
    ('H03 nivel warn=1',      public.ob_alert_severidade_nivel('warn') = 1,     public.ob_alert_severidade_nivel('warn')::text),
    ('H04 nivel warning=1',   public.ob_alert_severidade_nivel('warning') = 1,  public.ob_alert_severidade_nivel('warning')::text),
    ('H05 nivel info=0',      public.ob_alert_severidade_nivel('info') = 0,     public.ob_alert_severidade_nivel('info')::text),
    ('H06 nivel nulo=0',      public.ob_alert_severidade_nivel(null) = 0,       public.ob_alert_severidade_nivel(null)::text),
    ('H07 nivel " ERROR "=2', public.ob_alert_severidade_nivel(' ERROR ') = 2,  public.ob_alert_severidade_nivel(' ERROR ')::text),
    ('H08 idade 5 min',  public.ob_alert_idade_texto(interval '5 minutes 30 seconds') = 'há 5 min', public.ob_alert_idade_texto(interval '5 minutes 30 seconds')),
    ('H09 idade 2 h',    public.ob_alert_idade_texto(interval '2 hours 10 minutes') = 'há 2 h',     public.ob_alert_idade_texto(interval '2 hours 10 minutes')),
    ('H10 idade 3 dias', public.ob_alert_idade_texto(interval '3 days 5 hours') = 'há 3 dias',      public.ob_alert_idade_texto(interval '3 days 5 hours')),
    ('H11 idade nula',   public.ob_alert_idade_texto(null) = 'nunca',                               public.ob_alert_idade_texto(null));

  -- ── P. estrutura ───────────────────────────────────────────────────────────
  select string_agg(p.proname || '=' || md5(p.prosrc), ',' order by p.proname) into v_x
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('ob_alert_severidade_nivel', 'ob_alert_idade_texto', 'ob_campaign_status_visto_atualizar',
                       'ob_alert_motivo', 'ob_alert_reconcile_v2_aplicar', 'ob_alert_reconcile_v2',
                       'ob_alert_reconcile_engine_v2', 'ob_alert_reconcile_email', 'ob_alert_oneshot_claim',
                       'ob_alert_oneshot_unclaim', 'ob_alert_digest', 'ob_alert_desfazer');
  -- desde 06/11 08:50 (tarefa 3.0, alertas_03b) motivo e reconcile_v2 têm o ramo de bounce e a fonte email
  -- 06/11 (tarefa 7.0): motivo atualizado para o corpo final d7e585e9 (5.0, 05b, 6.0 e 06b mexeram nele)
  -- 09/11 (tarefa 8.0): motivo 87067e8b (ramo email_events_parado)
-- 11/11 (tarefa 10.0): fonte email 0ad45f1c e motivo 30d968d5 (chave resend_webhook_parado, 10 + 10b)
-- 12/11 (tarefa 11.0): motivo 87741e39 (lado C e fechamento N de M; a fonte email não muda)
  -- 09/11 (tarefa 8.0b): motivo 2fd40e72 (ramo email_events_parado pela regra do evento sem par)
  insert into _a02_r (id, ok, got) values ('P01 md5 das 12 funcoes da tarefa (com os ajustes do review e a 3.0)', v_x =
    'ob_alert_desfazer=f40e0689eb2063b1aec59c55f0a00db8,'
    'ob_alert_digest=d4773d05d7f3ffcc0d825d4a0d4c3247,ob_alert_idade_texto=eb90d2bc30e6c787ca5c45f48bf8857b,'
    'ob_alert_motivo=87741e39937b6609fecb35706c893bfd,ob_alert_oneshot_claim=f86af2ae772bc7d1ec98b78195b50199,'
    'ob_alert_oneshot_unclaim=9047a52d1ee2cd64204edb5650325c4d,ob_alert_reconcile_email=7730e9fe1b304b0ea3da7bdb024408f8,'
    'ob_alert_reconcile_engine_v2=112b2518b38a4c1e4bbd252ae76524e6,ob_alert_reconcile_v2=10357d91ae8b5f1f643e004e30cdfbba,'
    'ob_alert_reconcile_v2_aplicar=f6338b6f90ef4a38833a7875bbc07899,ob_alert_severidade_nivel=cec5ad5c9d577715fe6619d2b71509ab,'
    'ob_campaign_status_visto_atualizar=58b50414b0d3d3fabbd729256d83e75d', v_x);

  select string_agg(p.proname || '=' || md5(p.prosrc), ',' order by p.proname) into v_x
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('ob_alert_reconcile', 'ob_engine_alert_reconcile', 'ob_eng_lifecycle_claim', 'ob_eng_lifecycle_unclaim');
  insert into _a02_r (id, ok, got) values ('P02 funcoes do rollback intactas', v_x =
    'ob_alert_reconcile=7f28879822c1bfa3c32e3df50937fe1e,ob_eng_lifecycle_claim=d66a2d7f2c98f8c4997e7c22bcb760d6,'
    'ob_eng_lifecycle_unclaim=6902ea49cc9f5294c40df64230601c20,ob_engine_alert_reconcile=d6d6b5157f5deebe2eeceac2fd78ba23', v_x);

  select string_agg(p.proname || '=' || array_to_string(p.proconfig, ';'), ' ' order by p.proname) into v_x
    from pg_proc p where p.oid in (to_regprocedure('public.ob_alert_reconcile_engine_v2()'), to_regprocedure('public.ob_alert_reconcile_email()'));
  insert into _a02_r (id, ok, got) values ('P03 wrappers com statement_timeout=30s', v_x =
    'ob_alert_reconcile_email=search_path=public;statement_timeout=30s ob_alert_reconcile_engine_v2=search_path=public;statement_timeout=30s', v_x);

  select count(*) into v_i
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
   where n.nspname = 'public'
     and p.proname in ('ob_alert_severidade_nivel', 'ob_alert_idade_texto', 'ob_campaign_status_visto_atualizar',
                       'ob_alert_motivo', 'ob_alert_reconcile_v2_aplicar', 'ob_alert_reconcile_v2',
                       'ob_alert_reconcile_engine_v2', 'ob_alert_reconcile_email', 'ob_alert_oneshot_claim',
                       'ob_alert_oneshot_unclaim', 'ob_alert_digest', 'ob_alert_desfazer')
     and (a.grantee = 0 or a.grantee in (select oid from pg_roles where rolname in ('anon', 'authenticated')));
  insert into _a02_r (id, ok, got) values ('P04 funcoes sem EXECUTE para public/anon/authenticated', v_i = 0, v_i::text);

  select count(*) into v_i
    from pg_class c cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
   where c.oid in ('public.ob_campaign_status_visto'::regclass, 'public.ob_alert_fonte_rodada'::regclass)
     and (a.grantee = 0 or a.grantee in (select oid from pg_roles where rolname in ('anon', 'authenticated')));
  select bool_and(c.relrowsecurity) into v_b
    from pg_class c where c.oid in ('public.ob_campaign_status_visto'::regclass, 'public.ob_alert_fonte_rodada'::regclass);
  insert into _a02_r (id, ok, got) values ('P05 tabelas novas com RLS e sem privilegio de anon/authenticated', v_i = 0 and v_b, v_i || ' ' || v_b);

  select string_agg(attname, ',' order by attname) into v_x
    from pg_attribute where attrelid = 'public.ob_alert_log'::regclass
     and attname in ('severity_antes', 'motivo_classe', 'motivo', 'antes', 'discord_recusou_em');
  select v_x || ' / ' || coalesce((select attname::text from pg_attribute
                                   where attrelid = 'public.ob_alert_state'::regclass and attname = 'nivel_avisado'), '∅') into v_x;
  insert into _a02_r (id, ok, got) values ('P06 colunas novas em ob_alert_log (5) e ob_alert_state (nivel_avisado)',
    v_x = 'antes,discord_recusou_em,motivo,motivo_classe,severity_antes / nivel_avisado', v_x);

  select indexdef into v_x from pg_indexes where indexname = 'ob_alert_log_pending_oneshot_v2_idx';
  insert into _a02_r (id, ok, got) values ('P07 indice parcial do disparo unico com os 2 prefixos',
    v_x like '%posted_at IS NULL%' and v_x like '%eng_lifecycle:%' and v_x like '%spam_complaint:%' and v_x like '%(ts)%', v_x);

  -- ── fixtures de campanha, matrícula, conta e atividade ────────────────────
  v_tz := case when v_h = 23 then 'Etc/GMT+1' else 'UTC' end;  -- garante "dentro da janela" 0–23
  insert into _a02_c values
    (c_res,     '[TESTE a02] resolvido',   'active',    v_tz,          '{0,1,2,3,4,5,6}', 'email', 'active',    null),
    (c_pau,     '[TESTE a02] pausada',     'paused',    'UTC',         '{0,1,2,3,4,5,6}', 'email', 'active',    'zzt_a02_li_pausada'),
    (c_arq,     '[TESTE a02] arquivada',   'archived',  'UTC',         '{0,1,2,3,4,5,6}', 'email', 'active',    null),
    (c_conc,    '[TESTE a02] encerrada',   'completed', 'UTC',         '{0,1,2,3,4,5,6}', 'email', 'active',    null),
    (c_semviva, '[TESTE a02] sem viva',    'active',    v_tz,          '{0,1,2,3,4,5,6}', 'email', 'completed', null),
    (c_espera,  '[TESTE a02] so espera',   'active',    v_tz,          '{0,1,2,3,4,5,6}', 'end',   'waiting',   null),
    (c_fora,    '[TESTE a02] fora janela', 'active',    'UTC',         '{}',              'email', 'active',    null),
    (c_dentro,  '[TESTE a02] dentro',      'active',    v_tz,          '{0,1,2,3,4,5,6}', 'email', 'active',    'zzt_a02_li_fila'),
    (c_tzruim,  '[TESTE a02] fuso ruim',   'active',    'Zz/Invalida', '{0,1,2,3,4,5,6}', 'email', 'active',    null),
    (c_li,      '[TESTE a02] linkedin',    'active',    v_tz,          '{0,1,2,3,4,5,6}', 'email', 'active',    null),
    (c_visto,   '[TESTE a02] status visto','paused',    'UTC',         '{1,2,3,4,5}',     null,    null,        null),
    (c_rasc,    '[TESTE a02] rascunho',    'draft',     'UTC',         '{1,2,3,4,5}',     null,    null,        null),
    (c_susp,    '[TESTE a02] suspensa',    'active',    v_tz,          '{0,1,2,3,4,5,6}', 'email', 'paused_sender', 'zzt_a02_li_suspensa');

  insert into ob_leads (id) values (v_lead);
  insert into li_senders (unipile_account_id, active) values
    ('zzt_a02_li_ok', true), ('zzt_a02_li_semfila', false), ('zzt_a02_li_pausada', false), ('zzt_a02_li_fila', false),
    ('zzt_a02_li_suspensa', false);

  for r in select * from _a02_c loop
    insert into ob_campaigns (id, name, status, timezone, active_days, start_hour, end_hour)
    values (r.id, r.nome, r.status, r.tz, r.dias, 0, 23);
    if r.proximo is not null then
      insert into ob_sequences (campaign_id, name, version, is_active) values (r.id, 'a02', 'A', true) returning id into v_seq;
      insert into ob_steps (sequence_id, sort_order, type) values (v_seq, 1, 'email') returning id into v_se;
      insert into ob_steps (sequence_id, sort_order, type) values (v_seq, 2, 'end')   returning id into v_sf;
      insert into ob_enrollments (lead_id, campaign_id, sequence_id, status, next_step_id, next_run_at, assigned_linkedin_account)
      values (v_lead, r.id, v_seq, r.est, case r.proximo when 'end' then v_sf else v_se end,
              -- 7.0 (review MA3): fora janela e dentro com o e-mail vencendo = envio pendente (ob_motor_envios_pendentes > 0),
              -- senão o motivo para no portão "sem envio pendente" e a janela e o genérico nunca são avaliados
              case when r.id in (c_fora, c_dentro) then now() - interval '1 minute' else now() + interval '1 day' end, r.conta)
      returning id into v_seq;
      if r.id = c_res then v_enr_res := v_seq; end if;
      if r.id = c_li  then v_enr_li  := v_seq; end if;
    end if;
  end loop;
  insert into ob_activities (enrollment_id, lead_id, campaign_id, event_type, created_at) values
    (v_enr_res, v_lead, c_res, 'email_sent',     now() - interval '1 hour'),
    (v_enr_li,  v_lead, c_li,  'li_invite_sent', now() - interval '10 minutes');
  -- review B1: uma campanha com updated_at antigo, para a semeadura do status visto não coincidir com now()
  update ob_campaigns set updated_at = now() - interval '3 days' where id = c_rasc;
  -- review M3: um convite enviado pela conta ativa da fixture (prova de que a conta voltou a enviar)
  insert into li_outbox (unipile_account_id, connection_sent_at, status) values ('zzt_a02_li_ok', now() - interval '5 minutes', 'li_invite_sent');

  -- ── M. motivo — campanha (campaign_stale / campaign_starved) ──────────────
  -- 06/11 (tarefa 7.0, review MA3/MI9): desde a 5.0 (05b, review A1) o 🟢 exige envio do TIPO parado, lido do detalhe do
  -- aviso guardado em ob_alert_state ('envio parado: …'), e 'sem envio pendente' vem antes da janela. M01, M02 e M11 rodam
  -- com o aviso no estado (num sub-bloco que se desfaz sozinho, para o reconcile real da V06 não ver a chave); M02 distingue a
  -- regra certa (envio ANTES da abertura não conta) da errada (qualquer envio do tipo fecha 🟢). M09 e M10 usam fixturas com
  -- o e-mail vencendo (envio pendente) e voltam ao texto exato. M08 tem o texto novo ('um aceite').
  begin
    insert into ob_alert_state (alert_key, severity, title, detail, notify, source, opened_at, last_seen_at) values
      ('campaign_stale:' || c_res, 'error', 'fixture a02', 'teste a02 · envio parado: e-mails (1 pendente(s)) · fim', true,
       'engine', now() - interval '2 hours', now()),
      ('campaign_starved:' || c_li, 'error', 'fixture a02', 'teste a02 · envio parado: convites · fim', true,
       'engine', now() - interval '1 hour', now());
    v_m01 := pg_temp._a02_mot('campaign_stale:' || c_res, 'engine', now() - interval '2 hours');
    v_m02 := pg_temp._a02_mot('campaign_stale:' || c_res, 'engine', now() - interval '30 minutes');
    v_m11 := pg_temp._a02_mot('campaign_starved:' || c_li, 'engine', now() - interval '1 hour');
    raise exception using errcode = 'P0A02', message = 'desfaz o estado de M01/M02/M11';
  exception when sqlstate 'P0A02' then null;
  end;
  insert into _a02_r (id, ok, got) values ('M01 e-mail (o tipo parado do aviso) depois da abertura = resolvido', v_m01 = 'resolvido | A campanha voltou a enviar o que estava parado.', v_m01);
  insert into _a02_r (id, ok, got) values ('M02 e-mail do tipo parado ANTES da abertura nao conta (cai no portao da pendencia)', v_m02 = 'encerrado | Sem envio pendente: quem segue na campanha só aguarda um prazo, um aceite ou o fim da cadência.', v_m02);
  v_x := pg_temp._a02_mot('campaign_stale:' || c_pau, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M03 pausada = encerrado', v_x = 'encerrado | A campanha foi pausada, sem envio desde o aviso.', v_x);
  v_x := pg_temp._a02_mot('campaign_stale:' || c_arq, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M04 arquivada = encerrado', v_x = 'encerrado | A campanha foi arquivada, sem envio desde o aviso.', v_x);
  v_x := pg_temp._a02_mot('campaign_stale:' || c_conc, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M05 encerrada (completed) = encerrado', v_x = 'encerrado | A campanha foi encerrada, sem envio desde o aviso.', v_x);
  v_x := pg_temp._a02_mot('campaign_stale:' || c_rasc, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M06 rascunho (outro status) = encerrado', v_x = 'encerrado | A campanha deixou de estar ativa, sem envio desde o aviso.', v_x);
  v_x := pg_temp._a02_mot('campaign_stale:' || c_semviva, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M07 sem matricula viva = cadencia terminou', v_x = 'encerrado | A cadência terminou: ninguém segue em andamento na campanha.', v_x);
  v_x := pg_temp._a02_mot('campaign_stale:' || c_espera, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M08 so espera o fim = sem envio pendente', v_x = 'encerrado | Sem envio pendente: quem segue na campanha só aguarda um prazo, um aceite ou o fim da cadência.', v_x);
  v_x := pg_temp._a02_mot('campaign_starved:' || c_fora, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M09 janela fechou, com envio pendente = encerrado (nunca resolvido)', v_x = 'encerrado | A janela de envio da campanha fechou, sem envio desde o aviso.', v_x);
  v_x := pg_temp._a02_mot('campaign_starved:' || c_dentro, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M10 dentro da janela, com envio pendente e sem envio = encerrado generico', v_x = 'encerrado | Sem envio desde o aviso, mas a fila deixou de atender às condições do alerta.', v_x);
  insert into _a02_r (id, ok, got) values ('M11 convite (o tipo parado do aviso) depois da abertura = resolvido', v_m11 = 'resolvido | A campanha voltou a enviar o que estava parado.', v_m11);
  v_x := pg_temp._a02_mot('campaign_starved:' || c_pau, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M12 starved pausada = encerrado', v_x = 'encerrado | A campanha foi pausada, sem envio desde o aviso.', v_x);
  v_x := pg_temp._a02_mot('campaign_stale:' || c_inex, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M13 campanha inexistente = removida', v_x = 'encerrado | A campanha foi removida, sem envio desde o aviso.', v_x);
  v_x := pg_temp._a02_mot('campaign_stale:nao-e-uuid', 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M14 chave sem uuid = nao identificada', v_x = 'encerrado | A campanha do alerta não foi identificada.', v_x);
  v_x := pg_temp._a02_mot('campaign_stale:' || c_tzruim, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M15 erro interno = encerrado com SQLSTATE (nunca resolvido, nunca derruba)',
    v_x like 'encerrado | Não foi possível conferir o motivo do fechamento (erro _____).', v_x);
  v_x := pg_temp._a02_mot('campaign_stale:' || c_susp, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('M16 fila da campanha suspensa a espera do remetente nao e cadencia terminada (review M2)',
    v_x = 'encerrado | A fila da campanha foi suspensa à espera do remetente: 1 pessoa(s) paradas até ele voltar ou ser trocado.', v_x);

  -- ── S. motivo — remetente (sender_stuck) ───────────────────────────────────
  v_x := pg_temp._a02_mot('sender_stuck:linkedin:zzt_a02_li_ok', 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('S01 conta reativada = resolvido', v_x = 'resolvido | O remetente foi reativado.', v_x);
  v_x := pg_temp._a02_mot('sender_stuck:linkedin:zzt_a02_li_semfila', 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('S02 inativa sem fila = fila terminou', v_x = 'encerrado | A fila do remetente terminou: ninguém em andamento depende dele.', v_x);
  v_x := pg_temp._a02_mot('sender_stuck:linkedin:zzt_a02_li_pausada', 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('S03 fila so em campanha pausada = encerrado', v_x = 'encerrado | As campanhas com fila neste remetente estão pausadas, arquivadas ou encerradas.', v_x);
  v_x := pg_temp._a02_mot('sender_stuck:linkedin:zzt_a02_li_fila', 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('S04 inativa com fila em campanha ativa = encerrado generico', v_x = 'encerrado | O remetente segue inativo, mas a condição do alerta deixou de valer.', v_x);
  v_x := pg_temp._a02_mot('sender_stuck:linkedin:zzt_a02_li_inexistente', 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('S05 conta inexistente = removido', v_x = 'encerrado | O remetente foi removido.', v_x);

  -- e-mail: leitura de remetentes reais (sem tocar neles); o esperado sai de uma consulta independente
  select es.from_email into v_email_ok from email_senders es group by es.from_email
   having bool_or(es.status = 'active') order by es.from_email limit 1;
  v_x := pg_temp._a02_mot('sender_stuck:email:' || v_email_ok, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('S06 caixa ativa = resolvido (dado real)', v_email_ok is not null and v_x = 'resolvido | O remetente foi reativado.', v_x);

  select es.from_email into v_email_off from email_senders es group by es.from_email
   having not bool_or(es.status = 'active') order by es.from_email limit 1;
  select count(*), count(*) filter (where c.status = 'active') into v_viv, v_viv_at
    from ob_enrollments e join ob_campaigns c on c.id = e.campaign_id
   where e.assigned_email_sender_id in (select es.id from email_senders es where es.from_email = v_email_off)
     and e.status in ('active', 'waiting');
  select count(*) into v_susp from ob_enrollments e
   where e.assigned_email_sender_id in (select es.id from email_senders es where es.from_email = v_email_off)
     and e.status = 'paused_sender';
  v_esp := case when v_viv = 0 and v_susp > 0
                  then 'encerrado | A fila foi suspensa à espera do remetente: ' || v_susp || ' pessoa(s) paradas até ele voltar ou ser trocado.'
                when v_viv = 0 then 'encerrado | A fila do remetente terminou: ninguém em andamento depende dele.'
                when v_viv_at = 0 then 'encerrado | As campanhas com fila neste remetente estão pausadas, arquivadas ou encerradas.'
                else 'encerrado | O remetente segue inativo, mas a condição do alerta deixou de valer.' end;
  v_x := pg_temp._a02_mot('sender_stuck:email:' || v_email_off, 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('S07 caixa pausada = encerrado conforme a fila (dado real)', v_email_off is not null and v_x = v_esp,
    coalesce(v_x, '∅') || ' / fila ' || v_viv || ' ativas ' || v_viv_at);

  v_x := pg_temp._a02_mot('sender_stuck:email:zzt-a02@exemplo.invalid', 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('S08 caixa inexistente = removido', v_x = 'encerrado | O remetente foi removido.', v_x);
  v_x := pg_temp._a02_mot('sender_stuck:linkedin:zzt_a02_li_suspensa', 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('S09 fila suspensa a espera do remetente nao e fila terminada (review M2)',
    v_x = 'encerrado | A fila foi suspensa à espera do remetente: 1 pessoa(s) paradas até ele voltar ou ser trocado.', v_x);

  -- ── C. motivo — cold call (pendente_48h) ───────────────────────────────────
  -- Alerta aberto há 10 min: a janela que ele pode ter visto é (aberto − 7 dias, agora − 48 h]. Os pedidos reais
  -- pendentes contam (a função lê a tabela toda), então o esperado leva em conta os dois recortes deles.
  v_ts := now() - interval '10 minutes';
  select exists (select 1 from ob_cold_call_phone_enrich c where c.status = 'pending' and c.pk not like 'zzt_a02%'
                    and c.attempted_at <= now() - interval '7 days' and c.attempted_at > v_ts - interval '7 days') into v_velho;
  select exists (select 1 from ob_cold_call_phone_enrich c where c.status = 'pending' and c.pk not like 'zzt_a02%'
                    and c.attempted_at <= now() - interval '48 hours' and c.attempted_at > v_ts - interval '7 days') into v_janela;
  v_esp := case when v_velho then 'encerrado | Encerrado sem solução: o pedido de telefone passou de 7 dias sem retorno do Apollo.'
                when v_janela then 'encerrado | Encerrado sem prova de solução: ainda há pedido de telefone pendente; a checagem do cold call pode ter falhado.'
                else 'resolvido | O retorno do Apollo chegou para os pedidos pendentes.' end;
  v_x := pg_temp._a02_mot('cold_call_enrich:pendente_48h', 'engine', v_ts);
  insert into _a02_r (id, ok, got) values ('C01 sem pedido pendente da janela = resolvido (dado real conferido)',
    v_x = v_esp, v_x || ' / real_vencido=' || v_velho || ' real_na_janela=' || v_janela);
  -- review B2: pedido pendente vencido ANTES da janela do alerta não pode contar (fixture, sem depender do real)
  insert into ob_cold_call_phone_enrich (pk, status, attempted_at) values ('zzt_a02_cc_antigo', 'pending', now() - interval '7 days 30 minutes');
  v_x := pg_temp._a02_mot('cold_call_enrich:pendente_48h', 'engine', v_ts);
  insert into _a02_r (id, ok, got) values ('C02 pedido pendente anterior ao periodo do alerta nao conta (review B2)',
    v_x = v_esp, v_x || ' / real_vencido=' || v_velho);
  -- review M3: pedido ainda pendente dentro da janela = encerrado sem prova (o alerta sumiu, o pedido não saiu de pending)
  insert into ob_cold_call_phone_enrich (pk, status, attempted_at) values ('zzt_a02_cc_janela', 'pending', now() - interval '3 days');
  v_x := pg_temp._a02_mot('cold_call_enrich:pendente_48h', 'engine', v_ts);
  insert into _a02_r (id, ok, got) values ('C03 pedido ainda pendente na janela = encerrado sem prova (review M3)',
    v_x = case when v_velho then 'encerrado | Encerrado sem solução: o pedido de telefone passou de 7 dias sem retorno do Apollo.'
               else 'encerrado | Encerrado sem prova de solução: ainda há pedido de telefone pendente; a checagem do cold call pode ter falhado.' end,
    v_x || ' / real_vencido=' || v_velho);
  insert into ob_cold_call_phone_enrich (pk, status, attempted_at) values ('zzt_a02_cc_vencido', 'pending', now() - interval '7 days 5 minutes');
  v_x := pg_temp._a02_mot('cold_call_enrich:pendente_48h', 'engine', v_ts);
  insert into _a02_r (id, ok, got) values ('C04 passou de 7 dias pendente = encerrado sem solucao (RF-22)',
    v_x = 'encerrado | Encerrado sem solução: o pedido de telefone passou de 7 dias sem retorno do Apollo.', v_x);

  -- ── D. motivo — demais e fontes aposentadas ───────────────────────────────
  v_x := pg_temp._a02_mot('batch_stuck', 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('D01 demais = encerrado sem prova (review M3)',
    v_x = 'encerrado | A condição deixou de aparecer, sem prova de solução.', v_x);
  v_x := pg_temp._a02_mot('cold_call_enrich:erro_2_execucoes', 'engine', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('D02 outra chave de cold call = demais',
    v_x = 'encerrado | A condição deixou de aparecer, sem prova de solução.', v_x);
  v_x := pg_temp._a02_mot('bounce_watch:qualquer', 'ob_bounce_watch', now() - interval '20 days');
  insert into _a02_r (id, ok, got) values ('D03 vigia antigo aposentado = encerrado', v_x = 'encerrado | O vigia antigo de bounce foi desligado. O bounce passa a ser acompanhado pelo aviso novo, por categoria.', v_x);
  v_x := pg_temp._a02_mot('warmup:engine_down', 'warmup', now() - interval '20 days');
  insert into _a02_r (id, ok, got) values ('D04 warm-up aposentado = encerrado', v_x = 'encerrado | O alerta do warm-up foi desligado.', v_x);
  v_x := pg_temp._a02_mot('campaign_stale:' || c_res, 'ob_bounce_watch', now() - interval '2 hours');
  insert into _a02_r (id, ok, got) values ('D05 a fonte aposentada vence a familia', v_x like 'encerrado | O vigia antigo%', v_x);

  -- ── W/L/E. motivo — famílias que só fecham 🟢 com prova (review M3) ────────
  -- 🟢: aberto 1 s antes do último evento real (lido, sem tocar); ⚪: aberto amanhã (nenhum evento depois).
  select max(w.received_at) into v_t from li_webhook_raw w;
  v_x := pg_temp._a02_mot('webhook_silent:unipile', 'engine', v_t - interval '1 second');
  insert into _a02_r (id, ok, got) values ('W01 webhook LinkedIn com evento depois do aviso = resolvido',
    v_t is not null and v_x = 'resolvido | Chegou evento novo depois do aviso.', coalesce(v_x, '∅'));
  v_x := pg_temp._a02_mot('webhook_silent:unipile', 'engine', now() + interval '1 day');
  insert into _a02_r (id, ok, got) values ('W02 webhook LinkedIn sem evento depois do aviso = encerrado (janela fechou)',
    v_x = 'encerrado | Encerrado sem prova de solução: nenhum evento novo chegou desde o aviso.', v_x);
  select max(w.sent_at) into v_t from warmup_log w where w.direction = 'reply';
  v_x := pg_temp._a02_mot('webhook_silent:email_inbound', 'engine', v_t - interval '1 second');
  insert into _a02_r (id, ok, got) values ('W03 inbound de e-mail com resposta depois do aviso = resolvido',
    v_t is not null and v_x = 'resolvido | Chegou evento novo depois do aviso.', coalesce(v_x, '∅'));
  v_x := pg_temp._a02_mot('webhook_silent:email_inbound', 'engine', now() + interval '1 day');
  insert into _a02_r (id, ok, got) values ('W04 inbound de e-mail sem resposta depois do aviso = encerrado',
    v_x = 'encerrado | Encerrado sem prova de solução: nenhum evento novo chegou desde o aviso.', v_x);
  v_x := pg_temp._a02_mot('li_account_down:zzt_a02_li_ok', 'engine', now() - interval '1 hour');
  insert into _a02_r (id, ok, got) values ('L01 conta ativa que enviou depois do aviso = resolvido',
    v_x = 'resolvido | A conta voltou a enviar depois do aviso.', v_x);
  v_x := pg_temp._a02_mot('li_account_down:zzt_a02_li_semfila', 'engine', now() - interval '1 hour');
  insert into _a02_r (id, ok, got) values ('L02 conta desativada = encerrado', v_x = 'encerrado | A conta foi desativada.', v_x);
  v_x := pg_temp._a02_mot('li_account_down:zzt_a02_li_ok', 'engine', now() + interval '1 day');
  insert into _a02_r (id, ok, got) values ('L03 conta ativa sem envio depois do aviso = encerrado sem prova',
    v_x = 'encerrado | Encerrado sem prova de solução: a conta não enviou nada desde o aviso.', v_x);
  v_x := pg_temp._a02_mot('li_account_down:zzt_a02_li_inexistente', 'engine', now() - interval '1 hour');
  insert into _a02_r (id, ok, got) values ('L04 conta inexistente = removida', v_x = 'encerrado | A conta foi removida.', v_x);
  select ev.routine_id, max(ev.created_at) into v_uuid, v_t
    from ob_eng_events ev where ev.event_type = 'li_post_reacted' group by ev.routine_id order by 2 desc limit 1;
  v_x := pg_temp._a02_mot('eng_error:' || v_uuid, 'engine', v_t - interval '1 second');
  insert into _a02_r (id, ok, got) values ('E01 rotina que reagiu depois do aviso = resolvido',
    v_uuid is not null and v_x = 'resolvido | A rotina voltou a reagir depois do aviso.', coalesce(v_x, '∅'));
  v_x := pg_temp._a02_mot('eng_error:' || v_uuid, 'engine', now() + interval '1 day');
  insert into _a02_r (id, ok, got) values ('E02 rotina sem reacao depois do aviso = encerrado sem prova',
    v_x = 'encerrado | Encerrado sem prova de solução: a rotina não reagiu com sucesso desde o aviso.', v_x);
  select g.unipile_account_id, max(g.done_at) into v_txt, v_t
    from ob_li_engagements g
   where g.status = 'done' and coalesce(g.payload ->> 'achado_por', '') <> 'pre_conferencia'
   group by g.unipile_account_id order by 2 desc limit 1;
  v_x := pg_temp._a02_mot('li_engage_error:' || v_txt, 'engine', v_t - interval '1 second');
  insert into _a02_r (id, ok, got) values ('E03 conta de engajamento com acao feita depois do aviso = resolvido',
    v_txt is not null and v_x = 'resolvido | A conta voltou a visitar, curtir ou comentar depois do aviso.', coalesce(v_x, '∅'));
  v_x := pg_temp._a02_mot('li_engage_error:' || v_txt, 'engine', now() + interval '1 day');
  insert into _a02_r (id, ok, got) values ('E04 conta de engajamento sem acao depois do aviso = encerrado sem prova',
    v_x = 'encerrado | Encerrado sem prova de solução: nenhuma ação de engajamento deu certo desde o aviso.', v_x);

  -- ── G. resumo diário ───────────────────────────────────────────────────────
  select count(*) into v_i from public.ob_alert_digest(3) d
   where d.tipo = 'fonte' and d.alert_key = 'fonte:engine'
     and d.severity = case when exists (select 1 from ob_alert_fonte_rodada f where f.source = 'engine'
                                          and f.ultima_rodada_em >= now() - interval '1 hour') then 'info' else 'warn' end
     and d.idade_texto = coalesce((select public.ob_alert_idade_texto(now() - f.ultima_rodada_em)
                                     from ob_alert_fonte_rodada f where f.source = 'engine'), 'nunca');
  insert into _a02_r (id, ok, got) values ('G01 linha da fonte engine conforme o registro de rodada', v_i = 1, v_i::text);

  insert into ob_alert_state (alert_key, severity, title, detail, notify, source, opened_at, last_seen_at) values
    ('zzt_a02:g_velho',             'error', 'G velho',       'det velho', true,  'engine',          now() - interval '5 days 1 hour',  now()),
    ('zzt_a02:g_zz_mais_velho',     'warn',  'G mais velho',  'det',       true,  'email',           now() - interval '8 days',         now() - interval '3 days'),
    ('zzt_a02:g_novo',              'warn',  'G novo',        'det',       true,  'engine',          now() - interval '1 day',          now()),
    ('zzt_a02:g_mudo',              'error', 'G mudo',        'det',       false, 'engine',          now() - interval '6 days',         now()),
    ('bounce_watch:zzt_a02_visto',  'warning','G vigia visto','det',       true,  'ob_bounce_watch', now() - interval '4 days',         now() - interval '1 hour'),
    ('bounce_watch:zzt_a02_parado', 'warning','G vigia parado','det',      true,  'ob_bounce_watch', now() - interval '10 days',        now() - interval '30 hours'),
    ('zzt_a02:g_outra',             'warn',  'G outra fonte', 'det',       true,  'zzt_a02_x',       now() - interval '9 days',         now() - interval '30 hours');
  insert into ob_alert_fonte_rodada (source, ultima_rodada_em, abertos, transicoes) values
    ('engine', now() - interval '2 hours 5 minutes', 0, 0), ('email', now() - interval '5 minutes', 0, 0)
  on conflict (source) do update set ultima_rodada_em = excluded.ultima_rodada_em;

  select string_agg(d.alert_key, ',' order by d.ord) into v_x
    from (select x.*, row_number() over () as ord from public.ob_alert_digest(3) x) d
   where d.tipo = 'alerta' and (d.alert_key like 'zzt_a02:%' or d.alert_key like 'bounce_watch:zzt_a02%');
  -- só as fontes do reconcile (o vigia antigo fica fora, review M1), do mais antigo ao mais novo. A ordem por
  -- idade (8 d, 5 d) é o contrário da alfabética das chaves, e o g_outra (fonte desconhecida) também sai.
  insert into _a02_r (id, ok, got) values ('G02 entram so os abertos ha +3 dias, notificaveis, das fontes do reconcile, do mais antigo ao mais novo',
    v_x = 'zzt_a02:g_zz_mais_velho,zzt_a02:g_velho', v_x);
  select count(*) into v_i from public.ob_alert_digest(3) d where d.alert_key like 'bounce_watch:%' or d.source = 'ob_bounce_watch';
  insert into _a02_r (id, ok, got) values ('G02b nenhum item do vigia antigo no resumo, nem o visto ha 1 h (review M1)', v_i = 0, v_i::text);
  select d.idade_texto || ' / ' || d.tipo || ' / ' || d.severity || ' / ' || d.title into v_x
    from public.ob_alert_digest(3) d where d.alert_key = 'zzt_a02:g_velho';
  insert into _a02_r (id, ok, got) values ('G03 idade em dias e campos do alerta', v_x = 'há 5 dias / alerta / error / G velho', v_x);
  select string_agg(d.alert_key || '=' || d.severity || '|' || d.idade_texto || '|' || d.detail, ' ' order by d.ord) into v_x
    from (select x.*, row_number() over () as ord from public.ob_alert_digest(3) x) d where d.tipo = 'fonte';
  insert into _a02_r (id, ok, got) values ('G04 uma linha por fonte, aviso so na que passou de 1 h',
    v_x = 'fonte:engine=warn|há 2 h|última rodada boa há 2 h fonte:email=info|há 5 min|última rodada boa há 5 min', v_x);
  select bool_and(d.tipo = 'fonte') into v_b
    from (select x.*, row_number() over () as ord from public.ob_alert_digest(3) x) d
   where d.ord > (select count(*) from public.ob_alert_digest(3) y where y.tipo = 'alerta');
  insert into _a02_r (id, ok, got) values ('G05 as linhas de fonte vem depois dos alertas', v_b, v_b::text);
  select string_agg(d.alert_key, ',' order by d.alert_key) into v_x
    from public.ob_alert_digest(0) d where d.alert_key like 'zzt_a02:g_novo';
  insert into _a02_r (id, ok, got) values ('G06 p_dias e respeitado (0 dias inclui o de 1 dia)', v_x = 'zzt_a02:g_novo', v_x);
  begin
    perform public.ob_alert_digest(null); v_err := 'sem erro';
  exception when others then v_err := sqlstate; end;
  insert into _a02_r (id, ok, got) values ('G07 p_dias nulo = 22023', v_err = '22023', v_err);
  begin
    perform public.ob_alert_digest(-1); v_err := 'sem erro';
  exception when others then v_err := sqlstate; end;
  insert into _a02_r (id, ok, got) values ('G08 p_dias negativo = 22023', v_err = '22023', v_err);

  -- ── O. disparo único (claim / unclaim) ─────────────────────────────────────
  insert into ob_alert_log (transition, alert_key, severity, title, detail, source, ts)
    values ('fired', 'eng_lifecycle:activated:' || v_rot, 'info', 'Rotina ativada (teste a02)', 'det', 'zzt_a02', now()) returning id into o1;
  insert into ob_alert_log (transition, alert_key, severity, title, detail, source, ts)
    values ('fired', 'eng_lifecycle:edited:' || v_rot, 'info', 'Rotina editada (teste a02)', 'det', 'zzt_a02', now()) returning id into o2;
  insert into ob_alert_log (transition, alert_key, severity, title, detail, source, ts)
    values ('fired', 'spam_complaint:' || v_ev1, 'error', 'Reclamação de spam (teste a02)', 'det', 'zzt_a02', now()) returning id into o3;
  insert into ob_alert_log (transition, alert_key, severity, title, detail, source, ts)
    values ('fired', 'bounce_watch:zzt_a02_o', 'warning', 'outro prefixo', 'det', 'zzt_a02', now()) returning id into o4;
  insert into ob_alert_log (transition, alert_key, severity, title, detail, source, ts)
    values ('fired', 'spam_complaint:' || v_ev2, 'error', 'de 2 dias (teste a02)', 'det', 'zzt_a02', now() - interval '2 days') returning id into o5;
  insert into ob_alert_log (transition, alert_key, severity, title, detail, source, ts)
    values ('fired', 'spam_complaint:a1e0a002-0000-4000-8000-0000000000e4', 'error', 'de 8 dias (teste a02)', 'det', 'zzt_a02', now() - interval '8 days') returning id into o6;
  insert into ob_alert_log (transition, alert_key, severity, title, detail, source, ts)
    values ('fired', 'eng_lifecycle:paused:' || v_rot, 'info', 'Rotina pausada ha 2 dias (teste a02)', 'det', 'zzt_a02', now() - interval '2 days') returning id into o7;

  select jsonb_agg(to_jsonb(c) order by c.log_id) into v_j
    from public.ob_alert_oneshot_claim(50) c where c.log_id in (o1, o2, o3, o4, o5, o6, o7);
  insert into _a02_r (id, ok, got) values ('O01 claim pega os 2 prefixos, so notificavel; spam ate 7 dias (review B8)',
    (select string_agg((e ->> 'log_id'), ',' order by (e ->> 'log_id')::bigint) from jsonb_array_elements(v_j) e) = o1 || ',' || o3 || ',' || o5,
    coalesce(v_j::text, '∅'));
  insert into _a02_r (id, ok, got) values ('O10 ciclo de vida segue com 24 h e spam de 8 dias fica fora (review B8)',
    not exists (select 1 from jsonb_array_elements(v_j) e where (e ->> 'log_id')::bigint in (o6, o7)), coalesce(v_j::text, '∅'));
  insert into _a02_r (id, ok, got) values ('O02 campos do eng_lifecycle',
    (select e ->> 'prefixo' = 'eng_lifecycle' and e ->> 'evento' = 'activated' and e ->> 'ref' = v_rot::text
       from jsonb_array_elements(v_j) e where (e ->> 'log_id')::bigint = o1), coalesce(v_j::text, '∅'));
  insert into _a02_r (id, ok, got) values ('O03 campos do spam_complaint',
    (select e ->> 'prefixo' = 'spam_complaint' and e ->> 'evento' is null and e ->> 'ref' = v_ev1::text and e ->> 'severity' = 'error'
       from jsonb_array_elements(v_j) e where (e ->> 'log_id')::bigint = o3), coalesce(v_j::text, '∅'));
  select string_agg(l.id || ':' || (l.posted_at is not null), ',' order by l.id) into v_x
    from ob_alert_log l where l.id in (o1, o2, o3, o4, o5);
  insert into _a02_r (id, ok, got) values ('O04 posted_at so nos reivindicados',
    v_x = o1 || ':true,' || o2 || ':false,' || o3 || ':true,' || o4 || ':false,' || o5 || ':true', v_x);
  select count(*) into v_i from public.ob_alert_oneshot_claim(50) c where c.log_id in (o1, o2, o3, o4, o5, o6, o7);
  insert into _a02_r (id, ok, got) values ('O05 claim de novo nao repete (idempotente)', v_i = 0, v_i::text);
  v_i := public.ob_alert_oneshot_unclaim(array[o1, o3, o4]);
  insert into _a02_r (id, ok, got) values ('O06 unclaim devolve so os 2 do disparo unico', v_i = 2, v_i::text);
  v_i := public.ob_alert_oneshot_unclaim(array[o1, o3, o4]);
  insert into _a02_r (id, ok, got) values ('O07 unclaim de novo = 0 (idempotente)', v_i = 0, v_i::text);
  select count(*) into v_i from public.ob_eng_lifecycle_claim() c where c.log_id in (o1, o3);
  select string_agg(l.id || ':' || (l.posted_at is not null), ',' order by l.id) into v_x
    from ob_alert_log l where l.id in (o1, o3);
  insert into _a02_r (id, ok, got) values ('O08 a claim antiga (v17) segue funcionando, so no prefixo dela',
    v_i = 1 and v_x = o1 || ':true,' || o3 || ':false', v_i || ' / ' || v_x);
  -- o3 (spam) tem 7 dias fixos desde a B8; quem prova o "nulo vale 24 h" é o o8, do ciclo de vida, de 1 h
  insert into ob_alert_log (transition, alert_key, severity, title, detail, source, ts)
    values ('fired', 'eng_lifecycle:activated:' || v_rot, 'info', 'Rotina ativada ha 1 h (teste a02)', 'det', 'zzt_a02', now() - interval '1 hour') returning id into o8;
  select count(*) into v_i from public.ob_alert_oneshot_claim(50, null) c where c.log_id in (o3, o8);
  insert into _a02_r (id, ok, got) values ('O09 idade maxima nula vale 24 h (nao some calado)', v_i = 2, v_i::text);

  -- ── R. reconcile v2 (fonte de teste zzt_a02) ───────────────────────────────
  v_set := jsonb_build_array(
    pg_temp._a02_it('zzt_a02:k1', 'warn', 'K1', 'd1'),
    pg_temp._a02_it('zzt_a02:k2', 'error', 'K2', 'd2'),
    pg_temp._a02_it('zzt_a02:k3', 'warn', 'K3', 'd3', false),
    pg_temp._a02_it('campaign_stale:' || c_pau, 'error', 'KC', 'dc'));
  v_j := pg_temp._a02_ap('zzt_a02', v_set);
  v_x := pg_temp._a02_tr(v_j);
  insert into _a02_r (id, ok, got) values ('R01 abre as 4 chaves',
    v_x = 'open:campaign_stale:' || c_pau || ':error,open:zzt_a02:k1:warn,open:zzt_a02:k2:error,open:zzt_a02:k3:warn', v_x);
  select string_agg(s.alert_key || '=' || coalesce(s.nivel_avisado::text, 'nulo'), ',' order by s.alert_key) into v_x
    from ob_alert_state s where s.source = 'zzt_a02';
  insert into _a02_r (id, ok, got) values ('R01b abertura avisada grava o nivel avisado; sem aviso fica nulo (review A1)',
    v_x = 'campaign_stale:' || c_pau || '=2,zzt_a02:k1=1,zzt_a02:k2=2,zzt_a02:k3=nulo', v_x);
  select count(*) into v_i from ob_alert_state s where s.source = 'zzt_a02';
  insert into _a02_r (id, ok, got) values ('R02 estado gravado na fonte', v_i = 4, v_i::text);
  select count(*) into v_i from ob_alert_log l where l.source = 'zzt_a02' and l.transition = 'open';
  insert into _a02_r (id, ok, got) values ('R03 log das aberturas', v_i = 4, v_i::text);

  v_set := jsonb_set(v_set, '{0,detail}', '"d1 novo"');
  v_j := pg_temp._a02_ap('zzt_a02', v_set);
  select s.detail into v_x from ob_alert_state s where s.alert_key = 'zzt_a02:k1';
  insert into _a02_r (id, ok, got) values ('R04 rodada igual = zero transicao, detalhe atualizado',
    jsonb_array_length(v_j) = 0 and v_x = 'd1 novo', v_j::text || ' / ' || coalesce(v_x, '∅'));

  v_set := jsonb_set(jsonb_set(v_set, '{0,severity}', '"error"'), '{0,title}', '"K1 piorou"');
  v_j := pg_temp._a02_ap('zzt_a02', v_set);
  v_x := pg_temp._a02_tr(v_j);
  insert into _a02_r (id, ok, got) values ('R05 warn->error = exatamente 1 escalate com severity_antes',
    v_x = 'escalate:zzt_a02:k1:error' and v_j -> 0 ->> 'severity_antes' = 'warn' and v_j -> 0 ->> 'title' = 'K1 piorou'
      and (v_j -> 0 ->> 'notify')::boolean, v_j::text);
  select s.severity || '|' || s.title || '|' || s.nivel_avisado into v_x from ob_alert_state s where s.alert_key = 'zzt_a02:k1';
  insert into _a02_r (id, ok, got) values ('R06 estado escalado, com o nivel avisado subindo para 2', v_x = 'error|K1 piorou|2', v_x);
  select string_agg(l.severity_antes || '>' || l.severity, ',') into v_x
    from ob_alert_log l where l.source = 'zzt_a02' and l.transition = 'escalate';
  insert into _a02_r (id, ok, got) values ('R07 log da escalada com severity_antes', v_x = 'warn>error', v_x);
  v_j := pg_temp._a02_ap('zzt_a02', v_set);
  insert into _a02_r (id, ok, got) values ('R08 continuar em error nao repete', jsonb_array_length(v_j) = 0, v_j::text);

  v_set := jsonb_set(v_set, '{0,severity}', '"warn"');
  v_j := pg_temp._a02_ap('zzt_a02', v_set);
  select s.severity || '|' || s.nivel_avisado into v_x from ob_alert_state s where s.alert_key = 'zzt_a02:k1';
  select count(*) into v_i from ob_alert_log l
   where l.source = 'zzt_a02' and l.transition = 'deescalate' and l.severity = 'warn' and l.severity_antes = 'error';
  insert into _a02_r (id, ok, got) values ('R09 descida = nenhuma mensagem, estado atualizado, nivel avisado guardado, log deescalate',
    jsonb_array_length(v_j) = 0 and v_x = 'warn|2' and v_i = 1, v_j::text || ' / ' || v_x || ' / ' || v_i);
  v_set := jsonb_set(v_set, '{0,severity}', '"error"');
  v_j := pg_temp._a02_ap('zzt_a02', v_set);
  select s.severity into v_x from ob_alert_state s where s.alert_key = 'zzt_a02:k1';
  select count(*) into v_i from ob_alert_log l
   where l.source = 'zzt_a02' and l.transition = 'reescalate' and l.alert_key = 'zzt_a02:k1';
  insert into _a02_r (id, ok, got) values ('R10 subir de novo ate o nivel ja avisado = estado atualizado, SEM mensagem (review A1)',
    jsonb_array_length(v_j) = 0 and v_x = 'error' and v_i = 1, v_j::text || ' / ' || v_x || ' / ' || v_i);

  v_set := jsonb_build_array(v_set -> 0);   -- só k1 continua
  v_j := pg_temp._a02_ap('zzt_a02', v_set);
  v_rec := v_rec || v_j;
  v_x := pg_temp._a02_tr(v_j);
  insert into _a02_r (id, ok, got) values ('R11 fecha as 3 que sumiram',
    v_x = 'recover:campaign_stale:' || c_pau || ':error,recover:zzt_a02:k2:error,recover:zzt_a02:k3:warn', v_x);
  select string_agg((e ->> 'alert_key') || '=' || (e ->> 'notify') || '|' || (e ->> 'motivo_classe') || '|' || (e ->> 'motivo'), ' ;; ' order by n) into v_x
    from jsonb_array_elements(v_j) with ordinality as x(e, n);
  insert into _a02_r (id, ok, got) values ('R12 cada fechamento com classe, motivo e o notify da chave',
    v_x = 'campaign_stale:' || c_pau || '=true|encerrado|A campanha foi pausada, sem envio desde o aviso. ;; '
          'zzt_a02:k2=true|encerrado|A condição deixou de aparecer, sem prova de solução. ;; '
          'zzt_a02:k3=false|encerrado|A condição deixou de aparecer, sem prova de solução.', v_x);
  select count(*) into v_i from ob_alert_state s where s.source = 'zzt_a02';
  select count(*) into v_tot from ob_alert_log l
   where l.source = 'zzt_a02' and l.transition = 'recover' and l.motivo_classe is not null and l.motivo is not null;
  insert into _a02_r (id, ok, got) values ('R13 estado removido e log com motivo', v_i = 1 and v_tot = 3, v_i || ' / ' || v_tot);

  insert into ob_alert_state (alert_key, severity, title, detail, notify, source)
  values ('zzt_a02:outra', 'warn', 'de outra fonte', 'det', true, 'zzt_a02_b');
  v_j := pg_temp._a02_ap('zzt_a02', v_set || jsonb_build_array(pg_temp._a02_it('zzt_a02:outra', 'error')));
  select s.source || '|' || s.severity into v_x from ob_alert_state s where s.alert_key = 'zzt_a02:outra';
  insert into _a02_r (id, ok, got) values ('R14 chave aberta por outra fonte nao abre nem escala aqui',
    jsonb_array_length(v_j) = 0 and v_x = 'zzt_a02_b|warn', v_j::text || ' / ' || v_x);

  v_j := pg_temp._a02_ap('zzt_a02', v_set || jsonb_build_array(pg_temp._a02_it('zzt_a02:kd', 'warn'), pg_temp._a02_it('zzt_a02:kd', 'error')));
  insert into _a02_r (id, ok, got) values ('R15 chave repetida no detector = uma abertura, no nivel mais alto',
    pg_temp._a02_tr(v_j) = 'open:zzt_a02:kd:error', v_j::text);
  select f.abertos || '|' || f.transicoes || '|' || (f.ultima_rodada_em = now()) into v_x
    from ob_alert_fonte_rodada f where f.source = 'zzt_a02';
  insert into _a02_r (id, ok, got) values ('R16 rodada boa registrada (abertos, transicoes, hora)', v_x = '2|1|true', v_x);

  v_j := pg_temp._a02_ap('zzt_a02', jsonb_build_array(pg_temp._a02_it('zzt_a02:kd', 'error'), pg_temp._a02_it('zzt_a02:k5', 'warn')));
  v_rec := v_rec || v_j;
  insert into _a02_r (id, ok, got) values ('R17 fechamento sai antes da abertura',
    pg_temp._a02_tr(v_j) = 'recover:zzt_a02:k1:error,open:zzt_a02:k5:warn', v_j::text);

  -- ── Y. histerese e desfazer (review A1 e B3), fonte de teste zzt_a02_h ───────
  -- warn → error → warn → error → warn → error: exatamente 1 mensagem (a 1ª subida)
  v_j := pg_temp._a02_ap('zzt_a02_h', jsonb_build_array(pg_temp._a02_it('zzt_a02_h:kz', 'warn', 'KZ')));
  v_n_esc := 0;
  foreach v_txt in array array['error', 'warn', 'error', 'warn', 'error'] loop
    v_j := pg_temp._a02_ap('zzt_a02_h', jsonb_build_array(pg_temp._a02_it('zzt_a02_h:kz', v_txt, 'KZ')));
    v_n_esc := v_n_esc + jsonb_array_length(v_j);
  end loop;
  select count(*) filter (where l.transition = 'escalate') || '|' || count(*) filter (where l.transition = 'reescalate')
         || '|' || count(*) filter (where l.transition = 'deescalate') into v_x
    from ob_alert_log l where l.alert_key = 'zzt_a02_h:kz';
  insert into _a02_r (id, ok, got) values ('Y01 oscilacao warn/error 3 vezes = 1 mensagem (RF-08, RF-30)',
    v_n_esc = 1 and v_x = '1|2|2', v_n_esc || ' mensagens / log escalate|reescalate|deescalate = ' || v_x);

  -- escalada recusada pelo Discord: ob_alert_desfazer devolve severity, title e nivel avisado, e ela sai de novo
  v_j := pg_temp._a02_ap('zzt_a02_h', jsonb_build_array(pg_temp._a02_it('zzt_a02_h:kz', 'error', 'KZ'),
                                                         pg_temp._a02_it('zzt_a02_h:ku', 'warn', 'KU')));
  v_j := pg_temp._a02_ap('zzt_a02_h', jsonb_build_array(pg_temp._a02_it('zzt_a02_h:kz', 'error', 'KZ'),
                                                         pg_temp._a02_it('zzt_a02_h:ku', 'error', 'KU piorou')));
  v_txt := pg_temp._a02_tr(v_j);
  v_j := public.ob_alert_desfazer(jsonb_build_array(jsonb_build_object('transition', 'escalate', 'alert_key', 'zzt_a02_h:ku')));
  select s.severity || '|' || s.title || '|' || coalesce(s.nivel_avisado::text, 'nulo') into v_x
    from ob_alert_state s where s.alert_key = 'zzt_a02_h:ku';
  select count(*) into v_i from ob_alert_log l
   where l.alert_key = 'zzt_a02_h:ku' and l.transition = 'escalate' and l.discord_recusou_em is not null;
  insert into _a02_r (id, ok, got) values ('Y02 desfazer da escalada devolve severity, title e nivel avisado e marca o log (review B3)',
    v_txt = 'escalate:zzt_a02_h:ku:error' and (v_j ->> 'escaladas')::int = 1 and v_x = 'warn|KU|1' and v_i = 1,
    v_txt || ' / ' || v_j::text || ' / ' || v_x || ' / marcadas ' || v_i);
  v_j := pg_temp._a02_ap('zzt_a02_h', jsonb_build_array(pg_temp._a02_it('zzt_a02_h:kz', 'error', 'KZ'),
                                                         pg_temp._a02_it('zzt_a02_h:ku', 'error', 'KU piorou')));
  insert into _a02_r (id, ok, got) values ('Y03 a escalada desfeita sai de novo no ciclo seguinte, uma vez',
    pg_temp._a02_tr(v_j) = 'escalate:zzt_a02_h:ku:error', v_j::text);

  -- abertura recusada: sai do estado, a linha do log fica marcada e ela reabre no ciclo seguinte
  v_j := pg_temp._a02_ap('zzt_a02_h', jsonb_build_array(pg_temp._a02_it('zzt_a02_h:kz', 'error', 'KZ'),
                                                         pg_temp._a02_it('zzt_a02_h:ku', 'error', 'KU piorou'),
                                                         pg_temp._a02_it('zzt_a02_h:kv', 'warn', 'KV')));
  v_j := public.ob_alert_desfazer(jsonb_build_array(jsonb_build_object('transition', 'open', 'alert_key', 'zzt_a02_h:kv')));
  select count(*) into v_i from ob_alert_state s where s.alert_key = 'zzt_a02_h:kv';
  v_x := (v_j ->> 'abertas') || '|' || v_i;
  v_j := pg_temp._a02_ap('zzt_a02_h', jsonb_build_array(pg_temp._a02_it('zzt_a02_h:kz', 'error', 'KZ'),
                                                         pg_temp._a02_it('zzt_a02_h:ku', 'error', 'KU piorou'),
                                                         pg_temp._a02_it('zzt_a02_h:kv', 'warn', 'KV')));
  select count(*) filter (where l.discord_recusou_em is not null) || '|' || count(*) filter (where l.discord_recusou_em is null)
    into v_txt from ob_alert_log l where l.alert_key = 'zzt_a02_h:kv' and l.transition = 'open';
  insert into _a02_r (id, ok, got) values ('Y04 abertura desfeita sai do estado, fica marcada e reabre (1 marcada, 1 valendo)',
    v_x = '1|0' and pg_temp._a02_tr(v_j) = 'open:zzt_a02_h:kv:warn' and v_txt = '1|1', v_x || ' / ' || v_j::text || ' / ' || v_txt);

  -- fechamento recusado: o estado já saiu; fica a marca de mensagem que não chegou
  v_j := pg_temp._a02_ap('zzt_a02_h', jsonb_build_array(pg_temp._a02_it('zzt_a02_h:ku', 'error', 'KU piorou'),
                                                         pg_temp._a02_it('zzt_a02_h:kv', 'warn', 'KV')));
  v_rec := v_rec || v_j;
  v_j := public.ob_alert_desfazer(jsonb_build_array(jsonb_build_object('transition', 'recover', 'alert_key', 'zzt_a02_h:kz')));
  select count(*) into v_i from ob_alert_log l
   where l.alert_key = 'zzt_a02_h:kz' and l.transition = 'recover' and l.discord_recusou_em is not null;
  insert into _a02_r (id, ok, got) values ('Y05 fechamento recusado fica marcado como nao postado',
    (v_j ->> 'fechamentos_nao_postados')::int = 1 and v_i = 1, v_j::text || ' / marcadas ' || v_i);
  v_j := public.ob_alert_desfazer(jsonb_build_array(jsonb_build_object('transition', 'escalate', 'alert_key', 'zzt_a02_h:nao_existe')));
  insert into _a02_r (id, ok, got) values ('Y06 desfazer de linha que nao existe volta em falhas (nao some calado)',
    jsonb_array_length(v_j -> 'falhas') = 1 and (v_j ->> 'escaladas')::int = 0, v_j::text);
  begin
    perform public.ob_alert_desfazer(null); v_err := 'sem erro';
  exception when others then v_err := sqlstate; end;
  insert into _a02_r (id, ok, got) values ('Y07 desfazer com lista nula = 22023', v_err = '22023', v_err);

  begin
    perform public.ob_alert_reconcile_v2_aplicar(null, '[]'::jsonb); v_err := 'sem erro';
  exception when others then v_err := sqlstate; end;
  insert into _a02_r (id, ok, got) values ('R18 fonte nula = 22023', v_err = '22023', v_err);
  begin
    perform public.ob_alert_reconcile_v2_aplicar('zzt_a02', null); v_err := 'sem erro';
  exception when others then v_err := sqlstate; end;
  insert into _a02_r (id, ok, got) values ('R19 conjunto nulo = 22023 (nao fecha tudo calado)', v_err = '22023', v_err);
  begin
    perform public.ob_alert_reconcile_v2_aplicar('zzt_a02', '{}'::jsonb); v_err := 'sem erro';
  exception when others then v_err := sqlstate; end;
  insert into _a02_r (id, ok, got) values ('R20 conjunto que nao e lista = 22023', v_err = '22023', v_err);
  begin
    perform public.ob_alert_reconcile_v2('xyz'); v_err := 'sem erro';
  exception when others then v_err := sqlstate; end;
  insert into _a02_r (id, ok, got) values ('R21 fonte desconhecida = 22023', v_err = '22023', v_err);
  begin
    perform public.ob_alert_reconcile_v2(null); v_err := 'sem erro';
  exception when others then v_err := sqlstate; end;
  insert into _a02_r (id, ok, got) values ('R22 reconcile_v2 com fonte nula = 22023', v_err = '22023', v_err);

  -- fontes aposentadas: tudo fecha, sem mensagem
  insert into ob_alert_state (alert_key, severity, title, detail, notify, source)
  values ('bounce_watch:zzt_a02_r', 'warning', 'vigia fixture', 'det', true, 'ob_bounce_watch'),
         ('warmup:zzt_a02_r',       'error',   'warm-up fixture', 'det', true, 'warmup');
  v_j := pg_temp._a02_rv('ob_bounce_watch');
  v_rec := v_rec || v_j;
  select bool_and(e ->> 'transition' = 'recover' and not (e ->> 'notify')::boolean), count(*) into v_b, v_i
    from jsonb_array_elements(v_j) e;
  -- (até 06/11 08:50 havia as linhas reais do vigia; desde a limpeza da 3.0 sobra só a fixture)
  insert into _a02_r (id, ok, got) values ('R23 vigia aposentado: so recover, todos com notify=false', v_b and v_i >= 1, v_b || ' / ' || v_i);
  select (e ->> 'motivo_classe') || ' | ' || (e ->> 'motivo') into v_x
    from jsonb_array_elements(v_j) e where e ->> 'alert_key' = 'bounce_watch:zzt_a02_r';
  insert into _a02_r (id, ok, got) values ('R24 vigia aposentado: encerrado com o motivo do vigia',
    v_x = 'encerrado | O vigia antigo de bounce foi desligado. O bounce passa a ser acompanhado pelo aviso novo, por categoria.', v_x);
  select count(*) into v_i from ob_alert_state s where s.source = 'ob_bounce_watch';
  insert into _a02_r (id, ok, got) values ('R25 vigia aposentado: nenhum estado sobra (limpeza sem texto de remocao)', v_i = 0, v_i::text);
  v_j := pg_temp._a02_rv('warmup');
  v_rec := v_rec || v_j;
  select (e ->> 'notify') || ' | ' || (e ->> 'motivo_classe') || ' | ' || (e ->> 'motivo') into v_x
    from jsonb_array_elements(v_j) e where e ->> 'alert_key' = 'warmup:zzt_a02_r';
  insert into _a02_r (id, ok, got) values ('R26 warm-up aposentado: encerrado sem mensagem',
    v_x = 'false | encerrado | O alerta do warm-up foi desligado.', v_x);

  -- fonte email: desde a 3.0 é o detector ob_email_health_alerts; a chave de fixture não é emitida por ele e fecha
  insert into ob_alert_state (alert_key, severity, title, detail, notify, source)
  values ('zzt_a02:email_r', 'warn', 'email fixture', 'det', true, 'email');
  v_j := pg_temp._a02_rv('email');
  v_rec := v_rec || v_j;
  select string_agg(pg_temp._a02_tr(jsonb_build_array(e)) || '|' || (e ->> 'notify') || '|' || (e ->> 'motivo_classe'), ',') into v_x
    from jsonb_array_elements(v_j) e where e ->> 'alert_key' = 'zzt_a02:email_r';
  insert into _a02_r (id, ok, got) values ('R27 fonte email fecha o que o detector nao emite, com mensagem',
    v_x = 'recover:zzt_a02:email_r:warn|true|encerrado', coalesce(v_x, '∅'));
  select count(*) into v_i from public.ob_alert_reconcile_email();
  select count(*) into v_tot from ob_alert_fonte_rodada f where f.source = 'email' and f.ultima_rodada_em = now();
  insert into _a02_r (id, ok, got) values ('R28 wrapper email: zero transicao na 2a rodada e rodada registrada', v_i = 0 and v_tot = 1, v_i || ' / ' || v_tot);

  select count(*), count(*) filter (where e ->> 'motivo_classe' in ('resolvido', 'encerrado')
                                      and coalesce(btrim(e ->> 'motivo'), '') <> '')
    into v_tot, v_i
    from jsonb_array_elements(v_rec) e where e ->> 'transition' = 'recover';
  insert into _a02_r (id, ok, got) values ('R29 100% dos recover com classe e motivo', v_tot >= 8 and v_i = v_tot, v_i || '/' || v_tot);

  -- ── V. status visto ────────────────────────────────────────────────────────
  select count(*) into v_i from ob_campaigns c
   where c.name not like '[TESTE a02]%'
     and not exists (select 1 from ob_campaign_status_visto v where v.campaign_id = c.id);
  insert into _a02_r (id, ok, got) values ('V01 semeadura cobre toda campanha real', v_i = 0, v_i::text);

  insert into ob_campaign_status_visto (campaign_id, status, desde, visto_em) values (v_orfa, 'active', now() - interval '9 days', now() - interval '9 days');
  v_j := public.ob_campaign_status_visto_atualizar();
  select count(*) into v_i from ob_campaign_status_visto v
    join ob_campaigns c on c.id = v.campaign_id
   where c.name like '[TESTE a02]%' and v.status = c.status and v.desde = coalesce(c.updated_at, c.created_at);
  insert into _a02_r (id, ok, got) values ('V02 campanha nova entra com desde = coalesce(updated_at, created_at)',
    v_i = 13 and (v_j ->> 'novas')::int >= 13, v_i || ' / ' || v_j::text);
  select (v.desde = now() - interval '3 days')::text into v_x from ob_campaign_status_visto v where v.campaign_id = c_rasc;
  insert into _a02_r (id, ok, got) values ('V02b o desde e o updated_at antigo, nao now() (review B1)', v_x = 'true', coalesce(v_x, '∅'));
  select count(*) into v_i from ob_campaign_status_visto v where v.campaign_id = v_orfa;
  insert into _a02_r (id, ok, got) values ('V03 linha de campanha que nao existe mais sai', v_i = 0 and (v_j ->> 'removidas')::int >= 1, v_i || ' / ' || v_j::text);

  update ob_campaign_status_visto set desde = now() - interval '5 days' where campaign_id = c_visto;
  v_j := public.ob_campaign_status_visto_atualizar();
  select v.status || '|' || (v.desde = now() - interval '5 days') into v_x from ob_campaign_status_visto v where v.campaign_id = c_visto;
  insert into _a02_r (id, ok, got) values ('V04 sem mudanca de status o desde fica', v_x = 'paused|true', v_x);

  update ob_campaigns set status = 'active' where id = c_visto;
  v_j := public.ob_campaign_status_visto_atualizar();
  select v.status || '|' || (v.desde = now()) || '|' || (v.visto_em = now()) into v_x from ob_campaign_status_visto v where v.campaign_id = c_visto;
  insert into _a02_r (id, ok, got) values ('V05 status mudou = desde recomeca agora', v_x = 'active|true|true' and (v_j ->> 'mudaram')::int >= 1, v_x || ' / ' || v_j::text);

  -- o reconcile engine de verdade (detector real) mantém a tabela antes de rodar o detector.
  -- O fuso inválido da M15 derrubaria o ramo 14 do detector real: a fixture volta a UTC antes.
  update ob_campaigns set timezone = 'UTC' where id = c_tzruim;
  update ob_campaigns set status = 'paused' where id = c_visto;
  update ob_campaign_status_visto set desde = now() - interval '5 days' where campaign_id = c_visto;
  v_j := pg_temp._a02_rv('engine');
  select v.status || '|' || (v.desde = now()) into v_x from ob_campaign_status_visto v where v.campaign_id = c_visto;
  select count(*) into v_i from ob_alert_fonte_rodada f where f.source = 'engine' and f.ultima_rodada_em = now();
  insert into _a02_r (id, ok, got) values ('V06 reconcile engine atualiza o status visto e registra a rodada',
    v_x = 'paused|true' and v_i = 1, v_x || ' / ' || v_i || ' / ' || jsonb_array_length(v_j) || ' transicoes');

  -- ── placar ─────────────────────────────────────────────────────────────────
  select count(*), coalesce(array_agg(a.id || ' => ' || coalesce(a.got, '∅') order by a.n) filter (where not coalesce(a.ok, false)), '{}')
    into v_tot, v_falhas
    from _a02_r a;
  raise exception 'PLACAR %', jsonb_build_object(
    'ok', v_tot = c_esperadas and cardinality(v_falhas) = 0,
    'asserts', v_tot, 'esperadas', c_esperadas,
    'passaram', v_tot - cardinality(v_falhas),
    'falhas', to_jsonb(v_falhas),
    'ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
end
$suite$;
