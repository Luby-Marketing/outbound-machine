-- =============================================================================
-- 017_ob_li_engagements_schema.test.sql — Tarefa 2.0 (prd-comentarios-linkedin)
-- Cobre a 017 (as tres tabelas) e a 018 (tetos, chave e trigger).
-- As duas FUNCOES tem suite propria: 019_ob_li_engagement_funcoes.test.sql.
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO. O `raise` e o placar E a limpeza: ele
-- aborta a transacao, e todas as contas, campanhas, leads e linhas sinteticas
-- somem junto. Os DELETEs no meio do arquivo sao parte do teste (liberar uma vaga
-- para a asercao seguinte), nunca limpeza de fim, e todos escopados nas campanhas
-- sinteticas: nenhum comando aqui alcanca uma linha real.
--
-- >>> RECUSA IMPRIMIR O PLACAR se nao rodarem exatamente c_total asercoes (#48).
--
-- >>> CADA CHECK E CONFERIDO PELO NOME DA CONSTRAINT, nao so pelo SQLSTATE (#109):
-- 23514 sozinho nao distingue o CHECK que se quer provar de um vizinho que
-- disparou antes. As VAGAS sao indices unicos PARCIAIS, entao o nome que sai no
-- 23505 e o do INDICE - nao procure em pg_constraint.
--
-- >>> NAO TOCA EM NENHUMA LINHA REAL. Conta, mercado, campanha, sequencia, lead e
-- matricula sao sinteticos, com uuid fixo reservado (#48).
-- =============================================================================
do $suite$
declare
  c_total constant int := 56;

  -- uuids sinteticos reservados desta suite
  c_camp1 constant uuid := '00000000-0000-4000-8000-0000000c1701';  -- sem matricula
  c_camp2 constant uuid := '00000000-0000-4000-8000-0000000c1702';  -- com matricula
  c_lead1 constant uuid := '00000000-0000-4000-8000-00000001d701';
  c_lead2 constant uuid := '00000000-0000-4000-8000-00000001d702';
  c_acc_a constant text := '_t17_conta_A';
  c_acc_b constant text := '_t17_conta_B';
  c_mkt   constant text := '_t17';
  c_post1 constant text := 'urn:li:activity:7000000000000000001';
  c_post2 constant text := 'urn:li:ugcPost:7000000000000000002';

  v_seq1  uuid;
  v_seq2  uuid;
  v_enr1  uuid;
  v_s_vis uuid; v_s_like uuid; v_s_com uuid; v_s_com_sem uuid; v_s_com2 uuid;
  v_id1 uuid; v_id2 uuid;
  v_n int; v_txt text; v_b boolean;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t17_res(name text, ok boolean, detail text) on commit drop;
  delete from _t17_res;

  -- Executa um comando e devolve 'SQLSTATE/constraint'. A excecao cria um
  -- savepoint implicito, entao o comando que falhou e desfeito e a suite segue.
  create or replace function pg_temp._t17_falha(p_sql text)
  returns text language plpgsql as $h$
  declare v_c text;
  begin
    execute p_sql;
    return 'SEM_ERRO';
  exception when others then
    get stacked diagnostics v_c = constraint_name;
    return sqlstate || '/' || coalesce(nullif(v_c, ''), '-');
  end $h$;

  -- O mesmo, mas devolvendo a MENSAGEM. O trigger recusa os tres casos com o
  -- MESMO sqlstate 22023: conferir so o codigo deixaria a asercao passar com a
  -- recusa errada - o #109 outra vez, agora em excecao de plpgsql em vez de CHECK.
  create or replace function pg_temp._t17_falha_msg(p_sql text)
  returns text language plpgsql as $h$
  begin
    execute p_sql;
    return 'SEM_ERRO';
  exception when others then
    return sqlstate || ' :: ' || sqlerrm;
  end $h$;

  -- ============================ CENARIO SINTETICO ===========================
  insert into public.li_market_config
    (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values (c_mkt, 'America/Sao_Paulo', 9, 18, true, false);

  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (c_acc_a, '_t17 conta A', c_mkt, true),
         (c_acc_b, '_t17 conta B', c_mkt, false);

  insert into public.ob_leads (id, first_name, last_name)
  values (c_lead1, '_t17', 'lead um'), (c_lead2, '_t17', 'lead dois');

  insert into public.ob_campaigns (id, name, status)
  values (c_camp1, '_t17 campanha sem matricula', 'paused'),
         (c_camp2, '_t17 campanha com matricula', 'paused');

  insert into public.ob_sequences (campaign_id, name, version, is_active)
  values (c_camp1, '_t17 seq 1', 'A', true) returning id into v_seq1;
  insert into public.ob_sequences (campaign_id, name, version, is_active)
  values (c_camp2, '_t17 seq 2', 'A', true) returning id into v_seq2;

  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq2, 1, 'linkedin_visit', '{}'::jsonb) returning id into v_s_vis;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq2, 2, 'linkedin_react_post', '{"reaction_type":"linkedin_like"}'::jsonb)
  returning id into v_s_like;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq2, 3, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb)
  returning id into v_s_com;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq1, 1, 'linkedin_comment_post', '{"language":"en-US"}'::jsonb)
  returning id into v_s_com2;

  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status)
  values (c_lead1, c_camp2, v_seq2, 'active') returning id into v_enr1;

  -- ================================ AS VAGAS ================================
  -- Visita: uma por (matricula, passo) depois da reserva.
  insert into public.ob_li_engagements
    (action, campaign_id, enrollment_id, step_id, lead_id, unipile_account_id, status)
  values ('visit', c_camp2, v_enr1, v_s_vis, c_lead1, c_acc_a, 'queued')
  returning id into v_id1;

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,status)
     values (%L,%L,%L,%L,%L,%L,%L)',
    'visit', c_camp2, v_enr1, v_s_vis, c_lead1, c_acc_a, 'in_flight'));
  insert into _t17_res values ('01 vaga da visita: segunda linha no mesmo passo colide',
    v_txt = '23505/uidx_ob_li_eng_visit_slot', v_txt);

  -- 'failed' esta FORA do conjunto da visita: a vaga volta a ficar livre.
  update public.ob_li_engagements set status = 'failed' where id = v_id1;
  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,status)
     values (%L,%L,%L,%L,%L,%L,%L)',
    'visit', c_camp2, v_enr1, v_s_vis, c_lead1, c_acc_a, 'queued'));
  insert into _t17_res values ('02 vaga da visita: failed libera a vaga (visita e repetivel)',
    v_txt = 'SEM_ERRO', v_txt);
  delete from public.ob_li_engagements where enrollment_id = v_enr1 and step_id = v_s_vis;

  -- Curtida (RF-26): a conta nunca curte o mesmo post duas vezes.
  insert into public.ob_li_engagements
    (action, campaign_id, enrollment_id, step_id, lead_id, unipile_account_id, post_id, post_url, status, done_at)
  values ('like', c_camp2, v_enr1, v_s_like, c_lead1, c_acc_a, c_post1, 'https://x/1', 'done', now())
  returning id into v_id1;

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,post_id,status)
     values (%L,%L,%L,%L,%L,%L,%L,%L)',
    'like', c_camp2, v_enr1, v_s_like, c_lead1, c_acc_a, c_post1, 'queued'));
  insert into _t17_res values ('03 vaga da curtida: mesma conta no mesmo post colide (RF-26)',
    v_txt = '23505/uidx_ob_li_eng_like_slot', v_txt);

  -- Comentar o MESMO post que foi curtido tem de passar (RF-26 e explicito).
  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,post_id,status)
     values (%L,%L,%L,%L,%L,%L,%L,%L)',
    'comment', c_camp2, v_enr1, v_s_com, c_lead1, c_acc_a, c_post1, 'queued'));
  insert into _t17_res values ('04 curtir e comentar a MESMA publicacao convivem (RF-26)',
    v_txt = 'SEM_ERRO', v_txt);
  delete from public.ob_li_engagements where action = 'comment' and post_id = c_post1;

  -- Outra conta no mesmo post: a vaga e por conta.
  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,post_id,status)
     values (%L,%L,%L,%L,%L,%L,%L,%L)',
    'like', c_camp2, v_enr1, v_s_like, c_lead1, c_acc_b, c_post1, 'queued'));
  insert into _t17_res values ('05 vaga da curtida: outra conta no mesmo post passa',
    v_txt = 'SEM_ERRO', v_txt);
  delete from public.ob_li_engagements where unipile_account_id = c_acc_b;

  -- A curtida LIBERA a vaga quando falha.
  update public.ob_li_engagements set status = 'failed', done_at = null where id = v_id1;
  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,post_id,status)
     values (%L,%L,%L,%L,%L,%L,%L,%L)',
    'like', c_camp2, v_enr1, v_s_like, c_lead1, c_acc_a, c_post1, 'queued'));
  insert into _t17_res values ('06 vaga da curtida: failed LIBERA (curtir de novo e reversivel)',
    v_txt = 'SEM_ERRO', v_txt);
  delete from public.ob_li_engagements where action = 'like';

  -- Comentario (RF-27): a vaga QUEIMA na primeira tentativa.
  insert into public.ob_li_engagements
    (action, campaign_id, enrollment_id, step_id, lead_id, unipile_account_id,
     post_id, post_url, comment_text, comment_language, comment_id, status, done_at)
  values ('comment', c_camp2, v_enr1, v_s_com, c_lead1, c_acc_a, c_post2, 'https://x/2',
          'texto do comentario', 'pt-BR', '750', 'done', now())
  returning id into v_id1;

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,post_id,status)
     values (%L,%L,%L,%L,%L,%L,%L,%L)',
    'comment', c_camp2, v_enr1, v_s_com, c_lead1, c_acc_a, c_post2, 'queued'));
  insert into _t17_res values ('07 vaga do comentario: done bloqueia um segundo comentario (RF-27)',
    v_txt = '23505/uidx_ob_li_eng_comment_slot', v_txt);

  update public.ob_li_engagements
     set status = 'uncertain', done_at = null, comment_id = null where id = v_id1;
  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,post_id,status)
     values (%L,%L,%L,%L,%L,%L,%L,%L)',
    'comment', c_camp2, v_enr1, v_s_com, c_lead1, c_acc_a, c_post2, 'queued'));
  insert into _t17_res values ('08 vaga do comentario: uncertain MANTEM a vaga ocupada',
    v_txt = '23505/uidx_ob_li_eng_comment_slot', v_txt);

  update public.ob_li_engagements set status = 'failed' where id = v_id1;
  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,post_id,status)
     values (%L,%L,%L,%L,%L,%L,%L,%L)',
    'comment', c_camp2, v_enr1, v_s_com, c_lead1, c_acc_a, c_post2, 'queued'));
  insert into _t17_res values ('09 vaga do comentario: failed MANTEM a vaga queimada (RF-27)',
    v_txt = '23505/uidx_ob_li_eng_comment_slot', v_txt);
  delete from public.ob_li_engagements where action = 'comment';

  -- Vaga de preparo: uma linha pendente por passo.
  insert into public.ob_li_engagements
    (action, campaign_id, enrollment_id, step_id, lead_id, post_id, status)
  values ('comment', c_camp2, v_enr1, v_s_com, c_lead1, c_post1, 'ready')
  returning id into v_id1;

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,post_id,status)
     values (%L,%L,%L,%L,%L,%L,%L)',
    'comment', c_camp2, v_enr1, v_s_com, c_lead1, c_post2, 'ready'));
  insert into _t17_res values ('10 vaga de preparo: dois ready no mesmo passo colidem',
    v_txt = '23505/uidx_ob_li_eng_step_pending_slot', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,status,family,reason)
     values (%L,%L,%L,%L,%L,%L,%L,%L)',
    'comment', c_camp2, v_enr1, v_s_com, c_lead1, 'skipped', 'opt_out', 'li_engage:opt_out'));
  insert into _t17_res values ('11 vaga de preparo: ready e skipped disputam a mesma vaga',
    v_txt = '23505/uidx_ob_li_eng_step_pending_slot', v_txt);

  -- discarded sai do conjunto: e assim que "tenta o proximo post" funciona.
  update public.ob_li_engagements
     set status = 'discarded', family = 'nao_avaliavel', reason = 'texto curto demais'
   where id = v_id1;
  insert into public.ob_li_engagements
    (action, campaign_id, enrollment_id, step_id, lead_id, post_id, status, family, reason)
  values ('comment', c_camp2, v_enr1, v_s_com, c_lead1, c_post2, 'discarded',
          'contexto_post', 'repost sem texto proprio');
  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,post_id,status)
     values (%L,%L,%L,%L,%L,%L,%L)',
    'comment', c_camp2, v_enr1, v_s_com, c_lead1, 'urn:li:activity:7000000000000000003', 'ready'));
  insert into _t17_res values ('12 vaga de preparo: discarded nao ocupa (tenta o proximo post)',
    v_txt = 'SEM_ERRO', v_txt);
  delete from public.ob_li_engagements where campaign_id in (c_camp1, c_camp2);

  -- ========================= CHECKS, PELO NOME ==============================
  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,status)
     values (%L,%L,%L,%L,%L,%L)', 'share', c_camp2, v_enr1, v_s_vis, c_lead1, 'ready'));
  insert into _t17_res values ('13 CHECK action', v_txt = '23514/ob_li_engagements_action_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,status)
     values (%L,%L,%L,%L,%L,%L)', 'visit', c_camp2, v_enr1, v_s_vis, c_lead1, 'pendente'));
  insert into _t17_res values ('14 CHECK status', v_txt = '23514/ob_li_engagements_status_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,status,family,reason)
     values (%L,%L,%L,%L,%L,%L,%L,''motivo qualquer'')', 'visit', c_camp2, v_enr1, v_s_vis, c_lead1, 'skipped', 'chato'));
  insert into _t17_res values ('15 CHECK family', v_txt = '23514/ob_li_engagements_family_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,status,post_id)
     values (%L,%L,%L,%L,%L,%L,%L)', 'like', c_camp2, v_enr1, v_s_like, c_lead1, 'ready', '7498558229036331009'));
  insert into _t17_res values ('16 CHECK post_id urn:li: (#13/#124)',
    v_txt = '23514/ob_li_engagements_post_id_urn_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,status,post_id,comment_text)
     values (%L,%L,%L,%L,%L,%L,%L,%L)', 'comment', c_camp2, v_enr1, v_s_com, c_lead1, 'ready',
    c_post1, repeat('a', 1251)));
  insert into _t17_res values ('17 CHECK comment_text ate 1250 (limite do provedor)',
    v_txt = '23514/ob_li_engagements_comment_text_len_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,status,payload)
     values (%L,%L,%L,%L,%L,%L,%L::jsonb)', 'visit', c_camp2, v_enr1, v_s_vis, c_lead1, 'ready',
    jsonb_build_object('x', repeat('y', 2100))::text));
  insert into _t17_res values ('18 CHECK payload ate 2 KB',
    v_txt = '23514/ob_li_engagements_payload_len_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,status,attempts)
     values (%L,%L,%L,%L,%L,%L,-1)', 'visit', c_camp2, v_enr1, v_s_vis, c_lead1, 'ready'));
  insert into _t17_res values ('19 CHECK attempts', v_txt = '23514/ob_li_engagements_attempts_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,status,reaction_type)
     values (%L,%L,%L,%L,%L,%L,%L)', 'like', c_camp2, v_enr1, v_s_like, c_lead1, 'ready', 'linkedin_angry'));
  insert into _t17_res values ('20 CHECK reaction_type',
    v_txt = '23514/ob_li_engagements_reaction_type_check', v_txt);

  -- Os dois CHECKs que sustentam as vagas: NULL nao colide com NULL, entao uma
  -- linha ja disparada sem conta ou sem post ESCAPARIA do indice unico.
  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,status,post_id)
     values (%L,%L,%L,%L,%L,%L,%L)', 'comment', c_camp2, v_enr1, v_s_com, c_lead1, 'queued', c_post1));
  insert into _t17_res values ('21 CHECK queued exige conta (senao escapa da vaga)',
    v_txt = '23514/ob_li_engagements_acted_account_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,status)
     values (%L,%L,%L,%L,%L,%L,%L)', 'comment', c_camp2, v_enr1, v_s_com, c_lead1, c_acc_a, 'queued'));
  insert into _t17_res values ('22 CHECK comentario queued exige post_id (senao escapa da vaga)',
    v_txt = '23514/ob_li_engagements_acted_post_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,status)
     values (%L,%L,%L,%L,%L,%L,%L)', 'visit', c_camp2, v_enr1, v_s_vis, c_lead1, c_acc_a, 'queued'));
  insert into _t17_res values ('23 a visita e a excecao: queued sem post_id passa',
    v_txt = 'SEM_ERRO', v_txt);
  delete from public.ob_li_engagements where campaign_id in (c_camp1, c_camp2);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,status)
     values (%L,%L,%L,%L,%L,%L,%L)', 'visit', c_camp2, v_enr1, v_s_vis, c_lead1, c_acc_a, 'done'));
  insert into _t17_res values ('24 CHECK done exige done_at',
    v_txt = '23514/ob_li_engagements_done_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,post_id,status,done_at)
     values (%L,%L,%L,%L,%L,%L,%L,%L,now())', 'like', c_camp2, v_enr1, v_s_like, c_lead1, c_acc_a, c_post1, 'done'));
  insert into _t17_res values ('25 CHECK curtida done exige post_url',
    v_txt = '23514/ob_li_engagements_post_done_url_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,post_id,post_url,comment_text,status,done_at)
     values (%L,%L,%L,%L,%L,%L,%L,%L,%L,%L,now())', 'comment', c_camp2, v_enr1, v_s_com, c_lead1,
    c_acc_a, c_post1, 'https://x/1', 'texto', 'done'));
  insert into _t17_res values ('26 CHECK comentario done exige comment_id e comment_language',
    v_txt = '23514/ob_li_engagements_comment_done_check', v_txt);

  -- ob_li_post_screenings
  v_txt := pg_temp._t17_falha(
    'insert into public.ob_li_post_screenings (post_id,prompt_id,screen_model,verdict)
     values (''7000'',''eng-screen-comment-v1'',''m'',''ok'')');
  insert into _t17_res values ('27 CHECK triagem: post_id urn:li:',
    v_txt = '23514/ob_li_post_screenings_post_id_urn_check', v_txt);

  -- A familia tem de ser COERENTE com a classe do verdict invalido, senao o CHECK vizinho
  -- dispara primeiro (#109): com `tema_sensivel` (que a 025 exige `duro`) quem responde e o
  -- family_class_check, e com familia nula quem responde e o family_verdict_check. Conferido
  -- no banco em 2026-09-22: talvez+tema_sensivel -> family_class_check; talvez sem familia ->
  -- family_verdict_check; talvez+nao_avaliavel -> verdict_check, que e o que esta assercao mede.
  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_post_screenings (post_id,prompt_id,screen_model,verdict,family)
     values (%L,''p'',''m'',''talvez'',''nao_avaliavel'')', c_post1));
  insert into _t17_res values ('28 CHECK triagem: verdict (com familia leve, para isolar do family_verdict e do family_class #109)',
    v_txt = '23514/ob_li_post_screenings_verdict_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_post_screenings (post_id,prompt_id,screen_model,verdict,family)
     values (%L,''p'',''m'',''duro'',''opt_out'')', c_post1));
  insert into _t17_res values ('29 CHECK triagem: opt_out nao e veredito de POST',
    v_txt = '23514/ob_li_post_screenings_family_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_post_screenings (post_id,prompt_id,screen_model,verdict,family)
     values (%L,''p'',''m'',''ok'',''tema_sensivel'')', c_post1));
  insert into _t17_res values ('30 CHECK triagem: aprovado nao tem familia',
    v_txt = '23514/ob_li_post_screenings_family_verdict_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_post_screenings (post_id,prompt_id,screen_model,verdict)
     values (%L,''p'',''m'',''leve'')', c_post1));
  insert into _t17_res values ('31 CHECK triagem: reprovado exige familia (RF-35)',
    v_txt = '23514/ob_li_post_screenings_family_verdict_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_post_screenings (post_id,prompt_id,screen_model,verdict,confidence)
     values (%L,''p'',''m'',''ok'',1.5)', c_post1));
  insert into _t17_res values ('32 CHECK triagem: confidence entre 0 e 1',
    v_txt = '23514/ob_li_post_screenings_confidence_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_post_screenings (post_id,prompt_id,screen_model,verdict,summary)
     values (%L,''p'',''m'',''ok'',%L)', c_post1, repeat('z', 281)));
  insert into _t17_res values ('33 CHECK triagem: summary ate 280 (LGPD)',
    v_txt = '23514/ob_li_post_screenings_summary_len_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_post_screenings (post_id,prompt_id,screen_model,verdict,source)
     values (%L,''p'',''m'',''ok'',''chute'')', c_post1));
  insert into _t17_res values ('34 CHECK triagem: source',
    v_txt = '23514/ob_li_post_screenings_source_check', v_txt);

  -- li_sender_engagement_usage
  v_txt := pg_temp._t17_falha(format(
    'insert into public.li_sender_engagement_usage (unipile_account_id,usage_date,action)
     values (%L, current_date, ''inmail'')', c_acc_a));
  insert into _t17_res values ('35 CHECK uso: action',
    v_txt = '23514/li_sender_engagement_usage_action_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.li_sender_engagement_usage (unipile_account_id,usage_date,action,reserved_count)
     values (%L, current_date, ''visit'', -1)', c_acc_a));
  insert into _t17_res values ('36 CHECK uso: reserved_count',
    v_txt = '23514/li_sender_engagement_usage_reserved_count_check', v_txt);

  -- RF-35: descarte sem motivo vira "por que nao comentou?" sem resposta.
  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,status)
     values (%L,%L,%L,%L,%L,%L)', 'comment', c_camp2, v_enr1, v_s_com, c_lead1, 'skipped'));
  insert into _t17_res values ('56 CHECK descarte/pulo exige familia E motivo (RF-35)',
    v_txt = '23514/ob_li_engagements_descarte_motivo_check', v_txt);

  -- ============================ FKs E CASCATA ===============================
  insert into public.ob_li_engagements
    (action, campaign_id, enrollment_id, step_id, lead_id, unipile_account_id, post_id, post_url,
     comment_text, comment_language, comment_id, status, done_at)
  values ('comment', c_camp2, v_enr1, v_s_com, c_lead2, c_acc_a, c_post1, 'https://x/1',
          'texto', 'pt-BR', '751', 'done', now());

  -- LGPD: apagar o lead leva o ledger dele junto, sem 23503.
  v_txt := pg_temp._t17_falha(format('delete from public.ob_leads where id = %L', c_lead2));
  select count(*) into v_n from public.ob_li_engagements where lead_id = c_lead2;
  insert into _t17_res values ('37 cascata: apagar lead apaga o ledger dele, sem 23503',
    v_txt = 'SEM_ERRO' and v_n = 0, v_txt || ' / linhas=' || v_n);

  insert into public.ob_li_engagements
    (action, campaign_id, enrollment_id, step_id, lead_id, unipile_account_id, status)
  values ('visit', c_camp2, v_enr1, v_s_vis, c_lead1, c_acc_a, 'queued');

  -- NO ACTION (#2): apagar campanha com ledger falha de proposito.
  v_txt := pg_temp._t17_falha(format('delete from public.ob_campaigns where id = %L', c_camp2));
  insert into _t17_res values ('38 NO ACTION: apagar campanha com ledger falha (#2)',
    coalesce(v_txt,'') like '23503/%', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,status)
     values (%L,%L,%L,%L,%L,''_t17_conta_fantasma'',%L)',
    'visit', c_camp2, v_enr1, v_s_vis, c_lead1, 'ready'));
  insert into _t17_res values ('39 FK de conta: conta inexistente e recusada',
    v_txt = '23503/ob_li_engagements_unipile_account_id_fkey', v_txt);
  delete from public.ob_li_engagements where campaign_id in (c_camp1, c_camp2);

  -- ================================ TETOS ===================================
  select count(*) into v_n from information_schema.columns
   where table_schema='public' and table_name='li_senders'
     and ((column_name='daily_visit_cap'     and column_default='30' and is_nullable='NO')
       or (column_name='daily_step_like_cap' and column_default='15' and is_nullable='NO')
       or (column_name='daily_comment_cap'   and column_default='8'  and is_nullable='NO'));
  insert into _t17_res values ('40 os tres tetos existem, NOT NULL, com default 30/15/8',
    v_n = 3, v_n::text);

  v_txt := pg_temp._t17_falha(format(
    'update public.li_senders set daily_comment_cap = -1 where unipile_account_id = %L', c_acc_a));
  insert into _t17_res values ('41 CHECK teto de comentario nao aceita negativo',
    v_txt = '23514/li_senders_daily_comment_cap_check', v_txt);

  v_txt := pg_temp._t17_falha(format(
    'update public.li_senders set daily_visit_cap = 0, daily_step_like_cap = 0, daily_comment_cap = 0
      where unipile_account_id = %L', c_acc_a));
  insert into _t17_res values ('42 zero e permitido: e a parada de emergencia por conta',
    v_txt = 'SEM_ERRO', v_txt);
  update public.li_senders set daily_visit_cap = 30, daily_step_like_cap = 15, daily_comment_cap = 8
   where unipile_account_id = c_acc_a;

  -- Nenhum teto/balde EXISTENTE mudou.
  select count(*) into v_n from information_schema.columns
   where table_schema='public' and table_name='li_senders'
     and ((column_name='daily_invite_cap'  and column_default='20')
       or (column_name='daily_message_cap' and column_default='40')
       or (column_name='weekly_invite_cap' and column_default='100')
       or (column_name='daily_react_cap'   and column_default='80')
       or  column_name in ('action_tokens','read_tokens','burst_per_tick'));
  insert into _t17_res values ('43 nenhuma cota/balde existente mudou (invite, message, react, tokens)',
    v_n = 7, v_n::text);

  select count(*) into v_n from public.li_senders
   where unipile_account_id not in (c_acc_a, c_acc_b)
     and (daily_visit_cap <> 30 or daily_step_like_cap <> 15 or daily_comment_cap <> 8);
  insert into _t17_res values ('44 toda conta REAL nasceu nos tetos padrao, sem ajuste manual',
    v_n = 0, v_n::text);

  -- ============================ A CHAVE E O TRIGGER =========================
  select count(*) into v_n from public.ob_campaigns where li_engagement_steps;
  insert into _t17_res values ('45 a chave nasce desligada em TODA campanha (0 passos novos no ar)',
    v_n = 0, v_n::text);

  update public.ob_campaigns set status = 'active' where id = c_camp1;
  v_txt := pg_temp._t17_falha_msg(format(
    'update public.ob_campaigns set li_engagement_steps = true where id = %L', c_camp1));
  insert into _t17_res values ('46 trigger recusa ligar em campanha nao pausada (RF-19)',
    coalesce(v_txt,'') like '22023 ::%' and position('pausada' in v_txt) > 0, v_txt);
  update public.ob_campaigns set status = 'paused' where id = c_camp1;

  v_txt := pg_temp._t17_falha_msg(format(
    'update public.ob_campaigns set li_engagement_steps = true where id = %L', c_camp2));
  insert into _t17_res values ('47 trigger recusa ligar em campanha com matricula (RF-19)',
    coalesce(v_txt,'') like '22023 ::%' and position('sem leads carregados' in v_txt) > 0, v_txt);

  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq1, 2, 'linkedin_comment_post', '{"tone_hint":"leve"}'::jsonb)
  returning id into v_s_com_sem;
  v_txt := pg_temp._t17_falha_msg(format(
    'update public.ob_campaigns set li_engagement_steps = true where id = %L', c_camp1));
  insert into _t17_res values ('48 trigger recusa ligar com passo de comentario sem idioma (RF-38)',
    coalesce(v_txt,'') like '22023 ::%' and position('sem idioma definido' in v_txt) > 0, v_txt);

  update public.ob_steps set content = '{"language":"pt-BR"}'::jsonb where id = v_s_com_sem;
  v_txt := pg_temp._t17_falha(format(
    'update public.ob_campaigns set li_engagement_steps = true where id = %L', c_camp1));
  select li_engagement_steps into v_b from public.ob_campaigns where id = c_camp1;
  insert into _t17_res values ('49 trigger ACEITA o caso valido: pausada, sem matricula, com idioma',
    v_txt = 'SEM_ERRO' and v_b, v_txt || ' / chave=' || v_b);

  -- Com a chave ja ligada, ligar de novo e inofensivo, e DESLIGAR passa sempre:
  -- prender a saida seria prender quem esta tentando parar.
  v_txt := pg_temp._t17_falha(format(
    'update public.ob_campaigns set li_engagement_steps = true where id = %L', c_camp1));
  insert into _t17_res values ('50 ligar de novo uma campanha ja ligada e inofensivo',
    v_txt = 'SEM_ERRO', v_txt);

  update public.ob_campaigns set status = 'active' where id = c_camp1;
  v_txt := pg_temp._t17_falha(format(
    'update public.ob_campaigns set li_engagement_steps = false where id = %L', c_camp1));
  insert into _t17_res values ('51 desligar passa livre, inclusive em campanha ativa',
    v_txt = 'SEM_ERRO', v_txt);

  -- ============================== RLS E GRANTS ==============================
  select count(*) into v_n from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
   where ns.nspname = 'public' and c.relrowsecurity
     and c.relname in ('ob_li_engagements','ob_li_post_screenings','li_sender_engagement_usage');
  insert into _t17_res values ('52 RLS ligada nas tres tabelas novas', v_n = 3, v_n::text);

  -- has_table_privilege, nunca information_schema.role_table_grants (003).
  select count(*) into v_n
    from unnest(array['public.ob_li_engagements','public.ob_li_post_screenings',
                      'public.li_sender_engagement_usage']) t(rel)
   where has_table_privilege('anon', t.rel, 'SELECT')
      or has_table_privilege('anon', t.rel, 'INSERT')
      or has_table_privilege('anon', t.rel, 'UPDATE')
      or has_table_privilege('anon', t.rel, 'DELETE')
      or has_table_privilege('anon', t.rel, 'TRUNCATE');
  insert into _t17_res values ('53 anon nao tem privilegio nenhum (nem TRUNCATE, que RLS nao segura)',
    v_n = 0, v_n::text);

  select count(*) into v_n
    from unnest(array['public.ob_li_engagements','public.ob_li_post_screenings',
                      'public.li_sender_engagement_usage']) t(rel)
   where has_table_privilege('authenticated', t.rel, 'SELECT')
     and not (has_table_privilege('authenticated', t.rel, 'INSERT')
           or has_table_privilege('authenticated', t.rel, 'UPDATE')
           or has_table_privilege('authenticated', t.rel, 'DELETE')
           or has_table_privilege('authenticated', t.rel, 'TRUNCATE'));
  insert into _t17_res values ('54 authenticated so le', v_n = 3, v_n::text);

  select count(*) into v_n from pg_policies
   where schemaname = 'public' and policyname = 'team_read'
     and tablename in ('ob_li_engagements','ob_li_post_screenings','li_sender_engagement_usage');
  insert into _t17_res values ('55 policy team_read nas tres tabelas', v_n = 3, v_n::text);

  -- ===================== PLACAR, com guarda (#48) ===========================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _t17_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t17_res where not ok;
  raise exception E'PLACAR 017/018 (esquema, vagas, CHECKs, tetos, chave): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
