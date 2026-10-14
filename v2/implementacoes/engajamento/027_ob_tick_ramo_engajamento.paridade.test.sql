-- =============================================================================
-- 027_ob_tick_ramo_engajamento.paridade.test.sql — Tarefa 5.0 (prd-comentarios-linkedin)
-- Paridade do DRY-RUN do ob_tick antes e depois do patch 027, e a campanha sintetica do
-- tamanho da piloto somando exatamente a propria classificacao.
--
-- >>> RODE DENTRO DE UMA TRANSACAO REPEATABLE READ, e ela recusa rodar fora disso:
-- >>>   begin isolation level repeatable read;  <este arquivo>  rollback;
-- >>> Os dois dry-runs tem de ver o MESMO retrato: com READ COMMITTED cada comando do
-- >>> tick pega um snapshot novo, e o tick de e-mail do cron (a cada 2 min) mudaria o
-- >>> numero entre um e outro.
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO (o placar). So dry-run: nenhum pedido ao pg_net.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48); `ok` NULL conta como falha.
-- >>> TRAVA A FILA DEVIDA ATE O ROLLBACK (review m8): o dry-run do ob_tick tambem faz
-- >>> `FOR UPDATE OF e SKIP LOCKED`, e aqui ele roda com lote para a fila LinkedIn inteira,
-- >>> 200 de e-mail e 300 de todos os canais. Um cron que caia nesse intervalo PULA essas
-- >>> matriculas (atraso de um ciclo, nunca envio duplo). Rode num minuto IMPAR que nao
-- >>> termine em 5 (o ob_tick_email roda nos pares, o LinkedIn em 5, 15, 25...), e de uma vez.
--
-- O CORPO DE ANTES, CONGELADO (01): o corpo vivo com o ramo novo recortado (do marcador ate
-- o END CASE) e o ramo antigo de volta, criado em pg_temp com os mesmos atributos. O md5
-- BRUTO do prosrc da copia tem de ser o do corpo de antes (a81f149a...). Nao depende de
-- nenhum arquivo nem da migration: se o patch tivesse mexido fora do ramo, a 01 cairia.
--
-- A PILOTO SINTETICA (06-07): 10 matriculas numa conta sempre aberta, em estados
-- misturados. A classificacao esperada e a do proprio ob_li_engage_step em dry-run, chamada
-- matricula a matricula; o delta dos contadores do tick tem de ser exatamente ela, e as
-- campanhas reais continuam todas no lote.
-- O LOTE DA COMPARACAO e a fila real inteira + 10, medida na hora (um dry-run com lote
-- enorme). Com o lote do cron (100) e a fila real cheia, QUALQUER campanha nova divide o lote
-- pela fila justa (prd-fila-justa-tick: rodizio por campanha) - isso e o desenho do motor, nao
-- desta tarefa, e a primeira versao desta suite, que usava lote 100 fixo, so passava com fila
-- vazia (ensaio as 22:20 UTC: 22 devidas; rodada as 01:25 UTC: 100+ devidas, 5/7). A 07 prova
-- que a piloto inteira entra no lote e REGISTRA quantas reais ela tira do lote 100 do cron:
-- "sem tirar vaga das reais" virou limite registrado (#150), nao meta (review m4).
--
-- LIMITE CONHECIDO do dry-run (documentado no 026): a projecao das reservas nao acumula
-- dentro do mesmo tick. Tres visitas na mesma conta dao 3 would_send no dry-run; o real
-- dispararia 1 e espacaria 2. A 06 mede a classificacao do dry-run, que e o que ela promete.
-- =============================================================================
do $suite$
declare
  c_total    constant int  := 7;
  c_old_raw  constant text := 'a81f149a6e6d94e1969e58230a7916b4';
  c_new_norm constant text := 'aab0265b6f5cb74b16c3db090efe0ca5';
  c_marker   constant text := '        -- LinkedIn: visitar, curtir e comentar (prd-comentarios-linkedin, tarefa 5.0';
  c_anchor   constant text := '        -- LinkedIn: visita + engajamento social (react/comment/reply) ' || chr(8594) || $ancora$ fase futura. Skip seguro.
        WHEN 'linkedin_visit','linkedin_react_post','linkedin_comment_post','linkedin_reply_comment' THEN
          IF NOT p_dry_run THEN PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'linkedin_step_deferred'); END IF;
          v_skipped := v_skipped + 1;
