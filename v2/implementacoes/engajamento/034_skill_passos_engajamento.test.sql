-- =============================================================================
-- 034_skill_passos_engajamento.test.sql — Tarefa 9.0 (prd-comentarios-linkedin)
-- O CONTRATO DA SKILL CONTRA O BANCO, no molde de 013_skill_engajamento.test.sql:
--   (1) a assinatura que a receita chama existe, com os nomes de parametro citados;
--   (2) TODA chave que as skills imprimem existe no RETORNO do status (#107) — a lista
--       `c_chaves` e conferida contra as skills pela suite Node (asercao 51), entao a
--       skill nao pode citar um campo que esta lista nao cubra;
--   (3) o que o banco RECUSA quando a chave e ligada (campanha no ar, campanha com leads
--       ja carregados, passo de comentario sem idioma) e o que ele NAO confere — ligar
--       cedo demais passa, e o passo criado depois escapa do trigger (#128), que e por que
--       a skill confere `comentarios_sem_idioma` antes de ativar;
--   (4) os blocos SQL de `sql-receitas.md §3b` EXECUTAM COMO ESCRITOS — eles estao
--       aqui como literal `$rec$…$rec$`, e a suite Node (asercao 52) prova que o
--       literal e byte a byte o que esta no arquivo da skill. Aqui so os placeholders
--       `<SEQ_ID>`/`<CAMPAIGN_ID>` sao trocados pelos ids sinteticos.
--
-- >>> O QUE ESTA SUITE NAO ALCANCA, dito sem suavizar: a acao `preview` e HTTP, entao
-- >>> as chaves DA PREVIA nao podem ser conferidas daqui. Quem as confere e a suite
-- >>> Node, contra o `index.ts` publicado (asercoes 34-36, 38-39) — a mesma divisao do
-- >>> contrato #77: a asercao sobre o que OUTRO componente produz sai da fonte dele.
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza. Nada fica
-- >>> gravado. RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48); `ok` NULL conta
-- >>> como falha. Mercado, conta, campanha, leads e matriculas sinteticos; nenhuma linha
-- >>> real e lida como entrada nem alterada, e NENHUMA chamada externa sai daqui.
-- =============================================================================
do $suite$
declare
  c_total constant int := 23;
  c_mkt   constant text := '_t34';
  c_conta constant text := '_t34_conta';

  -- >>> RECEITAS COPIADAS DE sql-receitas.md §3b (a suite Node prova que sao identicas)
  c_rec_passos constant text := $rec$INSERT INTO ob_steps (sequence_id, sort_order, type, content) VALUES
 ('<SEQ_ID>', 0, 'linkedin_visit',        '{}'),
 ('<SEQ_ID>', 1, 'wait',                  '{"days":2}'),
 ('<SEQ_ID>', 2, 'linkedin_react_post',   '{"reaction_type":"linkedin_like"}'),
 ('<SEQ_ID>', 3, 'wait',                  '{"days":4}'),
 ('<SEQ_ID>', 4, 'linkedin_comment_post', '{"language":"pt-BR","tone_hint":"<orientação de tom, opcional>"}'),
 ('<SEQ_ID>', 5, 'end',                   '{}');$rec$;
  c_rec_chave  constant text := $rec$UPDATE ob_campaigns SET li_engagement_steps = true WHERE id = '<CAMPAIGN_ID>';$rec$;
  c_rec_status constant text := $rec$SELECT ob_li_engagement_status('<CAMPAIGN_ID>');$rec$;

  -- >>> AS CHAVES QUE AS SKILLS IMPRIMEM (a Node confere que cobre o que elas citam)
  -- `[]` = lista: o item conferido e o PRIMEIRO, e lista vazia REPROVA — a fixture tem
  -- de produzir cada uma, senao a asercao passaria por ausencia.
  c_chaves constant text[] := array[
    'ok', 'campaign_id', 'campanha', 'status_campanha', 'gerado_em',
    'volume.visita.concluidos', 'volume.visita.leads_alcancados', 'volume.visita.na_fila',
    'volume.visita.passos_pulados', 'volume.visita.descartados', 'volume.visita.falhas',
    'volume.visita.prontos', 'volume.visita.em_voo', 'volume.visita.incertos',
    'volume.curtida.concluidos', 'volume.comentario.concluidos',
    'comentarios_publicados[].lead_nome', 'comentarios_publicados[].empresa',
    'comentarios_publicados[].linkedin_url', 'comentarios_publicados[].post_url',
    'comentarios_publicados[].texto', 'comentarios_publicados[].idioma',
    'comentarios_publicados[].conta_nome', 'comentarios_publicados[].comentado_em',
    'comentarios_publicados[].lead_respondeu_em', 'comentarios_publicados[].sumiu_em',
    -- BUG-02 / #184: sem `origem` a lista de remocao nao diz o que ESTA campanha publicou e
    -- o que a conta ja tinha no ar. A skill tem de consumir e traduzir os dois valores.
    'comentarios_publicados[].origem',
    'pode_ter_sido_publicado[].lead_nome', 'pode_ter_sido_publicado[].post_url',
    'pode_ter_sido_publicado[].situacao', 'pode_ter_sido_publicado[].motivo',
    'pode_ter_sido_publicado[].desde',
    'pulados_por_motivo[].acao', 'pulados_por_motivo[].motivo', 'pulados_por_motivo[].total',
    'descartes_por_familia[].familia', 'descartes_por_familia[].total',
    'descartes_por_familia[].motivos',
    'falhas_por_motivo[].acao', 'falhas_por_motivo[].motivo', 'falhas_por_motivo[].total',
    'falhas_por_motivo[].sem_efeito',
    'respostas.total', 'respostas.leads', 'respostas.avisos_pendentes',
    'respostas.em_acompanhamento', 'respostas.lista',
    'cotas[].conta_nome', 'cotas[].ativa', 'cotas[].fuso', 'cotas[].janela_aberta_agora',
    'cotas[].visita.teto', 'cotas[].visita.usado', 'cotas[].curtida.teto',
    'cotas[].comentario.teto', 'cotas[].comentario.usado',
    'metricas.taxa_de_resposta.pct', 'metricas.taxa_de_resposta.leads_comentados',
    'metricas.taxa_de_resposta.leads_com_resposta',
    'metricas.aproveitamento_da_triagem.posts_analisados',
    'metricas.aproveitamento_da_triagem.aprovados_na_triagem',
    'metricas.aproveitamento_da_triagem.pct',
    'resumo_ativacao.campanha_pausada', 'resumo_ativacao.chave_ligada',
    'resumo_ativacao.leads_carregados', 'resumo_ativacao.comentarios_sem_idioma',
    'resumo_ativacao.passos'];

  v_camp uuid; v_camp2 uuid; v_camp3 uuid; v_seq uuid; v_seq2 uuid; v_seq3 uuid;
  v_s_vis uuid; v_s_lik uuid; v_s_com uuid; v_s_semlang uuid; v_s3_com uuid;
  v_lead uuid; v_enr uuid; v_id uuid; v_r jsonb;
  v_st jsonb; v_txt text; v_i int; v_n int;
  v_faltando text[] := '{}';
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t34_res(name text, ok boolean, detail text) on commit drop;
  delete from _t34_res;

  -- ------------------------------------------------------------------ helpers
  create or replace function pg_temp._t34_erro(p_sql text)
  returns text language plpgsql as $h$
  declare v_m text;
  begin
    execute p_sql;
    return 'SEM_ERRO';
  exception when others then
    get stacked diagnostics v_m = message_text;
    return sqlstate || ' :: ' || v_m;
  end $h$;

  -- caminho pontilhado; `[]` desce para o PRIMEIRO item e lista vazia devolve false
  create or replace function pg_temp._t34_tem(p_doc jsonb, p_path text)
  returns boolean language plpgsql as $h$
  declare v jsonb := p_doc; v_seg text; v_lista boolean;
  begin
    foreach v_seg in array string_to_array(p_path, '.') loop
      v_lista := right(v_seg, 2) = '[]';
      if v_lista then v_seg := left(v_seg, -2); end if;
      if v is null or jsonb_typeof(v) <> 'object' or not (v ? v_seg) then return false; end if;
      v := v -> v_seg;
      if v_lista then
        if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) = 0 then return false; end if;
        v := v -> 0;
      end if;
    end loop;
    return true;
  end $h$;

  -- uma linha do registro pelo ESCRITOR UNICO, como a edge a cria (#16, #77)
  create or replace function pg_temp._t34_nova(p_transition text, p_patch jsonb)
  returns uuid language plpgsql as $h$
  declare v jsonb;
  begin
    v := public.ob_li_record_engagement(null, p_transition, p_patch);
    if coalesce(v->>'ok', 'false') <> 'true' then
      raise exception '034: o escritor recusou a linha: %', v::text;
    end if;
    return (v->>'engagement_id')::uuid;
  end $h$;

  -- ============================ FIXTURE ====================================
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values (c_mkt, 'America/New_York', 9, 18, true, false);
  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (c_conta, '_t34 Conta', c_mkt, true);

  insert into public.ob_campaigns (name, status) values ('_t34 campanha', 'paused') returning id into v_camp;
  insert into public.ob_campaign_senders (campaign_id, linkedin_account_id) values (v_camp, c_conta);
  insert into public.ob_sequences (campaign_id, name, version, is_active)
  values (v_camp, '_t34 seq', 'A', true) returning id into v_seq;

  -- ====================== 1) A RECEITA (a): OS PASSOS ======================
  -- Executa o bloco EXATAMENTE como esta escrito na skill, so com o id trocado.
  v_txt := pg_temp._t34_erro(replace(c_rec_passos, '<SEQ_ID>', v_seq::text));
  insert into _t34_res values ('01 a receita dos passos (§3b a) executa como escrita',
    v_txt = 'SEM_ERRO', v_txt);

  select count(*) into v_n from public.ob_steps where sequence_id = v_seq;
  insert into _t34_res values ('02 a receita cria os seis toques, com os tres tipos novos na ordem',
    v_n = 6
    and (select array_agg(type order by sort_order) from public.ob_steps where sequence_id = v_seq)
        = array['linkedin_visit','wait','linkedin_react_post','wait','linkedin_comment_post','end'],
    v_n::text);

  select id into v_s_vis from public.ob_steps where sequence_id = v_seq and type = 'linkedin_visit';
  select id into v_s_lik from public.ob_steps where sequence_id = v_seq and type = 'linkedin_react_post';
  select id into v_s_com from public.ob_steps where sequence_id = v_seq and type = 'linkedin_comment_post';

  insert into _t34_res values ('03 o idioma e a orientacao de tom entram no passo de comentario, e a reacao no de curtida',
    (select content->>'language' from public.ob_steps where id = v_s_com) = 'pt-BR'
    and (select content ? 'tone_hint' from public.ob_steps where id = v_s_com)
    and (select content->>'reaction_type' from public.ob_steps where id = v_s_lik) = 'linkedin_like',
    (select content::text from public.ob_steps where id = v_s_com));

  -- ================== 2) A ORDEM: A CHAVE, ANTES DOS LEADS =================
  v_txt := pg_temp._t34_erro(replace(c_rec_chave, '<CAMPAIGN_ID>', v_camp::text));
  insert into _t34_res values ('04 a receita da chave (§3b b) executa na ordem certa: campanha pausada, com idioma e SEM matricula',
    v_txt = 'SEM_ERRO'
    and (select li_engagement_steps from public.ob_campaigns where id = v_camp), v_txt);

  -- desligar passa livre: e a alavanca de emergencia, e prender a saida seria prender
  -- quem esta tentando parar
  v_txt := pg_temp._t34_erro(format('update public.ob_campaigns set li_engagement_steps=false where id=%L', v_camp));
  insert into _t34_res values ('05 DESLIGAR a chave nunca e barrado',
    v_txt = 'SEM_ERRO' and not (select li_engagement_steps from public.ob_campaigns where id = v_camp), v_txt);

  -- campanha no ar: recusa
  update public.ob_campaigns set status = 'active' where id = v_camp;
  v_txt := pg_temp._t34_erro(replace(c_rec_chave, '<CAMPAIGN_ID>', v_camp::text));
  insert into _t34_res values ('06 campanha no ar: a chave e RECUSADA, com a frase que a receita traduz',
    v_txt like '22023%' and v_txt like '%so pode ser ligada com a campanha pausada%', v_txt);
  update public.ob_campaigns set status = 'paused' where id = v_camp;

  -- passo de comentario sem idioma: recusa (RF-38)
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 6, 'linkedin_comment_post', '{}'::jsonb) returning id into v_s_semlang;
  v_txt := pg_temp._t34_erro(replace(c_rec_chave, '<CAMPAIGN_ID>', v_camp::text));
  insert into _t34_res values ('07 passo de comentario SEM IDIOMA: a chave e RECUSADA, com a frase que a receita traduz',
    v_txt like '22023%' and v_txt like '%passo(s) de comentario sem idioma definido%', v_txt);
  delete from public.ob_steps where id = v_s_semlang;

  -- agora a ordem certa de novo, e so entao os leads
  v_txt := pg_temp._t34_erro(replace(c_rec_chave, '<CAMPAIGN_ID>', v_camp::text));
  insert into _t34_res values ('08 corrigido o idioma, a chave liga de novo',
    v_txt = 'SEM_ERRO' and (select li_engagement_steps from public.ob_campaigns where id = v_camp), v_txt);

  -- LEADS (o `confirm` da skill): 3 matriculas
  for v_i in 1..3 loop
    insert into public.ob_leads (first_name, last_name, company, linkedin_url)
    values ('_t34', 'Lead ' || v_i, '_T34 Corp', 'https://www.linkedin.com/in/t34-' || v_i)
    returning id into v_lead;
    insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status,
                                       assigned_linkedin_account, next_step_id, next_run_at)
    values (v_lead, v_camp, v_seq, 'active', c_conta, v_s_com, now()) returning id into v_enr;
  end loop;

  -- A ORDEM ERRADA, numa campanha propria: montada igual, mas com as pessoas ANTES da chave.
  -- (Nao da para provar isto desligando a chave da campanha 1: depois das matriculas ela nao
  -- volta mais, e e exatamente esse o ponto — a porta de saida existe, a de entrada nao.)
  insert into public.ob_campaigns (name, status) values ('_t34 ordem errada', 'paused') returning id into v_camp3;
  insert into public.ob_sequences (campaign_id, name, version, is_active)
  values (v_camp3, '_t34 seq3', 'A', true) returning id into v_seq3;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq3, 0, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb) returning id into v_s3_com;
  insert into public.ob_leads (first_name, last_name, company, linkedin_url)
  values ('_t34', 'Lead 9', '_T34 Corp', 'https://www.linkedin.com/in/t34-9') returning id into v_lead;
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status,
                                     assigned_linkedin_account, next_step_id, next_run_at)
  values (v_lead, v_camp3, v_seq3, 'active', c_conta, v_s3_com, now());
  v_txt := pg_temp._t34_erro(replace(c_rec_chave, '<CAMPAIGN_ID>', v_camp3::text));
  insert into _t34_res values ('09 DEPOIS de carregar os leads a chave e RECUSADA — a receita so funciona na ordem escrita',
    v_txt like '22023%' and v_txt like '%so pode ser ligada em campanha sem leads carregados%'
    and not (select li_engagement_steps from public.ob_campaigns where id = v_camp3), v_txt);

  -- O LIMITE CONHECIDO DO TRIGGER (#128), que e a razao do aviso da Fase 3c: a conferencia
  -- do idioma acontece NO INSTANTE em que a chave liga. Um passo de comentario criado DEPOIS
  -- passa livre — e quem pega isso antes de ativar e o campo que a skill manda conferir.
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 7, 'linkedin_comment_post', '{}'::jsonb) returning id into v_s_semlang;
  insert into _t34_res values ('10 passo de comentario criado DEPOIS da chave nao passa pelo trigger, e o status acusa (as duas camadas do RF-38, #128)',
    (select li_engagement_steps from public.ob_campaigns where id = v_camp)
    and (public.ob_li_engagement_status(v_camp)->'resumo_ativacao'->>'comentarios_sem_idioma')::int = 1,
    (public.ob_li_engagement_status(v_camp)->'resumo_ativacao'->>'comentarios_sem_idioma'));
  delete from public.ob_steps where id = v_s_semlang;

  -- ============ 3) A FIXTURE DO REGISTRO, PELO ESCRITOR UNICO ==============
  -- comentario publicado (a lista de remocao manual)
  v_id := pg_temp._t34_nova('queued', jsonb_build_object(
    'action', 'comment', 'campaign_id', v_camp, 'enrollment_id', v_enr,
    'step_id', v_s_com, 'lead_id', v_lead, 'unipile_account_id', c_conta,
    'post_id', 'urn:li:activity:3401', 'post_url', 'https://www.linkedin.com/feed/update/urn:li:activity:3401/',
    'posted_at', now() - interval '3 days',
    'comment_text', 'Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.',
    'comment_language', 'pt-BR'));
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'done', jsonb_build_object('comment_id', '7500000000000034001'));
  perform public.ob_li_record_engagement(v_id, 'reply_received', jsonb_build_object(
    'reply_comment_id', '7500000000000034002', 'lead_replied_at', now() - interval '1 hour'));

  -- comentario INCERTO (a lista irma: pode ter saido)
  v_id := pg_temp._t34_nova('queued', jsonb_build_object(
    'action', 'comment', 'campaign_id', v_camp, 'enrollment_id', v_enr,
    'step_id', v_s_com, 'lead_id', v_lead, 'unipile_account_id', c_conta,
    'post_id', 'urn:li:activity:3402', 'post_url', 'https://www.linkedin.com/feed/update/urn:li:activity:3402/',
    'posted_at', now() - interval '4 days',
    'comment_text', 'Comparar o custo por transacao antes e depois e o que mostra se a migracao pagou o proprio caminho.',
    'comment_language', 'pt-BR'));
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'uncertain', '{}'::jsonb);

  -- visita concluida, curtida concluida, um descarte e uma falha
  v_id := pg_temp._t34_nova('queued', jsonb_build_object(
    'action', 'visit', 'campaign_id', v_camp, 'enrollment_id', v_enr,
    'step_id', v_s_vis, 'lead_id', v_lead, 'unipile_account_id', c_conta));
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'done', jsonb_build_object('payload', jsonb_build_object('http', 200)));

  v_id := pg_temp._t34_nova('queued', jsonb_build_object(
    'action', 'like', 'campaign_id', v_camp, 'enrollment_id', v_enr,
    'step_id', v_s_lik, 'lead_id', v_lead, 'unipile_account_id', c_conta,
    'post_id', 'urn:li:activity:3403', 'post_url', 'https://www.linkedin.com/feed/update/urn:li:activity:3403/',
    'posted_at', now() - interval '2 days', 'reaction_type', 'linkedin_like'));
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'done', jsonb_build_object('payload', jsonb_build_object('http', 201)));

  perform pg_temp._t34_nova('discarded', jsonb_build_object(
    'action', 'comment', 'campaign_id', v_camp, 'enrollment_id', v_enr,
    'step_id', v_s_com, 'lead_id', v_lead, 'unipile_account_id', c_conta,
    'post_id', 'urn:li:activity:3404', 'post_url', 'https://www.linkedin.com/feed/update/urn:li:activity:3404/',
    'posted_at', now() - interval '5 days',
    'family', 'tema_sensivel', 'reason', 'li_engage:triagem_comentario:duro',
    'payload', jsonb_build_object('confianca', 0.9)));

  v_id := pg_temp._t34_nova('queued', jsonb_build_object(
    'action', 'comment', 'campaign_id', v_camp, 'enrollment_id', v_enr,
    'step_id', v_s_com, 'lead_id', v_lead, 'unipile_account_id', c_conta,
    'post_id', 'urn:li:activity:3405', 'post_url', 'https://www.linkedin.com/feed/update/urn:li:activity:3405/',
    'posted_at', now() - interval '90 days',
    'comment_text', 'Texto que nunca sai porque a publicacao ja passou da janela de sessenta dias na retentativa.',
    'comment_language', 'pt-BR'));
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'failed', jsonb_build_object(
    'family', 'contexto_post', 'reason', 'li_engage:post_fora_da_data',
    'payload', jsonb_build_object('noop', 'post_fora_da_data')));

  -- PASSO PULADO: pelo produtor real do evento (o mesmo que a maquina de estados chama)
  perform public.ob_skip_step(v_enr, v_s_vis, 'li_engage:opt_out');

  -- ============ 4) O STATUS: A RECEITA (c) E AS CHAVES (#107) =============
  v_txt := pg_temp._t34_erro(replace(c_rec_status, '<CAMPAIGN_ID>', v_camp::text));
  insert into _t34_res values ('11 a receita do status (§3b c) executa como escrita',
    v_txt = 'SEM_ERRO', v_txt);

  v_st := public.ob_li_engagement_status(v_camp);
  insert into _t34_res values ('12 o status responde ok e identifica a campanha',
    (v_st->>'ok') = 'true' and (v_st->>'campaign_id') = v_camp::text
    and (v_st->>'status_campanha') = 'paused', v_st->>'campanha');

  select array_agg(k) into v_faltando
    from unnest(c_chaves) k where not pg_temp._t34_tem(v_st, k);
  insert into _t34_res values ('13 TODA chave que as skills imprimem existe no retorno do status (#107)',
    v_faltando is null or cardinality(v_faltando) = 0,
    coalesce(array_to_string(v_faltando, ', '), '(nenhuma faltando)'));

  insert into _t34_res values ('14 a guarda da lista de chaves: ela cobre as dez familias de dados do relatorio',
    cardinality(c_chaves) >= 60
    and (select count(distinct split_part(k, '.', 1)) from unnest(c_chaves) k) >= 12,
    cardinality(c_chaves)::text);

  -- ============== 5) O QUE CADA BLOCO DA SKILL VAI IMPRIMIR ===============
  insert into _t34_res values ('15 COMENTARIOS-PUBLICADOS traz o texto exato e a conta que COMENTOU (#102), nao a conta de hoje da matricula',
    jsonb_array_length(v_st->'comentarios_publicados') = 1
    and (v_st->'comentarios_publicados'->0->>'texto') like 'Rodar os dois sistemas%'
    and (v_st->'comentarios_publicados'->0->>'conta_nome') = '_t34 Conta'
    and (v_st->'comentarios_publicados'->0->>'idioma') = 'pt-BR',
    (v_st->'comentarios_publicados'->0)::text);

  insert into _t34_res values ('16 PODE-TER-SAIDO separa o incerto do publicado: ele NAO entra na lista de remocao',
    jsonb_array_length(v_st->'pode_ter_sido_publicado') = 1
    and (v_st->'pode_ter_sido_publicado'->0->>'situacao') = 'incerto'
    and (v_st->'pode_ter_sido_publicado'->0->>'post_url') like '%3402%'
    and not exists (select 1 from jsonb_array_elements(v_st->'comentarios_publicados') x
                     where x->>'post_url' like '%3402%'),
    (v_st->'pode_ter_sido_publicado'->0)::text);

  insert into _t34_res values ('17 PULADOS-E-DESCARTES: o pulo vem do evento do motor e o descarte vem do registro, com a familia',
    (select count(*) from jsonb_array_elements(v_st->'pulados_por_motivo') x
      where x->>'acao' = 'visita' and x->>'motivo' = 'li_engage:opt_out') = 1
    and (select count(*) from jsonb_array_elements(v_st->'descartes_por_familia') x
          where x->>'familia' = 'tema_sensivel') = 1
    and (v_st->'volume'->'visita'->>'passos_pulados')::int = 1,
    (v_st->'pulados_por_motivo')::text);

  insert into _t34_res values ('18 a falha do POST sai marcada como sem_efeito — o status nao a conta como conta com problema',
    (select (x->>'sem_efeito')::int = 1 and (x->>'acao') = 'comentario'
       from jsonb_array_elements(v_st->'falhas_por_motivo') x
      where x->>'motivo' = 'li_engage:post_fora_da_data'),
    (v_st->'falhas_por_motivo')::text);

  insert into _t34_res values ('19 COTAS-POR-PERFIL: os tres tetos sao os do banco (30/15/8) e o usado do dia ja conta o que saiu',
    (select (x->'visita'->>'teto')::int = 30 and (x->'curtida'->>'teto')::int = 15
        and (x->'comentario'->>'teto')::int = 8
        and (x->'comentario'->>'usado')::int >= 3 and (x->'visita'->>'usado')::int >= 1
        and (x->>'conta_nome') = '_t34 Conta' and (x->>'ativa')::boolean
       from jsonb_array_elements(v_st->'cotas') x where x->>'conta' = c_conta),
    (v_st->'cotas')::text);

  insert into _t34_res values ('20 RESPOSTAS: a resposta ao comentario e contada, e o resumo de ativacao mostra a chave, a pausa e as pessoas',
    (v_st->'respostas'->>'total')::int = 1 and (v_st->'respostas'->>'leads')::int = 1
    and (v_st->'resumo_ativacao'->>'chave_ligada')::boolean
    and (v_st->'resumo_ativacao'->>'campanha_pausada')::boolean
    and (v_st->'resumo_ativacao'->>'leads_carregados')::int = 3
    and (v_st->'resumo_ativacao'->>'comentarios_sem_idioma')::int = 0,
    (v_st->'resumo_ativacao')::text);

  -- ================= 6) A ASSINATURA QUE A RECEITA CHAMA ==================
  insert into _t34_res values ('21 a assinatura do status e a citada: p_campaign_id + p_lead_id opcional, e a chamada de um argumento so funciona',
    (select pg_get_function_arguments(p.oid) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'ob_li_engagement_status')
      = 'p_campaign_id uuid, p_lead_id uuid DEFAULT NULL::uuid'
    and pg_temp._t34_erro(format('select public.ob_li_engagement_status(%L::uuid)', v_camp)) = 'SEM_ERRO',
    null);

  -- campanha sem passo novo nao quebra a skill de status (ela roda em toda campanha)
  insert into public.ob_campaigns (name, status) values ('_t34 sem passo novo', 'paused') returning id into v_camp2;
  insert into public.ob_sequences (campaign_id, name, version, is_active)
  values (v_camp2, '_t34 seq2', 'A', true) returning id into v_seq2;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_seq2, 0, 'email', '{}'::jsonb);
  insert into _t34_res values ('22 campanha SEM passo novo devolve zeros e listas vazias, sem erro — o status nao precisa saber antes',
    pg_temp._t34_erro(format('select public.ob_li_engagement_status(%L::uuid)', v_camp2)) = 'SEM_ERRO'
    and (public.ob_li_engagement_status(v_camp2)->'resumo_ativacao'->>'tem_passo_novo') = 'false'
    and jsonb_array_length(public.ob_li_engagement_status(v_camp2)->'comentarios_publicados') = 0,
    null);

  -- ============== 7) A PARADA DE EMERGENCIA DA §3b (d) ====================
  -- Do review (m3): a receita ensina zerar o teto da conta como parada de emergencia, e
  -- nenhuma suite executava isso. E a alavanca que NAO expira e que nao exige mexer na
  -- chave — importante, porque desligar a chave numa campanha no ar PULA os passos.
  v_txt := pg_temp._t34_erro(format(
    'update public.li_senders set daily_comment_cap = 0 where unipile_account_id = %L', c_conta));
  v_st := public.ob_li_engagement_status(v_camp);
  insert into _t34_res values ('23 zerar o teto de comentario da conta e aceito, aparece no status e NAO mexe na chave nem na campanha',
    v_txt = 'SEM_ERRO'
    and (select (x->'comentario'->>'teto')::int = 0 and (x->'comentario'->>'restante')::int = 0
           from jsonb_array_elements(v_st->'cotas') x where x->>'conta' = c_conta)
    and (select li_engagement_steps and status = 'paused' from public.ob_campaigns where id = v_camp)
    and (select daily_visit_cap = 30 and daily_step_like_cap = 15
           from public.li_senders where unipile_account_id = c_conta),
    v_txt);

  -- ===================== PLACAR, com guarda (#48) ==========================
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail from _t34_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t34_res where ok is not true;
  raise exception E'PLACAR 034 (skills dos passos de engajamento): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
