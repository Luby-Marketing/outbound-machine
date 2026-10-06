-- =============================================================================
-- 029_ob_li_comment_watch.test.sql — Tarefa 6.0 (prd-comentarios-linkedin), com o review
-- Leitura das respostas aos comentarios: a agenda e as oito transicoes de acompanhamento do
-- escritor unico v4, a funcao do cron ob_li_comment_watch (dry-run e real), os CORPOS REAIS
-- da acao watch reexecutados sobre a linha que o cron enfileira (#77, #108) e o inventario
-- dos leitores ("resposta ao comentario nao e resposta da campanha", RF-40).
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza. O
-- >>> net.http_post do modo real e transacional (#51): nada chega a edge.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48).
-- >>> Mercados, contas, campanha, leads e matriculas sinteticos (_t29).
--
-- RELOGIO (#91): now() e congelado na transacao. A janela usa o truque da 8.0: o fuso do
-- mercado sintetico e escolhido pela hora UTC atual para a hora local ser sempre 14h.
--
-- LINHAS REAIS: os contadores do cron sao globais. A suite nao depende deles: a asercao 20
-- confere o dry-run pela DIFERENCA contra uma linha de base, a 21 mede o lote pela diferenca, e
-- a 24 compara dry-run e real no mesmo retrato. A 24 so e instavel com linha real travada por
-- outra transacao (a edge escrevendo): o real pula, o dry-run conta.
--
-- QUANDO RODAR: fora dos minutos :x5 e :x9 (ob_tick_linkedin e ob_eng_tick reservam baldes das
-- contas reais) e do :37 (o cron deste acompanhamento). Com linhas reais no ledger, o modo real
-- chama ob_li_reserve_read nas contas REAIS e segura o UPDATE de li_senders ate o rollback.
--
-- SEGREDO (asercao 23): a suite APAGA a linha LI_PUSH_SECRET de vault.secrets numa
-- SUBTRANSACAO que termina em erro, e a volta e conferida na mesma asercao. Leitores
-- concorrentes enxergam a linha (MVCC); a trava de linha dura milissegundos.
--
-- FORA DA SUITE, registrado: `secret_lookup_failed` (exige quebrar o acesso ao Vault), a trava
-- consultiva (exige uma segunda sessao: na mesma, pg_try_advisory_xact_lock e reentrante) e
-- `nao_devida` (inalcancavel com a linha travada pelo proprio cron).
--
-- Bloco G: o JSON de v_corpos foi CAPTURADO pela suite Node rodando o index.ts de producao.
-- NAO edite a mao: rode `node ob-li-engage.unit.test.mjs --atualizar-corpos`; o teste 117b da
-- suite Node confere que este bloco e identico ao capturado.
-- =============================================================================
do $suite$
declare
  c_total constant int := 40;

  c_camp  constant uuid := '00000000-0000-4000-8000-0000000c2901';
  c_lead  constant uuid := '00000000-0000-4000-8000-0000000d2901';
  c_lead2 constant uuid := '00000000-0000-4000-8000-0000000d2902';
  c_enr   constant uuid := '00000000-0000-4000-8000-0000000e2901';
  c_enr2  constant uuid := '00000000-0000-4000-8000-0000000e2902';
  c_seq   constant uuid := '00000000-0000-4000-8000-0000000f2901';
  c_step  constant uuid := '00000000-0000-4000-8000-0000000a2903';
  c_s_lik constant uuid := '00000000-0000-4000-8000-0000000a2902';
  c_url   constant text := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage';
  c_tpl_md5 constant text := '7a9b51aed88ddaecf5d1676fa8c0f252';

  -- >>> CORPOS CAPTURADOS (gerado; nao editar a mao)
  v_corpos jsonb := $corpos${"gerado_por":"ob-li-engage.unit.test.mjs","observacao":"Corpos que a acao watch da edge ob-li-engage manda ao ob_li_record_engagement, capturados rodando o index.ts de producao. Reexecutados no Postgres pela suite 029, sobre a linha que o cron ob_li_comment_watch enfileira (#108). Regerar com --atualizar-corpos.","cenarios":[{"nome":"watch_resposta_do_lead_avisada","preparo":"agendada","chamadas":[{"transition":"reply_received","patch":{"reply_comment_id":"7505726583668842496","lead_replied_at":"2026-09-16T14:10:00.000Z"}},{"transition":"reply_claim","patch":{}}],"espera":{"respondeu":true,"avisado":true,"sumido":false,"proxima":"nula","eventos":1,"leitura_provada":false}},{"nome":"watch_so_terceiros","preparo":"agendada","chamadas":[{"transition":"watch_read","patch":{}}],"espera":{"respondeu":false,"avisado":false,"sumido":false,"proxima":"inalterada","eventos":0,"leitura_provada":true}},{"nome":"watch_comentario_sumido","preparo":"agendada","chamadas":[{"transition":"comment_gone","patch":{}}],"espera":{"respondeu":false,"avisado":false,"sumido":true,"proxima":"nula","eventos":0,"leitura_provada":false}},{"nome":"watch_retentativa_do_aviso","preparo":"aviso_pendente","chamadas":[{"transition":"reply_claim","patch":{}}],"espera":{"respondeu":true,"avisado":true,"sumido":false,"proxima":"nula","eventos":0,"leitura_provada":false}},{"nome":"watch_aviso_falhou","preparo":"agendada","chamadas":[{"transition":"reply_received","patch":{"reply_comment_id":"7505726583668842496","lead_replied_at":"2026-09-16T14:10:00.000Z"}},{"transition":"reply_claim","patch":{}},{"transition":"reply_unclaim","patch":{}}],"espera":{"respondeu":true,"avisado":false,"sumido":false,"proxima":"nula","eventos":1,"leitura_provada":false}},{"nome":"watch_ultima_leitura_nao_provada","preparo":"final_despachada","chamadas":[],"espera":{"respondeu":false,"avisado":false,"sumido":false,"proxima":"mais_1h","eventos":0,"leitura_provada":false}},{"nome":"watch_ultima_leitura_provada","preparo":"final_despachada","chamadas":[{"transition":"watch_read","patch":{}}],"espera":{"respondeu":false,"avisado":false,"sumido":false,"proxima":"nula","eventos":0,"leitura_provada":true}}]}$corpos$::jsonb;

  v_tz text; v_off int;
  v_r jsonb; v_r2 jsonb; v_r3 jsonb; v_base jsonb; v_real jsonb; v_diff jsonb;
  v_sec_real jsonb; v_sec_dry jsonb; v_sec_ok boolean;
  v_id uuid; v_id2 uuid; v_id3 uuid; v_id4 uuid; v_like uuid;
  r_devida uuid; r_final uuid; r_recarga uuid; r_seca uuid; r_inativa uuid; r_expirada uuid; r_futura uuid;
  r_optout uuid; r_aviso uuid; r_aviso_velho uuid; r_aviso_semhook uuid; r_optout_aviso uuid;
  r_aviso_sumido uuid; r_aviso_inativa uuid;
  v_fechadas uuid[] := '{}'; v_duas uuid[] := '{}'; v_cheia uuid[] := '{}';
  v_row public.ob_li_engagements%rowtype;
  v_row2 public.ob_li_engagements%rowtype;
  v_n int; v_n2 int; v_base_lote int; v_txt text; v_txt2 text; v_md5 text; v_md5b text; v_ok boolean; v_detail text;
  v_ts timestamptz; v_tokens numeric; v_ids jsonb; v_enr_md5 text;
  v_sc jsonb; v_call jsonb; v_esp jsonb; v_next_antes timestamptz; v_ev_antes int;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t29_res(name text, ok boolean, detail text) on commit drop;
  delete from _t29_res;

  create or replace function pg_temp._t29_erro(p_sql text)
  returns text language plpgsql as $h$
  declare v_m text;
  begin
    execute p_sql;
    return 'SEM_ERRO';
  exception when others then
    get stacked diagnostics v_m = message_text;
    return sqlstate || ' :: ' || v_m;
  end $h$;

  -- Comentario publicado como a edge o deixa (queued -> in_flight -> done), numa conta.
  create or replace function pg_temp._t29_done(p_acc text, p_n int,
    p_lead uuid default '00000000-0000-4000-8000-0000000d2901',
    p_enr  uuid default '00000000-0000-4000-8000-0000000e2901')
  returns uuid language plpgsql as $h$
  declare v_r jsonb; v_id uuid; v_num text := lpad(p_n::text, 5, '0');
  begin
    v_r := public.ob_li_record_engagement(null, 'queued', jsonb_build_object(
      'action', 'comment', 'campaign_id', '00000000-0000-4000-8000-0000000c2901',
      'enrollment_id', p_enr, 'step_id', '00000000-0000-4000-8000-0000000a2903',
      'lead_id', p_lead, 'unipile_account_id', p_acc,
      'post_id', 'urn:li:activity:79290000000000' || v_num,
      'post_url', 'https://www.linkedin.com/feed/update/urn:li:activity:79290000000000' || v_num || '/',
      'posted_at', now() - interval '3 days', 'comment_language', 'pt-BR',
      'comment_text', 'Comentario sintetico da suite 029, com mais de trinta caracteres.'));
    v_id := (v_r->>'engagement_id')::uuid;
    perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
    perform public.ob_li_record_engagement(v_id, 'done', jsonb_build_object(
      'comment_id', '75290000000000' || v_num, 'payload', jsonb_build_object('http', 201)));
    return v_id;
  end $h$;

  -- Checagem devida: o comentario saiu ha p_ago, e a proxima leitura venceu agora.
  create or replace function pg_temp._t29_devida(p_id uuid, p_ago interval)
  returns void language sql as $h$
    update public.ob_li_engagements
       set done_at = now() - p_ago, watch_until = now() - p_ago + interval '14 days',
           next_watch_at = now() - interval '1 second'
     where id = p_id;
  $h$;

  -- O que o cron poe no lote (o que SAI): avisos com e sem leitura e checagens.
  create or replace function pg_temp._t29_lote(p jsonb)
  returns int language sql as $h$
    select coalesce((p->>'avisos')::int, 0) + coalesce((p->>'avisos_sem_leitura')::int, 0)
         + coalesce((p->>'checagens')::int, 0);
  $h$;

  -- ============================ CENARIO SINTETICO ===========================
  v_off := 14 - extract(hour from now() at time zone 'UTC')::int;
  v_tz := case when v_off >= 0 then 'Etc/GMT-' || v_off else 'Etc/GMT+' || (-v_off) end;

  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active, discord_webhook_url)
  values ('_t29',      v_tz, 9, 18, false, true, 'https://discord.com/api/webhooks/0/_t29'),
         ('_t29fecha', v_tz, 0, 1,  false, true, 'https://discord.com/api/webhooks/0/_t29fecha'),
         ('_t29sem',   v_tz, 9, 18, false, true, null);
  insert into public.li_senders (unipile_account_id, display_name, market, active, provider_id,
                                 read_tokens, read_tokens_max, read_refill_per_hour, read_tokens_refilled_at)
  values ('_t29_conta',   '_t29 conta',   '_t29',      true,  'ACo_t29_conta', 20, 20, 60, now()),
         ('_t29_fechada', '_t29 fechada', '_t29fecha', true,  'ACo_t29_fech',  20, 20, 60, now()),
         ('_t29_seca',    '_t29 seca',    '_t29',      true,  'ACo_t29_seca',  0,  20, 60, now()),
         ('_t29_recarga', '_t29 recarga', '_t29',      true,  'ACo_t29_reca',  0,  20, 60, now() - interval '1 hour'),
         ('_t29_inativa', '_t29 inativa', '_t29',      false, 'ACo_t29_inat',  20, 20, 60, now()),
         ('_t29_semhook', '_t29 semhook', '_t29sem',   true,  'ACo_t29_semh',  20, 20, 60, now()),
         ('_t29_duas',    '_t29 duas',    '_t29',      true,  'ACo_t29_duas',  2,  20, 60, now()),
         ('_t29_cheia',   '_t29 cheia',   '_t29',      true,  'ACo_t29_chei',  20, 20, 60, now());
  insert into public.ob_leads (id, first_name, last_name) values (c_lead, '_t29', 'lead');
  -- lead com opt-out pelo booleano do proprio lead (uma das quatro fontes do dono, #131)
  insert into public.ob_leads (id, first_name, last_name, do_not_contact) values (c_lead2, '_t29', 'optout', true);
  -- campanha PAUSADA de proposito: ler a thread nao olha status de campanha (asercao 24)
  insert into public.ob_campaigns (id, name, status) values (c_camp, '_t29 campanha', 'paused');
  insert into public.ob_sequences (id, campaign_id, name, version, is_active) values (c_seq, c_camp, '_t29 seq', 'A', true);
  insert into public.ob_steps (id, sequence_id, sort_order, type, content) values
    (c_s_lik, c_seq, 1, 'linkedin_react_post', '{"reaction_type":"linkedin_like"}'::jsonb),
    (c_step,  c_seq, 2, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb);
  insert into public.ob_enrollments (id, lead_id, campaign_id, sequence_id, status, assigned_linkedin_account)
  values (c_enr, c_lead, c_camp, c_seq, 'active', '_t29_conta'),
         (c_enr2, c_lead2, c_camp, c_seq, 'active', '_t29_conta');
  select md5(row(e.*)::text) into v_enr_md5 from public.ob_enrollments e where e.id = c_enr;

  -- ##################### A) AGENDA NO done (E) ##############################
  v_id := pg_temp._t29_done('_t29_conta', 1);
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t29_res values ('01 done de comentario agenda: watch_until = done_at + 14 dias e next_watch_at = done_at + 2 h, com horario explicito',
    v_row.done_at = now() and v_row.watch_until = now() + interval '14 days' and v_row.next_watch_at = now() + interval '2 hours',
    format('done=%s until=%s next=%s', v_row.done_at, v_row.watch_until, v_row.next_watch_at));

  v_r := public.ob_li_record_engagement(null, 'queued', jsonb_build_object(
    'action','like','campaign_id',c_camp,'enrollment_id',c_enr,'step_id',c_s_lik,'lead_id',c_lead,
    'unipile_account_id','_t29_conta','post_id','urn:li:activity:7929000000000099999','post_url','https://x/like'));
  v_like := (v_r->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_like, 'done', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_like;
  insert into _t29_res values ('02 done de curtida nao agenda nada (so comentario tem thread)',
    v_row.status = 'done' and v_row.watch_until is null and v_row.next_watch_at is null, v_row.status);

  v_txt := pg_temp._t29_erro(format('select public.ob_li_record_engagement(null, ''queued'', %L::jsonb)',
    jsonb_build_object('action','comment','campaign_id',c_camp,'enrollment_id',c_enr,'step_id',c_step,'lead_id',c_lead,
      'unipile_account_id','_t29_conta','post_id','urn:li:activity:7929000000000088888','post_url','https://x/2',
      'next_watch_at', now() - interval '1 day')::text));
  v_txt2 := pg_temp._t29_erro(format('select public.ob_li_record_engagement(%L, ''done'', ''{"lead_replied_at":"2026-09-16T00:00:00Z"}''::jsonb)', v_id));
  insert into _t29_res values ('03 a agenda e a resposta NAO entram por patch: 22023 com mensagem propria',
    v_txt like '22023 :: %colunas de acompanhamento%' and v_txt2 like '22023 :: %colunas de acompanhamento%',
    v_txt || ' | ' || v_txt2);

  -- ##################### B) watch_dispatched, a agenda por dentro ##############
  v_r := public.ob_li_record_engagement(v_id, 'watch_dispatched', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t29_res values ('04 checagem ainda nao devida: no-op checagem_nao_devida e nada muda',
    (v_r->>'noop')::boolean and v_r->>'motivo' = 'checagem_nao_devida'
    and v_row.next_watch_at = now() + interval '2 hours' and not (v_row.payload ? 'watch_despachos'), v_r::text);

  -- cada horario da agenda, conferido um a um: o comentario saiu ha X, a checagem venceu agora
  v_ok := true; v_detail := '';
  for v_n, v_ts in
    select k, now() - o from unnest(array['2 hours','6 hours','1 day','2 days','4 days','7 days','10 days','14 days']::interval[])
                          with ordinality u(o, k)
  loop
    perform pg_temp._t29_devida(v_id, now() - v_ts);
    v_r := public.ob_li_record_engagement(v_id, 'watch_dispatched', '{}'::jsonb);
    select * into v_row from public.ob_li_engagements where id = v_id;
    v_ok := v_ok and not (v_r->>'noop')::boolean
      and v_row.next_watch_at is not distinct from coalesce(
          (select v_row.done_at + o from unnest(array['2 hours','6 hours','1 day','2 days','4 days','7 days','10 days','14 days']::interval[])
                                   with ordinality u(o, k) where k = v_n + 1),
          now() + interval '1 hour');
    v_detail := v_detail || format('[%s %s] ', v_n, v_row.next_watch_at - v_row.done_at);
  end loop;
  insert into _t29_res values ('05 a agenda horario por horario: +2 h -> 6 h -> 1 -> 2 -> 4 -> 7 -> 10 -> 14 dias, e a ULTIMA fica devida de novo em 1 h (review M1)',
    v_ok, v_detail);

  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t29_res values ('06 cada despacho conta em watch_despachos (8 na agenda inteira) e carimba o ultimo; a ultima ganhou 1 retentativa e nada diz que foi lida',
    (v_row.payload->>'watch_despachos')::int = 8 and (v_row.payload->>'watch_ultimo_despacho')::timestamptz = now()
    and (v_row.payload->>'watch_retentativas')::int = 1 and not (v_row.payload ? 'watch_ultima_leitura_provada')
    and not (v_row.payload ? 'watch_encerrado'),
    v_row.payload::text);

  v_id2 := pg_temp._t29_done('_t29_conta', 2);
  perform pg_temp._t29_devida(v_id2, interval '2 days 1 hour');
  update public.ob_li_engagements set next_watch_at = done_at + interval '2 hours' where id = v_id2;
  v_r := public.ob_li_record_engagement(v_id2, 'watch_dispatched', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id2;
  insert into _t29_res values ('07 checagens vencidas juntas (fim de semana) viram UMA leitura, e a agenda pula para a proxima futura',
    v_row.next_watch_at = v_row.done_at + interval '4 days' and (v_row.payload->>'watch_despachos')::int = 1
    and not (v_row.payload ? 'watch_retentativas'),
    format('next-done=%s despachos=%s', v_row.next_watch_at - v_row.done_at, v_row.payload->>'watch_despachos'));

  -- ##################### C) a ultima leitura (M1), prazo, resposta, aviso, sumido ####
  -- v_id: done ha 14 dias, ultima checagem despachada uma vez (retentativa 1, devida em 1 h).
  update public.ob_li_engagements set next_watch_at = now() - interval '1 second' where id = v_id;
  v_r := public.ob_li_record_engagement(v_id, 'watch_dispatched', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  v_ok := v_row.next_watch_at = now() + interval '1 hour' and (v_row.payload->>'watch_retentativas')::int = 2
          and not (v_row.payload ? 'watch_encerrado');
  update public.ob_li_engagements set next_watch_at = now() - interval '1 second' where id = v_id;
  v_r2 := public.ob_li_record_engagement(v_id, 'watch_dispatched', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t29_res values ('08 a ULTIMA checagem volta no maximo 2 vezes; a terceira sem leitura provada encerra como sem_leitura_provada (10 despachos)',
    v_ok and not (v_r2->>'noop')::boolean and v_row.next_watch_at is null
    and v_row.payload->>'watch_encerrado' = 'sem_leitura_provada' and (v_row.payload->>'watch_retentativas')::int = 2
    and (v_row.payload->>'watch_despachos')::int = 10, v_row.payload::text);

  -- watch_read: do meio so carimba; da ultima (depois dos 14 dias) encerra, inclusive depois do sem_leitura_provada
  v_r := public.ob_li_record_engagement(v_id2, 'watch_read', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id2;
  v_ok := not (v_r->>'noop')::boolean and v_row.next_watch_at = v_row.done_at + interval '4 days'
          and (v_row.payload->>'watch_leituras_provadas')::int = 1
          and (v_row.payload->>'watch_ultima_leitura_provada')::timestamptz = now() and not (v_row.payload ? 'watch_encerrado');
  v_r := public.ob_li_record_engagement(v_id, 'watch_read', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  v_ok := v_ok and v_row.next_watch_at is null and v_row.payload->>'watch_encerrado' = 'agenda_cumprida';
  v_id3 := pg_temp._t29_done('_t29_conta', 3);
  perform pg_temp._t29_devida(v_id3, interval '14 days 1 hour');
  perform public.ob_li_record_engagement(v_id3, 'watch_dispatched', '{}'::jsonb);
  v_r := public.ob_li_record_engagement(v_id3, 'watch_read', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id3;
  insert into _t29_res values ('09 watch_read: leitura provada do meio so carimba; a da ultima checagem encerra a agenda (agenda_cumprida)',
    v_ok and v_row.next_watch_at is null and v_row.payload->>'watch_encerrado' = 'agenda_cumprida'
    and (v_row.payload->>'watch_leituras_provadas')::int = 1, v_row.payload::text);

  -- E1 do review: a ultima despachada e NUNCA lida x a lida sem resposta
  v_id4 := pg_temp._t29_done('_t29_conta', 4);
  perform pg_temp._t29_devida(v_id4, interval '14 days 1 hour');
  perform public.ob_li_record_engagement(v_id4, 'watch_dispatched', '{}'::jsonb);
  select * into v_row2 from public.ob_li_engagements where id = v_id4;
  insert into _t29_res values ('10 E1 do review: a ultima checagem despachada e nunca lida continua devida (+1 h) e se distingue da lida sem resposta',
    v_row2.next_watch_at = now() + interval '1 hour' and not (v_row2.payload ? 'watch_ultima_leitura_provada')
    and v_row.next_watch_at is null and v_row.payload ? 'watch_ultima_leitura_provada',
    v_row2.payload::text || ' | ' || v_row.payload::text);

  v_r := public.ob_li_record_engagement(v_id4, 'watch_expired', '{"motivo":"opt_out"}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id4;
  v_r2 := public.ob_li_record_engagement(v_id4, 'watch_read', '{}'::jsonb);
  v_r3 := public.ob_li_record_engagement(v_id4, 'watch_dispatched', '{}'::jsonb);
  v_ok := v_row.next_watch_at is null and v_row.payload->>'watch_encerrado' = 'opt_out'
          and v_r2->>'motivo' = 'acompanhamento_encerrado' and v_r3->>'motivo' = 'acompanhamento_encerrado';
  v_r := public.ob_li_record_engagement(v_id2, 'watch_expired', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id2;
  v_txt := pg_temp._t29_erro(format('select public.ob_li_record_engagement(%L, ''watch_expired'', ''{"motivo":"cansou"}''::jsonb)',
    pg_temp._t29_done('_t29_conta', 5)));
  insert into _t29_res values ('11 watch_expired encerra com motivo (prazo por padrao, opt_out); depois dele nem leitura nem despacho reabrem; motivo desconhecido e 22023',
    v_ok and v_row.next_watch_at is null and v_row.payload->>'watch_encerrado' = 'prazo'
    and v_txt like '22023 :: %motivo de watch_expired invalido: cansou%', v_txt);

  v_id := pg_temp._t29_done('_t29_conta', 6);
  select count(*) into v_n from public.ob_activities where event_type = 'li_comment_reply_received' and lead_id = c_lead;
  v_r := public.ob_li_record_engagement(v_id, 'reply_received',
    jsonb_build_object('reply_comment_id', '7529111111111111111', 'lead_replied_at', '2020-01-01T00:00:00Z'));
  select * into v_row from public.ob_li_engagements where id = v_id;
  select payload into v_r2 from public.ob_activities where event_type = 'li_comment_reply_received' and payload->>'engagement_id' = v_id::text;
  insert into _t29_res values ('12 reply_received registra a PRIMEIRA resposta: ids e horario (limitado ao done_at), encerra a agenda e grava o evento',
    v_row.lead_replied_at = v_row.done_at and v_row.reply_comment_id = '7529111111111111111' and v_row.next_watch_at is null
    and v_r->>'event_type' = 'li_comment_reply_received'
    and (select external_id from public.ob_activities where id = (v_r->>'activity_id')::uuid) = '7529111111111111111'
    and v_r2->>'comment_id' = v_row.comment_id and v_r2 ? 'lead_replied_at'
    and (select count(*) from public.ob_activities where event_type = 'li_comment_reply_received' and lead_id = c_lead) = v_n + 1,
    coalesce(v_r2::text, '(sem evento)'));

  v_r := public.ob_li_record_engagement(v_id, 'reply_received', jsonb_build_object('reply_comment_id', '7529222222222222222'));
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t29_res values ('13 segunda resposta do lead e no-op: nao troca o id nem grava outro evento',
    v_r->>'motivo' = 'resposta_ja_registrada' and v_row.reply_comment_id = '7529111111111111111'
    and (select count(*) from public.ob_activities where event_type = 'li_comment_reply_received' and lead_id = c_lead) = v_n + 1,
    v_r::text);

  v_txt := pg_temp._t29_erro(format('select public.ob_li_record_engagement(%L, ''reply_received'', ''{}''::jsonb)', pg_temp._t29_done('_t29_conta', 7)));
  v_md5 := pg_temp._t29_erro(format('select public.ob_li_record_engagement(%L, ''reply_received'', %L::jsonb)', v_id,
    jsonb_build_object('reply_comment_id', '1', 'reply_text', 'o texto da resposta nao entra')::text));
  insert into _t29_res values ('14 reply_received sem reply_comment_id e recusado, e qualquer outra chave (o TEXTO) tambem (LGPD)',
    v_txt like '22023 :: %exige reply_comment_id%' and v_md5 like '22023 :: %nao aceita no patch: reply_text%',
    v_txt || ' | ' || v_md5);

  v_r := public.ob_li_record_engagement(v_id, 'reply_claim', '{}'::jsonb);
  v_r2 := public.ob_li_record_engagement(v_id, 'reply_claim', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t29_res values ('15 reply_claim reivindica uma vez; a segunda e no-op (transicao repetida sem segundo aviso)',
    (v_r->>'claimed')::boolean and v_row.reply_notified_at = now()
    and (v_r2->>'noop')::boolean and not (v_r2->>'claimed')::boolean and v_r2->>'motivo' = 'aviso_ja_reivindicado',
    v_r::text || ' | ' || v_r2::text);

  v_r := public.ob_li_record_engagement(v_id, 'reply_unclaim', '{}'::jsonb);
  v_r2 := public.ob_li_record_engagement(v_id, 'reply_unclaim', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  v_ok := v_row.reply_notified_at is null and (v_row.payload->>'aviso_falhas')::int = 1 and v_r2->>'motivo' = 'aviso_nao_reivindicado';
  v_r := public.ob_li_record_engagement(v_id, 'reply_claim', '{}'::jsonb);
  v_txt := pg_temp._t29_erro(format('select public.ob_li_record_engagement(%L, ''reply_claim'', ''{}''::jsonb)', pg_temp._t29_done('_t29_conta', 8)));
  insert into _t29_res values ('16 reply_unclaim desfaz so o reivindicado; a retentativa reivindica de novo; sem resposta registrada nao ha o que avisar',
    v_ok and (v_r->>'claimed')::boolean and v_txt like '22023 :: %reply_claim sem resposta registrada%', v_txt);

  -- reply_abandoned (review m1, decisao 12)
  v_id := pg_temp._t29_done('_t29_conta', 9);
  perform public.ob_li_record_engagement(v_id, 'reply_received', jsonb_build_object('reply_comment_id', '7529000000000000009'));
  v_r := public.ob_li_record_engagement(v_id, 'reply_abandoned', '{"motivo":"opt_out"}'::jsonb);
  v_r2 := public.ob_li_record_engagement(v_id, 'reply_abandoned', '{}'::jsonb);
  v_r3 := public.ob_li_record_engagement(v_id, 'reply_claim', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  v_ok := not (v_r->>'noop')::boolean and v_row.payload->>'aviso_abandonado' = 'opt_out'
          and (v_row.payload->>'aviso_abandonado_em')::timestamptz = now()
          and v_r2->>'motivo' = 'aviso_ja_abandonado' and v_r3->>'motivo' = 'aviso_abandonado'
          and not (v_r3->>'claimed')::boolean and v_row.reply_notified_at is null;
  v_id2 := pg_temp._t29_done('_t29_conta', 10);
  perform public.ob_li_record_engagement(v_id2, 'reply_received', jsonb_build_object('reply_comment_id', '7529000000000000010'));
  perform public.ob_li_record_engagement(v_id2, 'reply_claim', '{}'::jsonb);
  v_r := public.ob_li_record_engagement(v_id2, 'reply_abandoned', '{}'::jsonb);
  v_txt := pg_temp._t29_erro(format('select public.ob_li_record_engagement(%L, ''reply_abandoned'', ''{}''::jsonb)', pg_temp._t29_done('_t29_conta', 11)));
  insert into _t29_res values ('17 reply_abandoned carimba o motivo e o horario; depois dele o claim e no-op (nada sai); aviso ja reivindicado nao se abandona; sem resposta e 22023',
    v_ok and v_r->>'motivo' = 'aviso_ja_reivindicado' and v_txt like '22023 :: %reply_abandoned sem resposta registrada%',
    v_row.payload::text || ' | ' || v_txt);

  v_id2 := pg_temp._t29_done('_t29_conta', 12);
  perform public.ob_li_record_engagement(v_id2, 'comment_gone', '{}'::jsonb);
  v_r := public.ob_li_record_engagement(v_id2, 'comment_gone', '{}'::jsonb);
  v_r2 := public.ob_li_record_engagement(v_id2, 'reply_received', jsonb_build_object('reply_comment_id', '9'));
  select * into v_row from public.ob_li_engagements where id = v_id2;
  insert into _t29_res values ('18 comment_gone encerra; repetido e no-op; resposta depois do sumico nao registra',
    v_row.comment_gone_at = now() and v_row.next_watch_at is null and v_r->>'motivo' = 'comentario_ja_sumido'
    and v_r2->>'motivo' = 'comentario_sumido' and v_row.lead_replied_at is null, v_row::text);

  select string_agg(x, ' | ') into v_txt from (
    select pg_temp._t29_erro(format('select public.ob_li_record_engagement(%L, ''watch_dispatched'', ''{}''::jsonb)', v_like)) x
    union all select pg_temp._t29_erro('select public.ob_li_record_engagement(null, ''reply_claim'', ''{}''::jsonb)')
    union all select pg_temp._t29_erro(format('select public.ob_li_record_engagement(%L, ''comment_gone'', ''{}''::jsonb)', gen_random_uuid()))
    union all select pg_temp._t29_erro(format('select public.ob_li_record_engagement(%L, ''watch_read'', ''{"next_watch_at":"2030-01-01"}''::jsonb)', v_id))
    union all select pg_temp._t29_erro(format('select public.ob_li_record_engagement(%L, ''watch_retry'', ''{}''::jsonb)', v_id))) z;
  insert into _t29_res values ('19 acompanhamento so em comentario done com comment_id, linha existente e patch das chaves da transicao; watch_retry nao existe mais',
    v_txt like '22023 :: %so vale para comentario done com comment_id%'
    and v_txt like '%22023 :: %reply_claim exige uma linha que ja existe%'
    and v_txt like '%22023 :: %nao existe%'
    and v_txt like '%22023 :: %watch_read nao aceita no patch: next_watch_at%'
    and v_txt like '%22023 :: %transicao invalida: watch_retry%', v_txt);

  -- ##################### D) ob_li_comment_watch: dry-run x real ################
  -- linha de base ANTES das linhas do cron (linhas reais podem existir): o dry-run e conferido
  -- pela diferenca.
  v_base := public.ob_li_comment_watch(500, true);
  v_base_lote := pg_temp._t29_lote(v_base);

  -- cabeca de fila (E4 do review): 55 checagens de um mercado FECHADO, vencidas antes de tudo
  for v_n in 200..254 loop
    v_id := pg_temp._t29_done('_t29_fechada', v_n);
    perform pg_temp._t29_devida(v_id, interval '2 days');
    update public.ob_li_engagements set next_watch_at = now() - interval '1 day' where id = v_id;
    v_fechadas := v_fechadas || v_id;
  end loop;
  r_devida := pg_temp._t29_done('_t29_conta', 20);    perform pg_temp._t29_devida(r_devida, interval '6 hours');
  -- a ultima checagem despachada ha 1 h e nunca lida: o cron a ve de novo (M1)
  r_final := pg_temp._t29_done('_t29_conta', 21);     perform pg_temp._t29_devida(r_final, interval '14 days 1 hour');
  perform public.ob_li_record_engagement(r_final, 'watch_dispatched', '{}'::jsonb);
  update public.ob_li_engagements set next_watch_at = now() - interval '2 seconds' where id = r_final;
  r_recarga := pg_temp._t29_done('_t29_recarga', 22); perform pg_temp._t29_devida(r_recarga, interval '6 hours');
  r_seca := pg_temp._t29_done('_t29_seca', 23);       perform pg_temp._t29_devida(r_seca, interval '6 hours');
  r_inativa := pg_temp._t29_done('_t29_inativa', 24); perform pg_temp._t29_devida(r_inativa, interval '6 hours');
  r_expirada := pg_temp._t29_done('_t29_conta', 25);  perform pg_temp._t29_devida(r_expirada, interval '17 days 1 second');
  r_futura := pg_temp._t29_done('_t29_conta', 26);
  r_optout := pg_temp._t29_done('_t29_conta', 27, c_lead2, c_enr2); perform pg_temp._t29_devida(r_optout, interval '6 hours');
  r_aviso := pg_temp._t29_done('_t29_conta', 28);
  perform public.ob_li_record_engagement(r_aviso, 'reply_received', jsonb_build_object('reply_comment_id', '7529000000000000028'));
  r_aviso_velho := pg_temp._t29_done('_t29_conta', 29);
  perform public.ob_li_record_engagement(r_aviso_velho, 'reply_received', jsonb_build_object('reply_comment_id', '7529000000000000029'));
  update public.ob_li_engagements
     set payload = payload || jsonb_build_object('resposta_detectada_em', now() - interval '3 days 1 second'),
         lead_replied_at = now() - interval '3 days 1 second'
   where id = r_aviso_velho;
  r_aviso_semhook := pg_temp._t29_done('_t29_semhook', 30);
  perform public.ob_li_record_engagement(r_aviso_semhook, 'reply_received', jsonb_build_object('reply_comment_id', '7529000000000000030'));
  r_optout_aviso := pg_temp._t29_done('_t29_conta', 31, c_lead2, c_enr2);
  perform public.ob_li_record_engagement(r_optout_aviso, 'reply_received', jsonb_build_object('reply_comment_id', '7529000000000000031'));
  -- avisos que nao da para reler: comentario sumido (numa conta SEM token) e conta inativa
  r_aviso_sumido := pg_temp._t29_done('_t29_seca', 32);
  perform public.ob_li_record_engagement(r_aviso_sumido, 'reply_received', jsonb_build_object('reply_comment_id', '7529000000000000032'));
  perform public.ob_li_record_engagement(r_aviso_sumido, 'comment_gone', '{}'::jsonb);
  r_aviso_inativa := pg_temp._t29_done('_t29_inativa', 33);
  perform public.ob_li_record_engagement(r_aviso_inativa, 'reply_received', jsonb_build_object('reply_comment_id', '7529000000000000033'));
  for v_n in 40..42 loop
    v_id := pg_temp._t29_done('_t29_duas', v_n); perform pg_temp._t29_devida(v_id, interval '1 day'); v_duas := v_duas || v_id;
  end loop;
  for v_n in 50..61 loop
    v_id := pg_temp._t29_done('_t29_cheia', v_n); perform pg_temp._t29_devida(v_id, interval '2 days'); v_cheia := v_cheia || v_id;
  end loop;

  select md5(string_agg(row(e.*)::text, ',' order by e.id)) into v_md5
    from public.ob_li_engagements e where e.lead_id in (c_lead, c_lead2);
  select md5(string_agg(row(s.*)::text, ',' order by s.unipile_account_id)) into v_md5b
    from public.li_senders s where s.unipile_account_id like '\_t29\_%';
  select count(*) into v_n from net.http_request_queue where url = c_url;

  v_r := public.ob_li_comment_watch(500, true);
  select jsonb_object_agg(k, (v_r->>k)::int - coalesce((v_base->>k)::int, 0)) into v_diff
    from jsonb_object_keys(v_r) k where k not in ('ok', 'dry_run');
  insert into _t29_res values ('20 dry-run pela diferenca: avisos com e sem leitura, 15 checagens (recarga do balde, 10 por conta), janela da CONTA, sem token, inativa, prazo, opt-out, abandono, sem webhook',
    (v_r->>'dry_run')::boolean and (v_r->>'ok')::boolean
    and v_diff = '{"candidatas":83,"avisos":1,"avisos_sem_leitura":2,"checagens":15,"expiradas":1,"avisos_abandonados":1,"opt_out":2,"fora_da_janela":55,"limite_por_conta":2,"sem_token_de_leitura":2,"conta_indisponivel":1,"aviso_sem_webhook":1,"nao_devida":0,"chamadas":6}'::jsonb,
    v_diff::text);

  v_r2 := public.ob_li_comment_watch(v_base_lote + 18, true);
  v_r3 := public.ob_li_comment_watch(v_base_lote + 17, true);
  insert into _t29_res values ('21 E4 do review: o lote conta so o que SAI - 55 checagens de mercado fechado na frente nao seguram as 18 que saem, e o lote para no limite',
    pg_temp._t29_lote(v_r2) - v_base_lote = 18 and pg_temp._t29_lote(v_r3) - v_base_lote = 17
    and (v_r2->>'checagens')::int - (v_base->>'checagens')::int = 15,
    format('lote %s / %s (base %s)', pg_temp._t29_lote(v_r2), pg_temp._t29_lote(v_r3), v_base_lote));

  insert into _t29_res values ('22 dry-run sem escrita: ledger, baldes de leitura e fila do pg_net intocados (#55)',
    (select md5(string_agg(row(e.*)::text, ',' order by e.id)) from public.ob_li_engagements e where e.lead_id in (c_lead, c_lead2)) = v_md5
    and (select md5(string_agg(row(s.*)::text, ',' order by s.unipile_account_id)) from public.li_senders s
          where s.unipile_account_id like '\_t29\_%') = v_md5b
    and (select count(*) from net.http_request_queue where url = c_url) = v_n, v_n::text);

  -- segredo ausente, numa subtransacao desfeita (ver o cabecalho)
  select read_tokens into v_tokens from public.li_senders where unipile_account_id = '_t29_conta';
  begin
    delete from vault.secrets where name = 'LI_PUSH_SECRET';
    v_sec_real := public.ob_li_comment_watch(500, false);
    v_sec_dry := public.ob_li_comment_watch(500, true);
    v_sec_ok := (select read_tokens from public.li_senders where unipile_account_id = '_t29_conta') = v_tokens
      and (select count(*) from net.http_request_queue where url = c_url) = v_n
      and (select md5(string_agg(row(e.*)::text, ',' order by e.id)) from public.ob_li_engagements e where e.lead_id in (c_lead, c_lead2)) = v_md5;
    raise exception using errcode = 'T2902', message = 'desfaz a remocao do segredo';
  exception when sqlstate 'T2902' then null;
  end;
  insert into _t29_res values ('23 segredo ausente: real e dry-run devolvem secret_ausente ANTES de reserva, escrita ou chamada; o segredo volta com a subtransacao',
    v_sec_real = '{"ok": false, "dry_run": false, "motivo": "secret_ausente"}'::jsonb
    and v_sec_dry = '{"ok": false, "dry_run": true, "motivo": "secret_ausente"}'::jsonb
    and v_sec_ok and exists (select 1 from vault.decrypted_secrets where name = 'LI_PUSH_SECRET' and coalesce(decrypted_secret, '') <> ''),
    coalesce(v_sec_real::text, '(nulo)') || ' | ' || coalesce(v_sec_dry::text, '(nulo)'));

  v_real := public.ob_li_comment_watch(500, false);
  insert into _t29_res values ('24 real e dry-run no mesmo retrato dao os MESMOS contadores (campanha pausada nao muda nada: ler nao e ato)',
    (v_real - 'dry_run') = (v_r - 'dry_run') and not (v_real->>'dry_run')::boolean,
    v_real::text);

  select * into v_row from public.ob_li_engagements where id = r_devida;
  select * into v_row2 from public.ob_li_engagements where id = r_recarga;
  insert into _t29_res values ('25 real: a checagem reservada virou watch_dispatched (agenda para done_at + 1 dia), inclusive a da conta que so tinha token pela recarga',
    v_row.next_watch_at = v_row.done_at + interval '1 day' and (v_row.payload->>'watch_despachos')::int = 1
    and v_row2.next_watch_at = v_row2.done_at + interval '1 day' and (v_row2.payload->>'watch_despachos')::int = 1,
    v_row.next_watch_at::text || ' | ' || v_row2.next_watch_at::text);

  insert into _t29_res values ('26 real: janela fechada, sem token e conta inativa mantem a checagem DEVIDA e sem despacho (#61)',
    (select count(*) from public.ob_li_engagements
      where id = any (v_fechadas) and next_watch_at = now() - interval '1 day' and not (payload ? 'watch_despachos')) = 55
    and (select count(*) from public.ob_li_engagements
          where id in (r_seca, r_inativa) and next_watch_at = now() - interval '1 second' and not (payload ? 'watch_despachos')) = 2,
    null);

  insert into _t29_res values ('27 real: prazo -> watch_expired prazo; opt-out -> watch_expired opt_out e aviso abandonado opt_out; aviso vencido -> abandonado prazo (decisao 12, review m1)',
    (select next_watch_at is null and payload->>'watch_encerrado' = 'prazo' from public.ob_li_engagements where id = r_expirada)
    and (select next_watch_at is null and payload->>'watch_encerrado' = 'opt_out' and not (payload ? 'watch_despachos')
           from public.ob_li_engagements where id = r_optout)
    and (select reply_notified_at is null and payload->>'aviso_abandonado' = 'opt_out' from public.ob_li_engagements where id = r_optout_aviso)
    and (select reply_notified_at is null and payload->>'aviso_abandonado' = 'prazo' from public.ob_li_engagements where id = r_aviso_velho)
    and (select not (payload ? 'aviso_abandonado') from public.ob_li_engagements where id = r_aviso_semhook),
    null);

  insert into _t29_res values ('28 real: UMA leitura por item que le (conta -3, recarga 19, duas 0, cheia 10); aviso sem leitura nao reserva (seca 0, inativa 20)',
    (select read_tokens from public.li_senders where unipile_account_id = '_t29_conta') = v_tokens - 3
    and (select read_tokens from public.li_senders where unipile_account_id = '_t29_recarga') = 19
    and (select floor(read_tokens) from public.li_senders where unipile_account_id = '_t29_duas') = 0
    and (select floor(read_tokens) from public.li_senders where unipile_account_id = '_t29_cheia') = 10
    and (select read_tokens from public.li_senders where unipile_account_id = '_t29_seca') = 0
    and (select read_tokens from public.li_senders where unipile_account_id = '_t29_inativa') = 20,
    (select string_agg(unipile_account_id || '=' || read_tokens, ' ') from public.li_senders where unipile_account_id like '\_t29\_%'));

  select convert_from(q.body, 'UTF8')::jsonb->'engagement_ids' into v_ids
    from net.http_request_queue q
   where q.url = c_url and convert_from(q.body, 'UTF8')::jsonb->>'action' = 'watch'
     and convert_from(q.body, 'UTF8')::jsonb->'engagement_ids' ? r_devida::text;
  select count(*) into v_n2 from net.http_request_queue q
   where q.url = c_url and convert_from(q.body, 'UTF8')::jsonb->>'action' = 'watch'
     and coalesce(q.headers->>'x-li-secret', '') <> ''
     and (convert_from(q.body, 'UTF8')::jsonb->'engagement_ids'
          ?| (select array_agg(x::text) from unnest(array[r_recarga, r_aviso_sumido, r_aviso_inativa] || v_duas || v_cheia) x));
  insert into _t29_res values ('29 real: UMA chamada por conta com x-li-secret; na da conta o aviso pendente vem antes das checagens; avisos sem leitura vao nas contas deles; o resto fica fora',
    v_ids = jsonb_build_array(r_aviso::text, r_final::text, r_devida::text) and v_n2 = 5
    and (select count(*) from net.http_request_queue where url = c_url) = v_n + (v_real->>'chamadas')::int
    and exists (select 1 from net.http_request_queue q where q.url = c_url
                 and convert_from(q.body, 'UTF8')::jsonb->'engagement_ids' = jsonb_build_array(r_aviso_sumido::text))
    and exists (select 1 from net.http_request_queue q where q.url = c_url
                 and convert_from(q.body, 'UTF8')::jsonb->'engagement_ids' = jsonb_build_array(r_aviso_inativa::text))
    and not exists (select 1 from net.http_request_queue q where q.url = c_url
                     and convert_from(q.body, 'UTF8')::jsonb->'engagement_ids' ?| (
                       select array_agg(x::text) from unnest(v_fechadas || array[r_seca, r_inativa, r_expirada, r_futura,
                         r_optout, r_optout_aviso, r_aviso_velho, r_aviso_semhook]) x)),
    coalesce(v_ids::text, '(sem corpo)'));

  select * into v_row from public.ob_li_engagements where id = r_final;
  insert into _t29_res values ('30 real (M1): a ULTIMA checagem nunca lida saiu de novo e segue devida em +1 h (2 retentativas, 2 despachos)',
    v_row.next_watch_at = now() + interval '1 hour' and (v_row.payload->>'watch_retentativas')::int = 2
    and (v_row.payload->>'watch_despachos')::int = 2 and not (v_row.payload ? 'watch_encerrado'), v_row.payload::text);

  insert into _t29_res values ('31 real: a retentativa do aviso nao escreve no ledger (so a edge, ao reler ou nao, reivindica)',
    (select count(*) from public.ob_li_engagements
      where id in (r_aviso, r_aviso_sumido, r_aviso_inativa) and reply_notified_at is null
        and not (payload ? 'watch_despachos') and not (payload ? 'aviso_tentativas') and not (payload ? 'aviso_abandonado')) = 3,
    null);

  -- ############ E) #108: o corpo enfileirado alimenta o escritor como a edge ##########
  -- As ids da chamada da conta recebem os corpos capturados na suite Node: r_devida, "resposta do
  -- lead achada e avisada"; r_final, "leitura provada da ultima checagem".
  v_ok := v_ids ? r_devida::text and v_ids ? r_final::text;
  select c into v_sc from jsonb_array_elements(v_corpos->'cenarios') c where c->>'nome' = 'watch_resposta_do_lead_avisada';
  for v_call in select c from jsonb_array_elements(coalesce(v_sc->'chamadas', '[]'::jsonb)) c loop
    v_r := public.ob_li_record_engagement(r_devida, v_call->>'transition', v_call->'patch');
  end loop;
  select c into v_sc from jsonb_array_elements(v_corpos->'cenarios') c where c->>'nome' = 'watch_ultima_leitura_provada';
  for v_call in select c from jsonb_array_elements(coalesce(v_sc->'chamadas', '[]'::jsonb)) c loop
    v_r := public.ob_li_record_engagement(r_final, v_call->>'transition', v_call->'patch');
  end loop;
  select * into v_row from public.ob_li_engagements where id = r_devida;
  select * into v_row2 from public.ob_li_engagements where id = r_final;
  insert into _t29_res values ('32 #108: as ids que o cron enfileirou + os corpos da edge = resposta registrada e avisada; ultima checagem lida e encerrada',
    v_ok and v_sc is not null and v_row.lead_replied_at is not null and v_row.reply_notified_at is not null
    and v_row.next_watch_at is null and v_row.reply_comment_id is not null
    and exists (select 1 from public.ob_activities where event_type = 'li_comment_reply_received'
                 and payload->>'engagement_id' = r_devida::text)
    and v_row2.next_watch_at is null and v_row2.payload->>'watch_encerrado' = 'agenda_cumprida',
    coalesce(v_row2.payload::text, '(sem linha)'));

  -- ############ F) resposta ao comentario NAO e resposta da campanha (RF-40) #######
  insert into _t29_res values ('33 a matricula segue active e intocada depois das respostas ao comentario (nem stop-on-reply, nem next_run_at)',
    (select md5(row(e.*)::text) from public.ob_enrollments e where e.id = c_enr) = v_enr_md5
    and (select status from public.ob_enrollments where id = c_enr) = 'active', null);

  insert into _t29_res values ('34 supressao do v1, dono do opt-out, funil e messages_received ignoram o evento de resposta ao comentario',
    (select count(*) from public.ob_eng_lead_suppression(array[c_lead])) = 0
    and (select count(*) from public.ob_lead_opt_out(array[c_lead])) = 0
    and coalesce((select f.total_replied from public.ob_campaign_funnel f where f.campaign_id = c_camp), 0) = 0
    and not exists (select 1 from public.messages_received m where m.lead_id = c_lead::text or m.ob_enrollment_id = c_enr),
    null);

  -- o evento vai para 2 dias atras; se a view o contasse como envio, last_dispatch_at seria ele
  update public.ob_activities set created_at = now() - interval '2 days'
   where campaign_id = c_camp and event_type in ('li_post_commented', 'li_post_liked', 'li_profile_visited');
  update public.ob_activities set created_at = now() where campaign_id = c_camp and event_type = 'li_comment_reply_received';
  insert into _t29_res values ('35 ob_campaign_health nao conta li_comment_reply_received como envio',
    (select h.last_dispatch_at = now() - interval '2 days' from public.ob_campaign_health h where h.campaign_id = c_camp),
    (select h.last_dispatch_at::text from public.ob_campaign_health h where h.campaign_id = c_camp));

  -- Inventario INVERTIDO (review m4): em TODOS os schemas, so o escritor cita o evento, e nenhum
  -- leitor de ob_activities usa lista negativa, padrao ou funcao sobre event_type. Excecao
  -- nomeada: ob_lead_history_v (historico, mostra todo evento). Leitores pela API ficam fora.
  select string_agg(nome, ', ' order by nome) into v_txt from (
    select n.nspname || '.' || p.proname as nome from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname not in ('pg_catalog', 'information_schema') and p.prolang <> 12
       and p.prosrc like '%li_comment_reply_received%'
    union all
    select n.nspname || '.' || c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where c.relkind in ('v', 'm') and n.nspname not in ('pg_catalog', 'information_schema')
       and pg_get_viewdef(c.oid) like '%li_comment_reply_received%') x;
  select string_agg(nome, ', ' order by nome) into v_txt2 from (
    select n.nspname || '.' || p.proname as nome, p.prosrc as src
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname not in ('pg_catalog', 'information_schema') and p.prolang <> 12
       and p.prosrc ilike '%ob_activities%'
    union all
    select n.nspname || '.' || c.relname, pg_get_viewdef(c.oid)
      from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where c.relkind in ('v', 'm') and n.nspname not in ('pg_catalog', 'information_schema')
       and pg_get_viewdef(c.oid) ilike '%ob_activities%') y
   where y.nome not in ('public.ob_lead_history_v')
     and (y.src ~* $re$event_type\)?(::text)?\s*(<>|!=|\mnot\s+in\M|\mnot\s+i?like\M|\mnot\s+similar\M|!~|~|\mi?like\M|\msimilar\M)$re$
       or y.src ~* $re$\m(split_part|right|left|substr|substring|starts_with|position|strpos|lower|upper)\s*\(\s*[\w.]*event_type$re$
       or y.src ~* $re$\mnot\s*\(\s*[\w.]*event_type$re$);
  -- canarios: os tres padroes pegam o que devem e nao pegam lista positiva
  v_ok := 'where a.event_type <> ''x''' ~* $re$event_type\)?(::text)?\s*(<>|!=|\mnot\s+in\M|\mnot\s+i?like\M|\mnot\s+similar\M|!~|~|\mi?like\M|\msimilar\M)$re$
    and 'where split_part(a.event_type, ''_'', 1) = ''li''' ~* $re$\m(split_part|right|left|substr|substring|starts_with|position|strpos|lower|upper)\s*\(\s*[\w.]*event_type$re$
    and 'where not (a.event_type = any (x))' ~* $re$\mnot\s*\(\s*[\w.]*event_type$re$
    and not ('where a.event_type in (''a'')' ~* $re$event_type\)?(::text)?\s*(<>|!=|\mnot\s+in\M|\mnot\s+i?like\M|\mnot\s+similar\M|!~|~|\mi?like\M|\msimilar\M)$re$);
  insert into _t29_res values ('36 inventario em todos os schemas: so o escritor unico cita li_comment_reply_received, e nenhum leitor de ob_activities filtra event_type por lista negativa, padrao ou funcao (excecao nomeada: ob_lead_history_v)',
    v_ok and v_txt = 'public.ob_li_record_engagement' and v_txt2 is null,
    coalesce(v_txt, '(ninguem)') || ' / suspeitos=' || coalesce(v_txt2, '(nenhum)'));

  insert into _t29_res values ('37 nem o escritor nem o cron chamam ob_stop_on_reply ou escrevem em messages_received',
    not exists (select 1 from pg_proc p
                 where p.oid in (to_regprocedure('public.ob_li_record_engagement(uuid, text, jsonb)'),
                                 to_regprocedure('public.ob_li_comment_watch(integer, boolean)'))
                   and (p.prosrc ilike '%ob_stop_on_reply%' or p.prosrc ilike '%messages_received%')), null);

  -- ################### G) corpos REAIS da watch reexecutados (#77) ################
  for v_sc in select c from jsonb_array_elements(coalesce(v_corpos->'cenarios', '[]'::jsonb)) c loop
    v_ok := false;
    v_detail := null;
    begin
      v_id := pg_temp._t29_done('_t29_conta', 100 + (select count(*) from _t29_res)::int);
      if v_sc->>'preparo' = 'final_despachada' then
        perform pg_temp._t29_devida(v_id, interval '14 days 1 hour');
        perform public.ob_li_record_engagement(v_id, 'watch_dispatched', '{}'::jsonb);
      elsif v_sc->>'preparo' = 'aviso_pendente' then
        perform public.ob_li_record_engagement(v_id, 'reply_received', jsonb_build_object('reply_comment_id', '7529000000000009999'));
        perform public.ob_li_record_engagement(v_id, 'reply_claim', '{}'::jsonb);
        perform public.ob_li_record_engagement(v_id, 'reply_unclaim', '{}'::jsonb);
      end if;
      select next_watch_at into v_next_antes from public.ob_li_engagements where id = v_id;
      select count(*) into v_ev_antes from public.ob_activities where event_type = 'li_comment_reply_received' and payload->>'engagement_id' = v_id::text;

      for v_call in select c from jsonb_array_elements(v_sc->'chamadas') c loop
        v_r := public.ob_li_record_engagement(v_id, v_call->>'transition', v_call->'patch');
      end loop;

      v_esp := v_sc->'espera';
      select * into v_row from public.ob_li_engagements where id = v_id;
      select count(*) into v_n from public.ob_activities where event_type = 'li_comment_reply_received' and payload->>'engagement_id' = v_id::text;
      v_ok := (v_row.lead_replied_at is not null) = (v_esp->>'respondeu')::boolean
        and (v_row.reply_notified_at is not null) = (v_esp->>'avisado')::boolean
        and (v_row.comment_gone_at is not null) = (v_esp->>'sumido')::boolean
        and (v_row.payload ? 'watch_ultima_leitura_provada') = (v_esp->>'leitura_provada')::boolean
        and case v_esp->>'proxima'
              when 'nula' then v_row.next_watch_at is null
              when 'mais_1h' then v_row.next_watch_at = now() + interval '1 hour'
              when 'inalterada' then v_row.next_watch_at is not distinct from v_next_antes
            end
        and v_n - v_ev_antes = (v_esp->>'eventos')::int
        and v_row.status = 'done';
      v_detail := format('respondeu=%s avisado=%s sumido=%s lida=%s next=%s eventos=%s',
        v_row.lead_replied_at is not null, v_row.reply_notified_at is not null, v_row.comment_gone_at is not null,
        v_row.payload ? 'watch_ultima_leitura_provada', v_row.next_watch_at, v_n - v_ev_antes);
      raise exception using errcode = 'T2901', message = 'desfaz o cenario';
    exception
      when sqlstate 'T2901' then null;
      when others then
        v_ok := false;
        v_detail := 'ERRO ' || sqlstate || ': ' || sqlerrm;
    end;
    insert into _t29_res values ('G ' || (v_sc->>'nome') || ' (corpos reais da watch)', v_ok, v_detail);
  end loop;

  select count(*) into v_n from _t29_res where name like 'G %';
  insert into _t29_res values ('38 o bloco G rodou TODOS os cenarios capturados (e havia pelo menos 7)',
    v_n = jsonb_array_length(coalesce(v_corpos->'cenarios', '[]'::jsonb)) and v_n >= 7, v_n::text);

  -- ####################### H) catalogo e arquivo = banco ####################
  select count(*) into v_n from pg_proc p
   where p.oid in (to_regprocedure('public.ob_li_record_engagement(uuid, text, jsonb)'),
                   to_regprocedure('public.ob_li_comment_watch(integer, boolean)'))
     and p.prosecdef and p.proconfig = array['search_path=public, pg_temp']
     and not has_function_privilege('anon', p.oid, 'execute')
     and not has_function_privilege('authenticated', p.oid, 'execute')
     and has_function_privilege('service_role', p.oid, 'execute');
  select string_agg(p.proname || '=' || md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g'))), ',' order by p.proname)
    into v_txt from pg_proc p
   where p.oid in (to_regprocedure('public.ob_li_record_engagement(uuid, text, jsonb)'),
                   to_regprocedure('public.ob_li_comment_watch(integer, boolean)'));
  insert into _t29_res values ('39 as duas funcoes blindadas (#117) e arquivo = banco pelo md5 normalizado (#111)',
    v_n = 2 and v_txt = 'ob_li_comment_watch=1fe63368bdc2bc304deab412d478da94,ob_li_record_engagement=9ad402feb859f4f794fe6593f581e0a4',
    v_n || ' ' || coalesce(v_txt, '(nada)'));

  insert into _t29_res values ('40 template semeado em br e us = texto do arquivo (e = padrao da edge, teste 122 da Node), e a fila dos avisos tem indice',
    (select count(*) from public.li_market_config where market in ('br','us') and md5(discord_template_comment) = c_tpl_md5) = 2
    and exists (select 1 from pg_indexes where indexname = 'idx_ob_li_eng_reply_unnotified'
                 and indexdef like '%lead_replied_at IS NOT NULL%reply_notified_at IS NULL%'),
    (select string_agg(market || '=' || coalesce(md5(discord_template_comment), 'null'), ' ') from public.li_market_config where market in ('br','us')));

  -- ===================== PLACAR, com guarda (#48) ===========================
  -- `ok` NULL e FALHA: uma asercao que nao consegue decidir nao pode sumir do placar.
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail
    from _t29_res where name not like 'G %';
  select v_pass + count(*) filter (where ok), v_fail + count(*) filter (where ok is not true) into v_pass, v_fail
    from _t29_res where name like 'G %';
  select count(*) into v_n from _t29_res where name not like 'G %';
  if v_n <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes numeradas (% PASS no total).', v_n, c_total, v_pass;
  end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t29_res where ok is not true;
  raise exception E'PLACAR 029 (acompanhamento das respostas aos comentarios): %/% PASS (% numeradas + % cenarios G)\nFALHAS:\n%',
    v_pass, v_pass + v_fail, c_total, v_pass + v_fail - c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