$ancora$;
  c_keys     constant text[] := array['processed','would_send','dispatched','advanced','waiting','skipped',
                                      'skipped_cap','deferred_interval','paused_sender','no_secret',
                                      'out_of_window','completed','errors','selected_not_sendable'];
  c_mkt      constant text := '_t27p_aberto';
  c_a        constant text := '_t27p_a';
  c_text     constant text := 'Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.';

  v_src text; v_old text; v_pos int; v_end int;
  v_new jsonb; v_antes jsonb; v_depois jsonb; v_esperado jsonb := '{}'::jsonb;
  v_k text; v_txt text; v_ok boolean;
  v_camp uuid; v_q uuid; v_s_vis uuid; v_s_lik uuid; v_s_com uuid; v_s_sem uuid;
  v_e uuid; v_id uuid; v_j jsonb; v_r text;
  v_ids uuid[] := '{}';
  v_i int; v_lote int; v_cron_antes jsonb; v_cron_depois jsonb;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t27p_res(name text, ok boolean, detail text) on commit drop;
  delete from _t27p_res;

  if current_setting('transaction_isolation') <> 'repeatable read' then
    raise exception 'SETUP: rode dentro de "begin isolation level repeatable read" (esta em %)',
      current_setting('transaction_isolation');
  end if;
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.ob_tick(boolean,integer,boolean,text[])'::regprocedure;
  if md5(btrim(regexp_replace(regexp_replace(v_src, '--[^\n]*', '', 'g'), '\s+', ' ', 'g'))) <> c_new_norm then
    raise exception 'SETUP: o ob_tick vivo nao e o do patch 027 (md5 normalizado %)',
      md5(btrim(regexp_replace(regexp_replace(v_src, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')));
  end if;

  -- ============================ 01: o corpo de antes ========================
  v_pos := position(c_marker in v_src);
  v_end := v_pos + position(E'\n      END CASE;' in substr(v_src, v_pos)) - 1;
  v_old := overlay(v_src placing c_anchor from v_pos for v_end - v_pos);
  execute 'create function pg_temp._t27p_tick_antes(p_dry_run boolean default true, p_batch_size integer default 50, '
       || 'p_skip_window boolean default false, p_channels text[] default null::text[]) returns jsonb '
       || 'language plpgsql security definer set search_path = public as ' || quote_literal(v_old);
  select md5(p.prosrc) into v_txt from pg_proc p
   where p.oid = 'pg_temp._t27p_tick_antes(boolean,integer,boolean,text[])'::regprocedure;
  insert into _t27p_res values ('01 o corpo de antes, recortado do vivo e congelado em pg_temp, tem o md5 bruto a81f149a...',
    v_pos > 0 and v_txt = c_old_raw, v_txt);

  -- ============================ 02-05: paridade ==============================
  v_new   := public.ob_tick(true, 200, false, array['email']) - 'ts';
  v_antes := pg_temp._t27p_tick_antes(true, 200, false, array['email']) - 'ts';
  insert into _t27p_res values ('02 dry-run de e-mail (lote 200, o do cron): contadores identicos antes e depois',
    v_new = v_antes, v_new::text);

  v_new   := public.ob_tick(true, 100, false, array['linkedin']) - 'ts';
  v_antes := pg_temp._t27p_tick_antes(true, 100, false, array['linkedin']) - 'ts';
  insert into _t27p_res values ('03 dry-run de LinkedIn (lote 100, o do cron): contadores identicos antes e depois',
    v_new = v_antes, v_new::text);

  v_new   := public.ob_tick(true, 300, false) - 'ts';
  v_antes := pg_temp._t27p_tick_antes(true, 300, false) - 'ts';
  insert into _t27p_res values ('04 dry-run de todos os canais (lote 300): contadores identicos antes e depois',
    v_new = v_antes, v_new::text);

  v_new   := public.ob_tick(true, 100, true, array['linkedin']) - 'ts';
  v_antes := pg_temp._t27p_tick_antes(true, 100, true, array['linkedin']) - 'ts';
  insert into _t27p_res values ('05 dry-run de LinkedIn ignorando a janela: contadores identicos antes e depois',
    v_new = v_antes, v_new::text);

  -- ============================ 06-07: a piloto sintetica ====================
  -- a fila real inteira de LinkedIn, medida por um dry-run com lote que nunca enche
  v_lote := (public.ob_tick(true, 1000000, false, array['linkedin'])->>'processed')::int + 10;
  v_antes := public.ob_tick(true, v_lote, false, array['linkedin']) - 'ts';
  v_cron_antes := public.ob_tick(true, 100, false, array['linkedin']) - 'ts';

  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values (c_mkt, 'UTC', 0, 24, false, true);
  insert into public.li_senders (unipile_account_id, display_name, market, active, provider_id,
                                 read_tokens, read_tokens_max, read_refill_per_hour, read_tokens_refilled_at)
  values (c_a, '_t27p A', c_mkt, true, 'ACoT27PA', 20, 20, 60, now());
  insert into public.ob_campaigns (name, status) values ('_t27p piloto', 'paused') returning id into v_camp;
  insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_camp, '_t27p seq', 'A', true) returning id into v_q;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 1, 'linkedin_visit', '{}') returning id into v_s_vis;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 2, 'linkedin_react_post', '{"reaction_type":"linkedin_like"}') returning id into v_s_lik;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 3, 'linkedin_comment_post', '{"language":"pt-BR"}') returning id into v_s_com;
  update public.ob_campaigns set li_engagement_steps = true where id = v_camp;
  -- o passo de comentario SEM idioma entra depois de ligar a chave: e o furo que o trigger nao
  -- pega (#128) e que o passo fecha com li_engage:sem_idioma
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 4, 'linkedin_comment_post', '{}') returning id into v_s_sem;
  update public.ob_campaigns set status = 'active' where id = v_camp;

  -- 10 matriculas: 3 visitas novas, 2 curtidas prontas, 1 comentario incerto, 1 comentario
  -- em voo ha 5 min, 1 opt-out, 1 curtida concluida, 1 comentario sem idioma.
  for v_i in 1..10 loop
    insert into public.ob_leads (first_name, last_name, company, linkedin_url, unsubscribed)
    values ('_t27p', 'piloto_' || v_i, '_T27P Corp', 'https://www.linkedin.com/in/t27p-' || v_i, v_i = 8)
    returning id into v_id;
    insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status, assigned_linkedin_account, next_step_id, next_run_at)
    values (v_id, v_camp, v_q, 'active', c_a,
            case when v_i in (1,2,3,8) then v_s_vis when v_i in (4,5,9) then v_s_lik
                 when v_i in (6,7) then v_s_com else v_s_sem end,
            '2000-01-01 00:00:00+00'::timestamptz + make_interval(mins => v_i))
    returning id into v_e;
    v_ids := v_ids || v_e;
    if v_i in (4,5) then
      perform public.ob_li_record_engagement(null, 'ready', jsonb_build_object(
        'action','like','campaign_id',v_camp,'enrollment_id',v_e,'step_id',v_s_lik,'lead_id',v_id,'unipile_account_id',c_a,
        'post_id','urn:li:activity:792700000000000010' || v_i::text,
        'post_url','https://www.linkedin.com/posts/t27p_activity-792700000000000010' || v_i::text,
        'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like',
        'payload', jsonb_build_object('triagem_curtida','ok','triagem_comentario','ok')));
    elsif v_i in (6,7) then
      v_j := public.ob_li_record_engagement(null, 'queued', jsonb_build_object(
        'action','comment','campaign_id',v_camp,'enrollment_id',v_e,'step_id',v_s_com,'lead_id',v_id,'unipile_account_id',c_a,
        'post_id','urn:li:activity:792700000000000010' || v_i::text,
        'post_url','https://www.linkedin.com/feed/update/urn:li:activity:792700000000000010' || v_i::text || '/',
        'posted_at','2026-09-11T15:00:00.000Z','comment_text',c_text,'comment_language','pt-BR'));
      perform public.ob_li_record_engagement((v_j->>'engagement_id')::uuid, 'in_flight', '{}'::jsonb);
      if v_i = 6 then
        perform public.ob_li_record_engagement((v_j->>'engagement_id')::uuid, 'uncertain',
          '{"reason":"li_engage:incerto:rede_ou_timeout","payload":{"http":0,"type":null}}'::jsonb);
      else
        update public.ob_li_engagements set claimed_at = now() - interval '5 minutes'
         where id = (v_j->>'engagement_id')::uuid;
      end if;
    elsif v_i = 9 then
      v_j := public.ob_li_record_engagement(null, 'queued', jsonb_build_object(
        'action','like','campaign_id',v_camp,'enrollment_id',v_e,'step_id',v_s_lik,'lead_id',v_id,'unipile_account_id',c_a,
        'post_id','urn:li:activity:7927000000000000109','post_url','https://www.linkedin.com/feed/update/urn:li:activity:7927000000000000109/',
        'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like'));
      perform public.ob_li_record_engagement((v_j->>'engagement_id')::uuid, 'in_flight', '{}'::jsonb);
      perform public.ob_li_record_engagement((v_j->>'engagement_id')::uuid, 'done', '{"reaction_type":"linkedin_like","payload":{"http":201}}'::jsonb);
    end if;
  end loop;

  -- a classificacao esperada: o proprio passo em dry-run, matricula a matricula (todas passam
  -- no preludio: conta ativa e aberta, URL presente, sem supressao)
  for v_e in select unnest(v_ids) loop
    select public.ob_li_engage_step(e, s, l, lo, true) into v_r
      from public.ob_enrollments e
      join public.ob_steps s on s.id = e.next_step_id
      join public.ob_leads l on l.id = e.lead_id
      left join public.li_outbox lo on lo.ob_enrollment_id = e.id
     where e.id = v_e;
    v_esperado := jsonb_set(v_esperado, array[v_r], to_jsonb(coalesce((v_esperado->>v_r)::int, 0) + 1));
  end loop;
  v_esperado := jsonb_set(v_esperado, array['processed'], to_jsonb(10));

  v_depois := public.ob_tick(true, v_lote, false, array['linkedin']) - 'ts';
  v_cron_depois := public.ob_tick(true, 100, false, array['linkedin']) - 'ts';
  v_ok := true; v_txt := '';
  foreach v_k in array c_keys loop
    if coalesce((v_depois->>v_k)::int, 0) - coalesce((v_antes->>v_k)::int, 0)
       <> coalesce((v_esperado->>v_k)::int, 0) then
      v_ok := false;
      v_txt := v_txt || format('%s: %s->%s esperado +%s; ', v_k, v_antes->>v_k, v_depois->>v_k, coalesce(v_esperado->>v_k, '0'));
    end if;
  end loop;
  insert into _t27p_res values ('06 a piloto sintetica (10 matriculas) soma aos contadores do dry-run EXATAMENTE a propria classificacao',
    v_ok and v_esperado = '{"processed":10,"would_send":6,"waiting":1,"skipped":2,"advanced":1}'::jsonb,
    format('esperado=%s %s', v_esperado, v_txt));

  -- com o lote cabendo tudo, entram as reais e as 10 da piloto; no lote 100 do cron o lote enche
  -- ate 100, e as reais que a piloto tira dele (fila justa) ficam registradas no detalhe
  insert into _t27p_res values ('07 a piloto entra inteira no lote (fila real + 10); no lote 100 do cron o lote enche e as reais que saem dele ficam registradas (limite #150)',
    (v_depois->>'processed')::int = v_lote
    and (v_cron_depois->>'processed')::int = least(100, (v_cron_antes->>'processed')::int + 10),
    format('fila_real=%s com_piloto=%s | lote do cron (100): antes %s, depois %s, reais fora do lote=%s',
           v_antes->>'processed', v_depois->>'processed',
           v_cron_antes->>'processed', v_cron_depois->>'processed',
           (v_cron_antes->>'processed')::int + 10 - (v_cron_depois->>'processed')::int));

  -- ===================== PLACAR, com guarda (#48) ============================
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail from _t27p_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;
  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t27p_res;
  raise exception E'PLACAR 027 PARIDADE: %/% PASS\n%', v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
