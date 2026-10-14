-- =============================================================================
-- 031_ob_li_engagement_status.test.sql — Tarefa 7.0 (prd-comentarios-linkedin)
-- ob_li_engagement_status: chaves do contrato conferidas no RETORNO (#107), lista de remocao
-- completa (#73) com a conta que comentou (#102), comentario incerto a parte, pulados por
-- motivo, descartes por familia, cotas no dia da conta, metricas com numeros conhecidos,
-- filtro por lead, campanha sem passo novo e blindagem.
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza. Nada fica
-- >>> gravado (#51: nenhuma chamada do pg_net sai, e nenhuma e disparada aqui).
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48); `ok` NULL conta como falha.
-- >>> Mercado, contas, campanhas, leads e matriculas sinteticos; nenhuma linha real e lida
-- >>> como entrada nem alterada.
--
-- FIXTURE ALCANCAVEL PELO PRODUTOR (#77, #115). Toda linha do registro nasce pelo escritor
-- unico com os corpos que a edge ob-li-engage de fato manda: `v_corpos` e `v_corpos_watch`
-- sao um RECORTE dos corpos capturados pela suite Node rodando o index.ts de producao
-- (ob-li-engage.ledger-bodies.json e ob-li-engage.watch-bodies.json), e o teste 117c da suite
-- Node confere que o recorte e identico ao capturado. NAO edite os JSON a mao: rode
--   node ob-li-engage.unit.test.mjs --atualizar-corpos
-- Os corpos citam os ids sinteticos da suite 024; o helper _t31_patch troca campanha,
-- matricula, lead, passo, conta e publicacao pelos deste cenario, um lead por replay, para
-- que as vagas de um nao colidam com as de outro. Os PULOS (step_skipped) saem da propria
-- ob_li_engage_step em modo real, como o tick a chama. A unica escrita por fora e uma linha
-- de uso num dia que NAO e o da conta (asercao 23): e o que prova o fuso.
--
-- RELOGIO. O mercado sintetico usa um fuso escolhido na hora (Etc/GMT-13 ou Etc/GMT+12) para
-- que o dia DA CONTA seja sempre diferente do dia em UTC, a qualquer hora que a suite rode.
-- =============================================================================
do $suite$
declare
  c_total constant int := 39;
  c_mkt   constant text := '_t31';
  c_a     constant text := '_t31_conta_a';
  c_b     constant text := '_t31_conta_b';
  c_c     constant text := '_t31_conta_c';
  c_d     constant text := '_t31_conta_d';
  c_md5   constant text := 'f41faa2fa7401729840124c6fbe11dde';  -- 038 (C1 do review, 01/10); era f56a720b... no 036 e 85ac35fe... na 7.0

  -- >>> CORPOS CAPTURADOS (gerado; nao editar a mao)
  v_corpos jsonb := $corpos${"gerado_por":"ob-li-engage.unit.test.mjs","observacao":"Recorte de ob-li-engage.ledger-bodies.json reexecutado pela suite 031 (status da 7.0). Regerar com --atualizar-corpos.","cenarios":[{"nome":"comment_prepare_sem_idioma","linha_inicial":null,"chamadas":[{"alvo":"nova","transition":"skipped","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","family":"validacao","reason":"li_engage:sem_idioma","payload":{}}}],"espera":{"linhas":[{"status":"skipped","reason":"li_engage:sem_idioma"}],"eventos":[]}},{"nome":"comment_prepare_juiz_reprova_e_tenta_o_proximo","linha_inicial":null,"chamadas":[{"alvo":"nova","transition":"discarded","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:1","post_url":"https://www.linkedin.com/posts/lead-teste_activity-1","posted_at":"2026-09-16T10:00:00.000Z","family":"validacao","reason":"li_engage:juiz","payload":{"specific":false,"no_pitch":true,"language_ok":true}}},{"alvo":"nova","transition":"ready","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:2","post_url":"https://www.linkedin.com/posts/lead-teste_activity-2","posted_at":"2026-09-14T13:00:00.000Z","post_language":"en","comment_language":"pt-BR","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","payload":{"triagem_comentario":"ok","confianca":0.95,"validador":"ok","juiz":"ok"}}}],"espera":{"linhas":[{"status":"discarded","family":"validacao"},{"status":"ready","action":"comment"}],"eventos":[]}},{"nome":"comment_prepare_tres_descartes_e_pula","linha_inicial":null,"chamadas":[{"alvo":"nova","transition":"discarded","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:1","post_url":"https://www.linkedin.com/posts/lead-teste_activity-1","posted_at":"2026-09-16T14:00:00.000Z","family":"tema_sensivel","reason":"li_engage:triagem_comentario:duro","payload":{"confianca":0.9}}},{"alvo":"nova","transition":"discarded","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:2","post_url":"https://www.linkedin.com/posts/lead-teste_activity-2","posted_at":"2026-09-16T13:00:00.000Z","family":"tema_sensivel","reason":"li_engage:triagem_comentario:duro","payload":{"confianca":0.9}}},{"alvo":"nova","transition":"discarded","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:3","post_url":"https://www.linkedin.com/posts/lead-teste_activity-3","posted_at":"2026-09-16T12:00:00.000Z","family":"tema_sensivel","reason":"li_engage:triagem_comentario:duro","payload":{"confianca":0.9}}},{"alvo":"nova","transition":"skipped","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","family":"contexto_post","reason":"li_engage:sem_post_elegivel","payload":{"posts_listados":4,"descartes_gratuitos":{"no_social_id":0,"repost":0,"cannot_react":0,"other_author":0,"before_year":0,"sem_autor":0,"ja_tentado":0,"sem_texto":0,"ja_reagido":0,"sem_permissao_comentario":0,"comentarios_demais":0,"mais_de_60_dias":0,"ja_usado_pela_conta":0},"tentados":3,"descartados":["li_engage:triagem_comentario:duro","li_engage:triagem_comentario:duro","li_engage:triagem_comentario:duro"]}}}],"espera":{"linhas":[{"status":"discarded"},{"status":"discarded"},{"status":"discarded"},{"status":"skipped","reason":"li_engage:sem_post_elegivel"}],"eventos":[]}},{"nome":"visit_done","linha_inicial":{"transition":"queued","patch":{"action":"visit","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2401","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"done","patch":{"payload":{"http":200}}}],"espera":{"status":"done","eventos":["li_profile_visited"]}},{"nome":"like_done","linha_inicial":{"transition":"queued","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","reaction_type":"linkedin_insightful"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"done","patch":{"reaction_type":"linkedin_insightful","payload":{"http":201}}}],"espera":{"status":"done","eventos":["li_post_liked"]}},{"nome":"like_conta_indisponivel","linha_inicial":{"transition":"queued","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","reaction_type":"linkedin_like"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"requeue","patch":{"reason":"li_engage:account_unavailable","adiamento":{"classe":"indisponivel","status":401,"type":"errors/disconnected_account","motivo":"account_unavailable","grita":false,"corpo":"{\"type\":\"errors/disconnected_account\"}"}}}],"espera":{"status":"queued","eventos":["li_engage_deferred"],"classe":"indisponivel","trava":true}},{"nome":"comment_done","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"done","patch":{"comment_id":"7505999999999999999","payload":{"http":201}}}],"espera":{"status":"done","eventos":["li_post_commented"],"comment_id":"7505999999999999999"}},{"nome":"comment_pre_conferencia_achou","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"done","patch":{"comment_id":"7505719191321317378","payload":{"achado_por":"pre_conferencia","texto_divergente":false}}}],"espera":{"status":"done","eventos":["li_post_commented"],"comment_id":"7505719191321317378"}},{"nome":"comment_limite_429","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"requeue","patch":{"reason":"li_engage:limite_429","adiamento":{"classe":"recusou","status":429,"type":"errors/too_many_requests","motivo":"limite_429","grita":false,"corpo":"{\"type\":\"errors/too_many_requests\"}"}}}],"espera":{"status":"queued","eventos":["li_engage_deferred"],"classe":"recusou","trava":true}},{"nome":"comment_fora_da_data","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-07-17T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"failed","patch":{"family":"contexto_post","reason":"li_engage:post_fora_da_data","payload":{"noop":"post_fora_da_data","http":null,"type":null}}}],"espera":{"status":"failed","eventos":["li_engage_failed"],"noop":"post_fora_da_data"}},{"nome":"comment_reconcile_achou_o_nosso","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"uncertain","patch":{}},{"alvo":"linha","transition":"done","patch":{"comment_id":"7505000000000000777","payload":{"achado_por":"reconcile","texto_divergente":false}}}],"espera":{"status":"done","eventos":["li_comment_uncertain","li_post_commented"],"comment_id":"7505000000000000777"}},{"nome":"comment_reconcile_quatro_buscas_e_failed","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"uncertain","patch":{}},{"alvo":"linha","transition":"reconcile_miss","patch":{}},{"alvo":"linha","transition":"reconcile_miss","patch":{}},{"alvo":"linha","transition":"reconcile_miss","patch":{}},{"alvo":"linha","transition":"reconcile_miss","patch":{}},{"alvo":"linha","transition":"failed","patch":{"reason":"li_engage:reconcile_nao_achou","payload":{"noop":"reconcile_nao_achou","buscas":4}}}],"espera":{"status":"failed","eventos":["li_comment_uncertain","li_engage_failed"],"noop":"reconcile_nao_achou","buscas":4}},{"nome":"visit_perfil_inexistente","linha_inicial":{"transition":"queued","patch":{"action":"visit","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2401","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"skipped","patch":{"family":"nao_avaliavel","reason":"li_engage:perfil_nao_encontrado","payload":{"http":404,"type":"errors/resource_not_found"}}}],"espera":{"status":"skipped","eventos":[],"reason":"li_engage:perfil_nao_encontrado"}},{"nome":"like_prepare_descarte_e_ready","linha_inicial":null,"chamadas":[{"alvo":"nova","transition":"discarded","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:1","post_url":"https://www.linkedin.com/posts/lead-teste_activity-1","posted_at":"2026-09-16T13:00:00.000Z","family":"tema_sensivel","reason":"li_engage:triagem_curtida","payload":{"motivo":"reprovado_pela_triagem"}}},{"alvo":"nova","transition":"ready","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:2","post_url":"https://www.linkedin.com/posts/lead-teste_activity-2","posted_at":"2026-09-16T06:00:00.000Z","reaction_type":"linkedin_like","payload":{"triagem_curtida":"ok","triagem_comentario":"ok"}}}],"espera":{"linhas":[{"status":"discarded","family":"tema_sensivel"},{"status":"ready","action":"like"}],"eventos":[]}}]}$corpos$::jsonb;
  v_corpos_watch jsonb := $corpos${"gerado_por":"ob-li-engage.unit.test.mjs","observacao":"Recorte de ob-li-engage.watch-bodies.json reexecutado pela suite 031 (status da 7.0). Regerar com --atualizar-corpos.","cenarios":[{"nome":"watch_resposta_do_lead_avisada","preparo":"agendada","chamadas":[{"transition":"reply_received","patch":{"reply_comment_id":"7505726583668842496","lead_replied_at":"2026-09-16T14:10:00.000Z"}},{"transition":"reply_claim","patch":{}}],"espera":{"respondeu":true,"avisado":true,"sumido":false,"proxima":"nula","eventos":1,"leitura_provada":false}},{"nome":"watch_comentario_sumido","preparo":"agendada","chamadas":[{"transition":"comment_gone","patch":{}}],"espera":{"respondeu":false,"avisado":false,"sumido":true,"proxima":"nula","eventos":0,"leitura_provada":false}}]}$corpos$::jsonb;

  v_tz text;
  v_camp uuid; v_camp2 uuid; v_camp3 uuid;
  v_seq uuid; v_seq2 uuid; v_seq3 uuid;
  v_s_vis uuid; v_s_lik uuid; v_s_com uuid; v_s_com2 uuid; v_s_reply uuid; v_s_semlang uuid; v_s3_com uuid;
  v_e uuid[] := '{}'; v_l uuid[] := '{}';
  v_enr uuid; v_id uuid; v_ids uuid[];
  v_st jsonb; v_st1 jsonb; v_st7 jsonb; v_st2 jsonb; v_st3 jsonb;
  v_j jsonb; v_x jsonb;
  v_n int; v_i int; v_txt text; v_b boolean;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t31_res(name text, ok boolean, detail text) on commit drop;
  delete from _t31_res;

  -- ------------------------------------------------------------------ helpers
  create or replace function pg_temp._t31_erro(p_sql text)
  returns text language plpgsql as $h$
  declare v_m text;
  begin
    execute p_sql;
    return 'SEM_ERRO';
  exception when others then
    get stacked diagnostics v_m = message_text;
    return sqlstate || ' :: ' || v_m;
  end $h$;

  -- cenario capturado pelo nome; nome que sumiu da captura aborta a suite em vez de pular
  create or replace function pg_temp._t31_sc(p_doc jsonb, p_nome text)
  returns jsonb language plpgsql as $h$
  declare v jsonb;
  begin
    select c into v from jsonb_array_elements(coalesce(p_doc->'cenarios', '[]'::jsonb)) c where c->>'nome' = p_nome;
    if v is null then
      raise exception '031: cenario capturado ausente: % (rode node ob-li-engage.unit.test.mjs --atualizar-corpos)', p_nome;
    end if;
    return v;
  end $h$;

  -- troca os ids sinteticos da 024 pelos deste cenario (so as chaves que o corpo ja traz)
  create or replace function pg_temp._t31_patch(p jsonb, m jsonb)
  returns jsonb language plpgsql as $h$
  declare v jsonb := coalesce(p, '{}'::jsonb); v_old text; v_new text;
  begin
    if v ? 'campaign_id'        then v := v || jsonb_build_object('campaign_id', m->>'campaign_id'); end if;
    if v ? 'enrollment_id'      then v := v || jsonb_build_object('enrollment_id', m->>'enrollment_id'); end if;
    if v ? 'lead_id'            then v := v || jsonb_build_object('lead_id', m->>'lead_id'); end if;
    if v ? 'unipile_account_id' then v := v || jsonb_build_object('unipile_account_id', m->>'conta'); end if;
    if v ? 'step_id'            then v := v || jsonb_build_object('step_id', m->'passos'->>(v->>'step_id')); end if;
    if v ? 'post_id' then
      v_old := regexp_replace(v->>'post_id', '^.*:', '');
      v_new := (m->>'post_prefixo') || v_old;
      v := v || jsonb_build_object('post_id', regexp_replace(v->>'post_id', v_old || '$', v_new));
      if v ? 'post_url' then
        v := v || jsonb_build_object('post_url', regexp_replace(v->>'post_url', '(\D)' || v_old || '(/?)$', '\1' || v_new || '\2'));
      end if;
    end if;
    return v;
  end $h$;

  -- reexecuta um cenario da edge: linha inicial + chamadas (ate p_max chamadas)
  create or replace function pg_temp._t31_replay(p_sc jsonb, p_m jsonb, p_max int default null)
  returns uuid[] language plpgsql as $h$
  declare v_id uuid; v_ids uuid[] := '{}'; v_r jsonb; v_call jsonb; v_n int := 0;
  begin
    if jsonb_typeof(p_sc->'linha_inicial') = 'object' then
      v_r := public.ob_li_record_engagement(null, p_sc->'linha_inicial'->>'transition',
                                            pg_temp._t31_patch(p_sc->'linha_inicial'->'patch', p_m));
      v_id := (v_r->>'engagement_id')::uuid;
      v_ids := v_ids || v_id;
    end if;
    for v_call in select c from jsonb_array_elements(p_sc->'chamadas') c loop
      v_n := v_n + 1;
      exit when p_max is not null and v_n > p_max;
      if v_call->>'alvo' = 'nova' then
        v_r := public.ob_li_record_engagement(null, v_call->>'transition', pg_temp._t31_patch(v_call->'patch', p_m));
        v_ids := v_ids || (v_r->>'engagement_id')::uuid;
      else
        perform public.ob_li_record_engagement(v_id, v_call->>'transition', pg_temp._t31_patch(v_call->'patch', p_m));
      end if;
    end loop;
    return v_ids;
  end $h$;

  -- chamadas da acao watch (6.0) sobre um comentario done
  create or replace function pg_temp._t31_watch(p_sc jsonb, p_id uuid, p_max int default null)
  returns void language plpgsql as $h$
  declare v_call jsonb; v_n int := 0;
  begin
    for v_call in select c from jsonb_array_elements(p_sc->'chamadas') c loop
      v_n := v_n + 1;
      exit when p_max is not null and v_n > p_max;
      perform public.ob_li_record_engagement(p_id, v_call->>'transition', v_call->'patch');
    end loop;
  end $h$;

  -- lead + matricula parada no passo + li_outbox (o que o preludio do tick garante)
  create or replace function pg_temp._t31_nova(p_n int, p_camp uuid, p_seq uuid, p_step uuid, p_conta text)
  returns uuid language plpgsql as $h$
  declare v_lead uuid; v_enr uuid; v_nome text := 'L' || lpad(p_n::text, 3, '0');
  begin
    insert into public.ob_leads (first_name, last_name, company, linkedin_url)
    values ('_t31', v_nome, '_T31 Corp ' || v_nome, 'https://www.linkedin.com/in/t31-' || lower(v_nome))
    returning id into v_lead;
    insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status,
                                        assigned_linkedin_account, next_step_id, next_run_at)
    values (v_lead, p_camp, p_seq, 'active', p_conta, p_step, now())
    returning id into v_enr;
    if p_conta is not null then
      insert into public.li_outbox (linkedin_url, unipile_account_id, language, status, ob_enrollment_id)
      values ('https://www.linkedin.com/in/t31-' || lower(v_nome), p_conta, 'pt-BR', 'li_queued', v_enr);
    end if;
    return v_enr;
  end $h$;

  create or replace function pg_temp._t31_map(p_enr uuid, p_n int, p_passos jsonb)
  returns jsonb language sql as $h$
    select jsonb_build_object('campaign_id', e.campaign_id, 'enrollment_id', e.id, 'lead_id', e.lead_id,
                              'conta', e.assigned_linkedin_account, 'passos', p_passos,
                              'post_prefixo', '3' || lpad(p_n::text, 3, '0'))
      from public.ob_enrollments e where e.id = p_enr
  $h$;

  -- a maquina de estados em modo REAL, como o tick a chama
  create or replace function pg_temp._t31_call(p_enr uuid)
  returns text language plpgsql as $h$
  declare e public.ob_enrollments; s public.ob_steps; l public.ob_leads; lo public.li_outbox;
  begin
    select * into e  from public.ob_enrollments where id = p_enr;
    select * into s  from public.ob_steps       where id = e.next_step_id;
    select * into l  from public.ob_leads       where id = e.lead_id;
    select * into lo from public.li_outbox      where ob_enrollment_id = e.id;
    return public.ob_li_engage_step(e, s, l, lo, false);
  end $h$;

  -- chaves de um objeto, em ordem de byte (collate "C": a ordem nao depende da collation do banco)
  create or replace function pg_temp._t31_k(p jsonb)
  returns text language sql immutable as $h$
    select case when jsonb_typeof(p) = 'object'
                then (select string_agg(k, ',' order by k collate "C") from jsonb_object_keys(p) k)
                else '(nao e objeto: ' || coalesce(jsonb_typeof(p), 'null') || ')' end
  $h$;

  -- todo elemento do array tem exatamente as chaves esperadas (e o array nao e vazio)
  create or replace function pg_temp._t31_ka(p jsonb, p_esperado text)
  returns text language sql immutable as $h$
    select case
             when jsonb_typeof(p) <> 'array' then '(nao e array)'
             when jsonb_array_length(p) = 0 then '(array vazio)'
             else coalesce((select string_agg(distinct pg_temp._t31_k(x), ' | ')
                              from jsonb_array_elements(p) x
                             where pg_temp._t31_k(x) <> p_esperado), 'ok')
           end
  $h$;

  -- ============================ CENARIO SINTETICO ===========================
  v_tz := case when extract(hour from now() at time zone 'UTC') >= 12 then 'Etc/GMT-13' else 'Etc/GMT+12' end;
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values (c_mkt, v_tz, 9, 18, true, false);
  -- A conta C prova o review m3: saldo NULO, mas uma hora de recarga a 60/h -> a reserva de leitura
  -- passaria, e a bandeira tem de dizer isso. A B tem saldo nulo e nenhuma recarga (sem carimbo).
  insert into public.li_senders (unipile_account_id, display_name, market, active, read_tokens,
                                 read_tokens_refilled_at, read_refill_per_hour) values
    (c_a, '_t31 Conta A', c_mkt, true, 5,    null,                     null),
    (c_b, '_t31 Conta B', c_mkt, true, null, null,                     60),
    (c_c, '_t31 Conta C', c_mkt, false, null, now() - interval '1 hour', 60),
    (c_d, '_t31 Conta D', c_mkt, true, 5,    null,                     null);

  -- chave ligada na criacao (pausada, sem matricula e sem passo: o trigger aceita)
  insert into public.ob_campaigns (name, status, li_engagement_steps)
  values ('_t31 campanha', 'paused', true) returning id into v_camp;
  insert into public.ob_campaign_senders (campaign_id, linkedin_account_id)
  values (v_camp, c_a), (v_camp, c_b), (v_camp, c_c);
  insert into public.ob_sequences (campaign_id, name, version, is_active)
  values (v_camp, '_t31 seq', 'A', true) returning id into v_seq;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 1, 'linkedin_visit', '{}'::jsonb) returning id into v_s_vis;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 2, 'linkedin_react_post', '{"reaction_type":"linkedin_celebrate"}'::jsonb) returning id into v_s_lik;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 3, 'linkedin_comment_post', '{"language":"pt-BR","tone_hint":"leve e direto"}'::jsonb) returning id into v_s_com;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 4, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb) returning id into v_s_com2;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 5, 'linkedin_reply_comment', '{}'::jsonb) returning id into v_s_reply;
  insert into public.ob_steps (sequence_id, sort_order, type, content, is_active)
  values (v_seq, 6, 'linkedin_comment_post', '{}'::jsonb, false) returning id into v_s_semlang;

  -- L01..L16: conta e passo em que a matricula esta parada
  for v_i in 1..16 loop
    v_enr := pg_temp._t31_nova(v_i, v_camp, v_seq,
               case when v_i in (11, 12) then v_s_vis else v_s_com end,
               case when v_i in (3, 4, 10, 13, 14, 16) then c_b else c_a end);
    v_e := v_e || v_enr;
    v_l := v_l || (select lead_id from public.ob_enrollments where id = v_enr);
  end loop;

  v_j := jsonb_build_object('00000000-0000-4000-8000-0000000a2401', v_s_vis,
                            '00000000-0000-4000-8000-0000000a2402', v_s_lik,
                            '00000000-0000-4000-8000-0000000a2403', v_s_com);

  -- L01 (A): visita concluida; comentario publicado; resposta do lead AVISADA
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'visit_done'), pg_temp._t31_map(v_e[1], 1, v_j));
  v_ids := pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_done'), pg_temp._t31_map(v_e[1], 1, v_j));
  perform pg_temp._t31_watch(pg_temp._t31_sc(v_corpos_watch, 'watch_resposta_do_lead_avisada'), v_ids[1]);
  -- L02 (A): curtida concluida; comentario publicado; resposta registrada, aviso PENDENTE
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'like_done'), pg_temp._t31_map(v_e[2], 2, v_j));
  v_ids := pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_done'), pg_temp._t31_map(v_e[2], 2, v_j));
  perform pg_temp._t31_watch(pg_temp._t31_sc(v_corpos_watch, 'watch_resposta_do_lead_avisada'), v_ids[1], 1);
  -- L03 (B): comentario publicado que SUMIU do ar (a acao watch gravou comment_gone)
  v_ids := pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_done'), pg_temp._t31_map(v_e[3], 3, v_j));
  perform pg_temp._t31_watch(pg_temp._t31_sc(v_corpos_watch, 'watch_comentario_sumido'), v_ids[1]);
  -- L04 (B): comentario publicado, sem resposta (acompanhamento em andamento)
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_pre_conferencia_achou'), pg_temp._t31_map(v_e[4], 4, v_j));
  -- L05 (A): comentario incerto, com duas buscas do reconcile que nao acharam
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_reconcile_quatro_buscas_e_failed'),
            pg_temp._t31_map(v_e[5], 5, v_j), 4);
  -- L06 (A): juiz reprova um post, o outro fica pronto
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_prepare_juiz_reprova_e_tenta_o_proximo'), pg_temp._t31_map(v_e[6], 6, v_j));
  -- L07 (A): tres descartes duros na triagem e o passo pulado (pela maquina de estados)
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_prepare_tres_descartes_e_pula'), pg_temp._t31_map(v_e[7], 7, v_j));
  perform pg_temp._t31_call(v_e[7]);
  -- L08 (A): comentario na fila que falhou por post fora da data (noop)
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_fora_da_data'), pg_temp._t31_map(v_e[8], 8, v_j));
  -- L09 (A): curtida adiada por conta indisponivel -> trava do dia da curtida na conta A
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'like_conta_indisponivel'), pg_temp._t31_map(v_e[9], 9, v_j));
  -- L10 (B): comentario pulado sem idioma, e o passo pulado
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_prepare_sem_idioma'), pg_temp._t31_map(v_e[10], 10, v_j));
  perform pg_temp._t31_call(v_e[10]);
  -- L11 (A): opt-out na visita (a maquina pula sem linha no registro)
  update public.ob_leads set do_not_contact = true where id = v_l[11];
  perform pg_temp._t31_call(v_e[11]);
  -- L12 (A): visita com perfil inexistente, e o passo pulado
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'visit_perfil_inexistente'), pg_temp._t31_map(v_e[12], 12, v_j));
  perform pg_temp._t31_call(v_e[12]);
  -- L13 (B): curtida com descarte na triagem do v1 e outra pronta
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'like_prepare_descarte_e_ready'), pg_temp._t31_map(v_e[13], 13, v_j));
  -- L14 (B): comentario reivindicado pela edge e sem resposta dela (em voo)
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_done'), pg_temp._t31_map(v_e[14], 14, v_j), 1);
  -- L15 (A): comentario DEVOLVIDO A FILA pela conta depois de reivindicado (429). O POST pode ter
  -- saido num 4xx de type desconhecido, e a linha pode ficar parada: review M1.
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_limite_429'), pg_temp._t31_map(v_e[15], 15, v_j));
  -- L16 (B): comentario publicado, resposta registrada e aviso ABANDONADO pelo prazo. O produtor do
  -- reply_abandoned e o cron ob_li_comment_watch (#152), nao a edge; a suite 029 e quem o prova.
  v_ids := pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_done'), pg_temp._t31_map(v_e[16], 16, v_j));
  perform pg_temp._t31_watch(pg_temp._t31_sc(v_corpos_watch, 'watch_resposta_do_lead_avisada'), v_ids[1], 1);
  perform public.ob_li_record_engagement(v_ids[1], 'reply_abandoned', jsonb_build_object('motivo', 'prazo'));

  -- a conta da matricula de L01 muda DEPOIS do comentario (#102)
  update public.ob_enrollments set assigned_linkedin_account = c_b where id = v_e[1];

  -- a unica escrita por fora: uso da visita na conta B no dia UTC, que NAO e o dia da conta
  insert into public.li_sender_engagement_usage (unipile_account_id, usage_date, action, reserved_count, last_reserved_at)
  values (c_b, (now() at time zone 'UTC')::date, 'visit', 7, now() - interval '2 days');

  v_st  := public.ob_li_engagement_status(v_camp);
  v_st1 := public.ob_li_engagement_status(v_camp, v_l[1]);
  v_st7 := public.ob_li_engagement_status(v_camp, v_l[7]);

  -- ##################################### A) precondicao e recusa ###########
  -- 23 linhas: L01 2, L02 2, L03..L05 1 cada, L06 2, L07 4, L08..L10 1 cada, L11 1 (o opt-out da
  -- maquina de estados grava o passo pulado, familia opt_out), L12 1, L13 2, L14..L16 1 cada
  insert into _t31_res values ('01 precondicao: o dia da conta difere do dia UTC, 16 matriculas e as 23 linhas do cenario escritas',
    (now() at time zone v_tz)::date <> (now() at time zone 'UTC')::date
    and (select count(*) from public.ob_enrollments where campaign_id = v_camp) = 16
    and (select count(*) from public.ob_li_engagements where campaign_id = v_camp) = 23,
    format('tz=%s dia_conta=%s dia_utc=%s linhas=%s', v_tz, (now() at time zone v_tz)::date, (now() at time zone 'UTC')::date,
           (select count(*) from public.ob_li_engagements where campaign_id = v_camp)));

  v_txt := pg_temp._t31_erro('select public.ob_li_engagement_status(''00000000-0000-4000-8000-00000000f031''::uuid)');
  insert into _t31_res values ('02 campanha inexistente levanta 22023 com a mensagem da funcao',
    v_txt like '22023 :: ob_li_engagement_status: campanha inexistente:%', v_txt);

  -- ############################ B) chaves do contrato no RETORNO (#107) #######
  insert into _t31_res values ('03 chaves de topo: exatamente as do contrato (#158)',
    pg_temp._t31_k(v_st) = 'campaign_id,campanha,comentarios_publicados,cotas,descartes_por_familia,falhas_por_motivo,filtro_lead_id,gerado_em,metricas,ok,pode_ter_sido_publicado,pulados_por_motivo,respostas,resumo_ativacao,status_campanha,volume',
    pg_temp._t31_k(v_st));

  v_txt := 'concluidos,descartados,em_voo,falhas,incertos,leads_alcancados,na_fila,passos_pulados,prontos,pulados_no_registro';
  insert into _t31_res values ('04 volume: visita, curtida e comentario, cada um com as dez contagens',
    pg_temp._t31_k(v_st->'volume') = 'comentario,curtida,visita'
    and pg_temp._t31_k(v_st->'volume'->'visita') = v_txt
    and pg_temp._t31_k(v_st->'volume'->'curtida') = v_txt
    and pg_temp._t31_k(v_st->'volume'->'comentario') = v_txt,
    pg_temp._t31_k(v_st->'volume') || ' / ' || pg_temp._t31_k(v_st->'volume'->'comentario'));

  insert into _t31_res values ('05 itens da lista de remocao e de pode_ter_sido_publicado',
    pg_temp._t31_ka(v_st->'comentarios_publicados',
      'comentado_em,comment_id,conta,conta_nome,empresa,engagement_id,idioma,lead_id,lead_nome,lead_respondeu_em,linkedin_url,origem,post_id,post_url,sumiu_em,texto') = 'ok'
    and pg_temp._t31_ka(v_st->'pode_ter_sido_publicado',
      'buscas,conta,conta_nome,desde,empresa,engagement_id,idioma,lead_id,lead_nome,linkedin_url,motivo,post_id,post_url,situacao,texto') = 'ok',
    pg_temp._t31_ka(v_st->'comentarios_publicados', '') || ' || ' || pg_temp._t31_ka(v_st->'pode_ter_sido_publicado', ''));

  insert into _t31_res values ('06 itens de pulados_por_motivo, descartes_por_familia (e motivos) e falhas_por_motivo',
    pg_temp._t31_ka(v_st->'pulados_por_motivo', 'acao,motivo,total') = 'ok'
    and pg_temp._t31_ka(v_st->'descartes_por_familia', 'familia,motivos,total') = 'ok'
    and pg_temp._t31_ka(v_st->'descartes_por_familia'->0->'motivos', 'acao,motivo,total') = 'ok'
    and pg_temp._t31_ka(v_st->'descartes_por_familia'->1->'motivos', 'acao,motivo,total') = 'ok'
    and pg_temp._t31_ka(v_st->'falhas_por_motivo', 'acao,motivo,sem_efeito,total') = 'ok',
    pg_temp._t31_ka(v_st->'descartes_por_familia', ''));

  insert into _t31_res values ('07 respostas e respostas.lista[] (sem texto de resposta)',
    pg_temp._t31_k(v_st->'respostas') = 'avisos_abandonados,avisos_pendentes,em_acompanhamento,leads,lista,total'
    and pg_temp._t31_ka(v_st->'respostas'->'lista',
      'avisado_em,aviso_abandonado,comentado_em,conta,conta_nome,empresa,engagement_id,lead_id,lead_nome,post_url,respondeu_em') = 'ok',
    pg_temp._t31_k(v_st->'respostas') || ' / ' || pg_temp._t31_ka(v_st->'respostas'->'lista', ''));

  insert into _t31_res values ('08 cotas[] e as tres acoes de cada conta',
    pg_temp._t31_ka(v_st->'cotas',
      'ativa,comentario,conta,conta_nome,curtida,dia_da_conta,fuso,janela_aberta_agora,mercado,sem_leitura_agora,visita') = 'ok'
    and (select bool_and(pg_temp._t31_k(c->'visita') = 'concluidos_hoje,restante,teto,usado'
                     and pg_temp._t31_k(c->'curtida') = 'concluidos_hoje,restante,teto,usado'
                     and pg_temp._t31_k(c->'comentario') = 'concluidos_hoje,restante,teto,usado')
           from jsonb_array_elements(v_st->'cotas') c),
    pg_temp._t31_ka(v_st->'cotas', ''));

  insert into _t31_res values ('09 metricas (duas, com a formula em contagens) e resumo_ativacao com passos[]',
    pg_temp._t31_k(v_st->'metricas') = 'aproveitamento_da_triagem,taxa_de_resposta'
    and pg_temp._t31_k(v_st->'metricas'->'taxa_de_resposta') = 'leads_com_resposta,leads_comentados,pct'
    and pg_temp._t31_k(v_st->'metricas'->'aproveitamento_da_triagem') = 'aprovados_na_triagem,com_texto_aprovado,pct,posts_analisados,reprovados_na_triagem,reprovados_na_triagem_de_comentario,reprovados_na_triagem_do_v1'
    and pg_temp._t31_k(v_st->'resumo_ativacao') = 'campanha_pausada,chave_ligada,comentarios_sem_idioma,idiomas_dos_comentarios,leads_carregados,passos,passos_de_comentario,passos_nao_implementados,tem_passo_novo'
    and pg_temp._t31_ka(v_st->'resumo_ativacao'->'passos', 'acao,ativo,idioma,ordem,orientacao_de_tom,reacao,sequencia,step_id,tipo') = 'ok',
    pg_temp._t31_k(v_st->'resumo_ativacao'));

  -- ############################################# C) volume com numeros conhecidos
  insert into _t31_res values ('10 volume.visita: 1 concluida, 2 puladas no registro e 2 passos pulados (opt-out e perfil)',
    v_st->'volume'->'visita' = '{"concluidos":1,"leads_alcancados":1,"prontos":0,"na_fila":0,"em_voo":0,"incertos":0,"falhas":0,"descartados":0,"pulados_no_registro":2,"passos_pulados":2}'::jsonb,
    (v_st->'volume'->'visita')::text);

  insert into _t31_res values ('11 volume.curtida: 1 concluida, 1 na fila (adiada), 1 pronta, 1 descartada',
    v_st->'volume'->'curtida' = '{"concluidos":1,"leads_alcancados":1,"prontos":1,"na_fila":1,"em_voo":0,"incertos":0,"falhas":0,"descartados":1,"pulados_no_registro":0,"passos_pulados":0}'::jsonb,
    (v_st->'volume'->'curtida')::text);

  insert into _t31_res values ('12 volume.comentario: 5 publicados em 5 leads, 1 pronto, 1 em voo, 1 incerto, 1 devolvido a fila, 1 falha, 4 descartes, 2 pulados',
    v_st->'volume'->'comentario' = '{"concluidos":5,"leads_alcancados":5,"prontos":1,"na_fila":1,"em_voo":1,"incertos":1,"falhas":1,"descartados":4,"pulados_no_registro":2,"passos_pulados":2}'::jsonb,
    (v_st->'volume'->'comentario')::text);

  -- ############################################ D) lista de remocao (RF-41) ####
  select count(*) into v_n from (
    (select (x->>'engagement_id')::uuid, x->>'texto', x->>'conta', x->>'post_url', x->>'post_id', x->>'comment_id',
            (x->>'comentado_em')::timestamptz, x->>'lead_id'
       from jsonb_array_elements(v_st->'comentarios_publicados') x
     except all
     select g.id, g.comment_text, g.unipile_account_id, g.post_url, g.post_id, g.comment_id, g.done_at, g.lead_id::text
       from public.ob_li_engagements g
      where g.campaign_id = v_camp and g.action = 'comment' and g.status = 'done')
    union all
    (select g.id, g.comment_text, g.unipile_account_id, g.post_url, g.post_id, g.comment_id, g.done_at, g.lead_id::text
       from public.ob_li_engagements g
      where g.campaign_id = v_camp and g.action = 'comment' and g.status = 'done'
     except all
     select (x->>'engagement_id')::uuid, x->>'texto', x->>'conta', x->>'post_url', x->>'post_id', x->>'comment_id',
            (x->>'comentado_em')::timestamptz, x->>'lead_id'
       from jsonb_array_elements(v_st->'comentarios_publicados') x)) d;
  insert into _t31_res values ('13 a lista de remocao bate linha a linha com os comentarios done do registro (5 itens, nenhum a mais ou a menos)',
    v_n = 0 and jsonb_array_length(v_st->'comentarios_publicados') = 5,
    format('diferencas=%s itens=%s', v_n, jsonb_array_length(v_st->'comentarios_publicados')));

  select x into v_x from jsonb_array_elements(v_st->'comentarios_publicados') x where x->>'lead_id' = v_l[1]::text;
  insert into _t31_res values ('14 #102: depois de trocar a conta da matricula de L01 para B, a lista diz que QUEM COMENTOU foi a conta A',
    v_x->>'conta' = c_a and v_x->>'conta_nome' = '_t31 Conta A'
    and (select assigned_linkedin_account from public.ob_enrollments where id = v_e[1]) = c_b,
    coalesce(v_x::text, '(L01 fora da lista)'));

  insert into _t31_res values ('15 o item traz lead, empresa, perfil, texto exato, idioma, comment_id, post e data; resposta registrada e nada sumido',
    v_x->>'lead_nome' = '_t31 L001' and v_x->>'empresa' = '_T31 Corp L001'
    and v_x->>'linkedin_url' = 'https://www.linkedin.com/in/t31-l001'
    and v_x->>'texto' = (select comment_text from public.ob_li_engagements where lead_id = v_l[1] and action = 'comment')
    and v_x->>'idioma' = 'pt-BR' and v_x->>'comment_id' is not null
    and v_x->>'post_url' like 'https://%' and v_x->>'comentado_em' is not null
    and v_x->>'lead_respondeu_em' is not null and jsonb_typeof(v_x->'sumiu_em') = 'null',
    coalesce(v_x::text, '(sem item)'));

  -- ###################################### E) incerto a parte, pulos e descartes
  insert into _t31_res values ('16 pode_ter_sido_publicado: L05 incerto (com 2 buscas), L14 em voo e L15 devolvida pela conta, com o texto, e nenhum dos tres na lista de publicados',
    jsonb_array_length(v_st->'pode_ter_sido_publicado') = 3
    and exists (select 1 from jsonb_array_elements(v_st->'pode_ter_sido_publicado') x
                 where x->>'lead_id' = v_l[5]::text and x->>'situacao' = 'incerto' and x->>'texto' is not null
                   and x->>'desde' is not null and x->>'conta' = c_a and (x->>'buscas')::int = 2)
    and exists (select 1 from jsonb_array_elements(v_st->'pode_ter_sido_publicado') x
                 where x->>'lead_id' = v_l[14]::text and x->>'situacao' = 'em_voo' and x->>'texto' is not null
                   and x->>'conta_nome' = '_t31 Conta B')
    -- review M1: a linha devolvida a fila DEPOIS de reivindicada aparece, com o motivo
    and exists (select 1 from jsonb_array_elements(v_st->'pode_ter_sido_publicado') x
                 where x->>'lead_id' = v_l[15]::text and x->>'situacao' = 'devolvida_pela_conta'
                   and x->>'motivo' = 'li_engage:limite_429' and x->>'texto' is not null and x->>'desde' is not null)
    and not exists (select 1 from jsonb_array_elements(v_st->'comentarios_publicados') x
                     where x->>'lead_id' in (v_l[5]::text, v_l[14]::text, v_l[15]::text)),
    (v_st->'pode_ter_sido_publicado')::text);

  insert into _t31_res values ('17 pulados_por_motivo: os quatro pulos que a ob_li_engage_step gravou, por acao e motivo',
    v_st->'pulados_por_motivo' = '[{"acao":"comentario","motivo":"li_engage:sem_idioma","total":1},{"acao":"comentario","motivo":"li_engage:sem_post_elegivel","total":1},{"acao":"visita","motivo":"li_engage:opt_out","total":1},{"acao":"visita","motivo":"li_engage:perfil_nao_encontrado","total":1}]'::jsonb,
    (v_st->'pulados_por_motivo')::text);

  insert into _t31_res values ('18 descartes_por_familia (RF-35): tema_sensivel 4 (3 de comentario, 1 de curtida) e validacao 1 (juiz)',
    v_st->'descartes_por_familia' = '[{"familia":"tema_sensivel","total":4,"motivos":[{"acao":"comentario","motivo":"li_engage:triagem_comentario:duro","total":3},{"acao":"curtida","motivo":"li_engage:triagem_curtida","total":1}]},{"familia":"validacao","total":1,"motivos":[{"acao":"comentario","motivo":"li_engage:juiz","total":1}]}]'::jsonb,
    (v_st->'descartes_por_familia')::text);

  insert into _t31_res values ('19 falhas_por_motivo: a falha de post fora da data, contada como sem efeito',
    v_st->'falhas_por_motivo' = '[{"acao":"comentario","motivo":"li_engage:post_fora_da_data","total":1,"sem_efeito":1}]'::jsonb,
    (v_st->'falhas_por_motivo')::text);

  -- ###################################################### F) respostas
  -- BUG-03 (25/09): `em_acompanhamento` e ZERO aqui, e isso e o conserto, nao uma perda.
  -- A unica linha que estava em acompanhamento neste cenario era a do L04 — que e a linha da
  -- PRE-CONFERENCIA (`comment_pre_conferencia_achou`), ou seja, um comentario que a conta ja
  -- tinha no post e que esta campanha NAO publicou. O comentario do L04 no preparo sempre disse
  -- "comentario publicado", e nunca foi: a fixture ja estava mal rotulada antes desta correcao.
  -- Desde a v5 do escritor, `done` com `payload.achado_por` nao agenda nada.
  -- A asercao 38 prova que o agregado SABE contar quando ha um comentario de verdade em
  -- acompanhamento — sem ela, este zero passaria por qualquer bug que zerasse o campo.
  insert into _t31_res values ('20 respostas: 3 respostas de 3 leads, 1 aviso pendente, 1 abandonado, e NENHUM em acompanhamento (a unica linha agendavel era a herdada, BUG-03)',
    (v_st->'respostas') - 'lista' = '{"total":3,"leads":3,"avisos_pendentes":1,"avisos_abandonados":1,"em_acompanhamento":0}'::jsonb,
    ((v_st->'respostas') - 'lista')::text);

  insert into _t31_res values ('21 respostas.lista: L01 avisado e L02 pendente, com post, conta que comentou e horarios',
    jsonb_array_length(v_st->'respostas'->'lista') = 3
    and exists (select 1 from jsonb_array_elements(v_st->'respostas'->'lista') x
                 where x->>'lead_id' = v_l[1]::text and x->>'avisado_em' is not null and x->>'conta' = c_a
                   and x->>'respondeu_em' is not null and x->>'post_url' is not null)
    and exists (select 1 from jsonb_array_elements(v_st->'respostas'->'lista') x
                 where x->>'lead_id' = v_l[2]::text and jsonb_typeof(x->'avisado_em') = 'null'
                   and jsonb_typeof(x->'aviso_abandonado') = 'null'),
    (v_st->'respostas'->'lista')::text);

  -- ################################################ G) cotas no dia da conta
  select c into v_x from jsonb_array_elements(v_st->'cotas') c where c->>'conta' = c_a;
  -- As duas travas do dia (#136) aparecem como `usado` no teto, e e por isso que `usado` nao e
  -- "quanto ja saiu": a curtida travou pela conta indisponivel (L09) e o comentario, pelo 429 (L15).
  insert into _t31_res values ('22 cota da conta A no dia DA CONTA: visita 1/30; curtida travada 15/15 pela conta indisponivel; comentario travado 8/8 pelo 429, com 2 concluidos',
    v_x->>'dia_da_conta' = ((now() at time zone v_tz)::date)::text and v_x->>'fuso' = v_tz and v_x->>'mercado' = c_mkt
    and (v_x->'ativa')::boolean
    and v_x->'visita'     = '{"teto":30,"usado":1,"concluidos_hoje":1,"restante":29}'::jsonb
    and v_x->'curtida'    = '{"teto":15,"usado":15,"concluidos_hoje":1,"restante":0}'::jsonb
    and v_x->'comentario' = '{"teto":8,"usado":8,"concluidos_hoje":2,"restante":0}'::jsonb
    and (v_x->'janela_aberta_agora')::boolean = coalesce(public.ob_li_in_window(c_a), false),
    coalesce(v_x::text, '(sem conta A)'));

  select c into v_x from jsonb_array_elements(v_st->'cotas') c where c->>'conta' = c_b;
  insert into _t31_res values ('23 conta B: o uso gravado no dia UTC (7 visitas) NAO conta, porque nao e o dia da conta; comentario 4/8 (3 concluidos e 1 em voo)',
    v_x->'visita'     = '{"teto":30,"usado":0,"concluidos_hoje":0,"restante":30}'::jsonb
    and v_x->'curtida'    = '{"teto":15,"usado":0,"concluidos_hoje":0,"restante":15}'::jsonb
    and v_x->'comentario' = '{"teto":8,"usado":4,"concluidos_hoje":3,"restante":4}'::jsonb,
    coalesce(v_x::text, '(sem conta B)'));

  -- A bandeira do balde e a formula da reserva (review m3), e nao `read_tokens is null`: a conta C
  -- tem saldo NULO e uma hora de recarga, e a reserva passaria nela se estivesse ativa.
  insert into _t31_res values ('24 contas da campanha em ordem de nome: A, B e C (remetente inativa, sem atividade, zerada); A le, B nao le (sem saldo e sem recarga) e C le (so pela recarga)',
    (select string_agg(c->>'conta', ',' order by o) from jsonb_array_elements(v_st->'cotas') with ordinality t(c, o)) = c_a || ',' || c_b || ',' || c_c
    and (select not (c->'ativa')::boolean
                and c->'comentario' = '{"teto":8,"usado":0,"concluidos_hoje":0,"restante":8}'::jsonb
           from jsonb_array_elements(v_st->'cotas') c where c->>'conta' = c_c)
    and (select not (c->'sem_leitura_agora')::boolean from jsonb_array_elements(v_st->'cotas') c where c->>'conta' = c_a)
    and (select (c->'sem_leitura_agora')::boolean from jsonb_array_elements(v_st->'cotas') c where c->>'conta' = c_b)
    and (select not (c->'sem_leitura_agora')::boolean from jsonb_array_elements(v_st->'cotas') c where c->>'conta' = c_c)
    and public.ob_li_reserve_read(c_b) = 'interval',
    (select string_agg(c->>'conta' || '=' || (c->>'sem_leitura_agora'), ',') from jsonb_array_elements(v_st->'cotas') c));

  -- ############################################ H) metricas com numeros conhecidos
  -- BUG-01 (25/09): sao 5 linhas `done` de comentario, mas o L04 e a da PRE-CONFERENCIA — a
  -- conta ja tinha aquele comentario no post e esta campanha nao publicou nada. Contar o L04
  -- inflaria o denominador da meta principal do PRD (">= 8% dos leads comentados respondem") e
  -- faria a taxa parecer PIOR do que e. Denominador certo: 4. (Era 3/5 = 60.0 ate a correcao.)
  insert into _t31_res values ('25 taxa de resposta = 3/4 = 75.0 — o comentario da pre-conferencia fica FORA do denominador (BUG-01)',
    v_st->'metricas'->'taxa_de_resposta' = '{"leads_comentados":4,"leads_com_resposta":3,"pct":75.0}'::jsonb,
    (v_st->'metricas'->'taxa_de_resposta')::text);

  -- 14 posts com linha de comentario: L01..L05, L08, L14, L15, L16 (1 cada), L06 (2), L07 (3).
  -- Reprovados na triagem: os 3 de L07, os tres na triagem DE COMENTARIO (nenhum na do v1 — review
  -- m1). O post do juiz (L06) passou na triagem. As duas curtidas de L13 (uma reprovada na triagem
  -- do v1) ficam FORA: a metrica e so de comentario. Com texto: 10.
  insert into _t31_res values ('26 aproveitamento da triagem = aprovados / analisados pela IA = 11/14 = 78.6 (reprovados 3, todos na triagem de comentario; com texto 10; curtida fora)',
    v_st->'metricas'->'aproveitamento_da_triagem' = '{"posts_analisados":14,"aprovados_na_triagem":11,"reprovados_na_triagem":3,"reprovados_na_triagem_do_v1":0,"reprovados_na_triagem_de_comentario":3,"com_texto_aprovado":10,"pct":78.6}'::jsonb,
    (v_st->'metricas'->'aproveitamento_da_triagem')::text);

  -- ####################################################### I) filtro por lead
  insert into _t31_res values ('27 filtro por L01: 1 visita, 1 comentario na lista, 1 resposta, taxa 100.0 e aproveitamento 1/1',
    v_st1->>'filtro_lead_id' = v_l[1]::text
    and (v_st1->'volume'->'visita'->>'concluidos')::int = 1
    and (v_st1->'volume'->'curtida'->>'concluidos')::int = 0
    and (v_st1->'volume'->'comentario'->>'concluidos')::int = 1
    and jsonb_array_length(v_st1->'comentarios_publicados') = 1
    and v_st1->'comentarios_publicados'->0->>'lead_id' = v_l[1]::text
    and jsonb_array_length(v_st1->'pode_ter_sido_publicado') = 0
    and v_st1->'pulados_por_motivo' = '[]'::jsonb and v_st1->'descartes_por_familia' = '[]'::jsonb
    and (v_st1->'respostas'->>'total')::int = 1 and (v_st1->'respostas'->>'avisos_pendentes')::int = 0
    and v_st1->'metricas'->'taxa_de_resposta' = '{"leads_comentados":1,"leads_com_resposta":1,"pct":100.0}'::jsonb
    and v_st1->'metricas'->'aproveitamento_da_triagem' = '{"posts_analisados":1,"aprovados_na_triagem":1,"reprovados_na_triagem":0,"reprovados_na_triagem_do_v1":0,"reprovados_na_triagem_de_comentario":0,"com_texto_aprovado":1,"pct":100.0}'::jsonb,
    (v_st1 - 'cotas' - 'resumo_ativacao')::text);

  insert into _t31_res values ('28 filtro por L07: 3 descartes, 1 pulo, aproveitamento 0.0, taxa nula; cotas e resumo sao os da campanha',
    v_st7->'descartes_por_familia' = '[{"familia":"tema_sensivel","total":3,"motivos":[{"acao":"comentario","motivo":"li_engage:triagem_comentario:duro","total":3}]}]'::jsonb
    and v_st7->'pulados_por_motivo' = '[{"acao":"comentario","motivo":"li_engage:sem_post_elegivel","total":1}]'::jsonb
    and v_st7->'metricas' = '{"taxa_de_resposta":{"leads_comentados":0,"leads_com_resposta":0,"pct":null},"aproveitamento_da_triagem":{"posts_analisados":3,"aprovados_na_triagem":0,"reprovados_na_triagem":3,"reprovados_na_triagem_do_v1":0,"reprovados_na_triagem_de_comentario":3,"com_texto_aprovado":0,"pct":0.0}}'::jsonb
    and v_st7->'cotas' = v_st->'cotas' and v_st7->'resumo_ativacao' = v_st->'resumo_ativacao',
    (v_st7->'metricas')::text);

  -- ####################################################### J) resumo de ativacao
  insert into _t31_res values ('29 resumo_ativacao: pausada, chave ligada, 16 leads, passo novo, 3 comentarios (1 sem idioma, inativo), 1 nao implementado, idiomas [pt-BR]',
    (v_st->'resumo_ativacao') - 'passos' = '{"campanha_pausada":true,"chave_ligada":true,"leads_carregados":16,"tem_passo_novo":true,"passos_de_comentario":3,"comentarios_sem_idioma":1,"passos_nao_implementados":1,"idiomas_dos_comentarios":["pt-BR"]}'::jsonb,
    ((v_st->'resumo_ativacao') - 'passos')::text);

  insert into _t31_res values ('30 resumo_ativacao.passos: ordem, acao, idioma e tom do comentario, reacao da curtida, reply nao implementado e o inativo marcado',
    (select jsonb_agg(jsonb_build_object('o', p->'ordem', 'a', p->'acao', 'i', p->'idioma', 't', p->'orientacao_de_tom',
                                         'r', p->'reacao', 'v', p->'ativo', 's', p->'sequencia') order by n)
       from jsonb_array_elements(v_st->'resumo_ativacao'->'passos') with ordinality t(p, n))
    = '[{"o":1,"a":"visita","i":null,"t":null,"r":null,"v":true,"s":"A"},{"o":2,"a":"curtida","i":null,"t":null,"r":"linkedin_celebrate","v":true,"s":"A"},{"o":3,"a":"comentario","i":"pt-BR","t":"leve e direto","r":null,"v":true,"s":"A"},{"o":4,"a":"comentario","i":"pt-BR","t":null,"r":null,"v":true,"s":"A"},{"o":5,"a":"responder_comentario","i":null,"t":null,"r":null,"v":true,"s":"A"},{"o":6,"a":"comentario","i":null,"t":null,"r":null,"v":false,"s":"A"}]'::jsonb
    and v_st->'resumo_ativacao'->'passos'->2->>'step_id' = v_s_com::text,
    (v_st->'resumo_ativacao'->'passos')::text);

  -- ####################################### K) campanha sem passo novo e lista completa
  insert into public.ob_campaigns (name, status) values ('_t31 sem passo novo', 'paused') returning id into v_camp2;
  insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_camp2, '_t31 seq2', 'A', true) returning id into v_seq2;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_seq2, 1, 'email', '{}'::jsonb);
  perform pg_temp._t31_nova(900, v_camp2, v_seq2, null, null);
  v_txt := pg_temp._t31_erro(format('select public.ob_li_engagement_status(%L::uuid)', v_camp2));
  v_st2 := public.ob_li_engagement_status(v_camp2);
  insert into _t31_res values ('31 campanha sem passo novo: sem erro, contagens zero, listas vazias, pct nulos e resumo sem passo',
    v_txt = 'SEM_ERRO'
    and (select bool_and(value::int = 0) from jsonb_each_text(v_st2->'volume'->'visita'))
    and (select bool_and(value::int = 0) from jsonb_each_text(v_st2->'volume'->'curtida'))
    and (select bool_and(value::int = 0) from jsonb_each_text(v_st2->'volume'->'comentario'))
    and v_st2->'comentarios_publicados' = '[]'::jsonb and v_st2->'pode_ter_sido_publicado' = '[]'::jsonb
    and v_st2->'pulados_por_motivo' = '[]'::jsonb and v_st2->'descartes_por_familia' = '[]'::jsonb
    and v_st2->'falhas_por_motivo' = '[]'::jsonb and v_st2->'cotas' = '[]'::jsonb
    and v_st2->'respostas' = '{"total":0,"leads":0,"avisos_pendentes":0,"avisos_abandonados":0,"em_acompanhamento":0,"lista":[]}'::jsonb
    and v_st2->'metricas' = '{"taxa_de_resposta":{"leads_comentados":0,"leads_com_resposta":0,"pct":null},"aproveitamento_da_triagem":{"posts_analisados":0,"aprovados_na_triagem":0,"reprovados_na_triagem":0,"reprovados_na_triagem_do_v1":0,"reprovados_na_triagem_de_comentario":0,"com_texto_aprovado":0,"pct":null}}'::jsonb
    and v_st2->'resumo_ativacao' = '{"campanha_pausada":true,"chave_ligada":false,"leads_carregados":1,"tem_passo_novo":false,"passos_de_comentario":0,"comentarios_sem_idioma":0,"passos_nao_implementados":0,"idiomas_dos_comentarios":[],"passos":[]}'::jsonb,
    v_txt || ' ' || (v_st2 - 'gerado_em')::text);

  -- #73: 60 comentarios publicados numa campanha, 60 itens na lista (nenhum limite escondido)
  insert into public.ob_campaigns (name, status) values ('_t31 lista longa', 'paused') returning id into v_camp3;
  insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_camp3, '_t31 seq3', 'A', true) returning id into v_seq3;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq3, 1, 'linkedin_comment_post', '{"language":"en-US"}'::jsonb) returning id into v_s3_com;
  for v_i in 101..160 loop
    v_enr := pg_temp._t31_nova(v_i, v_camp3, v_seq3, v_s3_com, c_d);
    perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_done'),
              pg_temp._t31_map(v_enr, v_i, jsonb_build_object('00000000-0000-4000-8000-0000000a2403', v_s3_com)));
  end loop;
  v_st3 := public.ob_li_engagement_status(v_camp3);
  insert into _t31_res values ('32 lista completa por padrao (#73): 60 comentarios publicados, 60 itens distintos, todos da conta D',
    jsonb_array_length(v_st3->'comentarios_publicados') = 60
    and (select count(distinct x->>'engagement_id') from jsonb_array_elements(v_st3->'comentarios_publicados') x) = 60
    and (select bool_and(x->>'conta_nome' = '_t31 Conta D') from jsonb_array_elements(v_st3->'comentarios_publicados') x)
    and (v_st3->'volume'->'comentario'->>'concluidos')::int = 60,
    jsonb_array_length(v_st3->'comentarios_publicados')::text);

  -- ################################################ L) catalogo e arquivo = banco
  select count(*) into v_n
    from pg_proc p
   where p.oid = to_regprocedure('public.ob_li_engagement_status(uuid, uuid)')
     and p.prosecdef and p.provolatile = 's'
     and p.proconfig = array['search_path=public, pg_temp']
     and pg_get_function_result(p.oid) = 'jsonb'
     and not has_function_privilege('anon', p.oid, 'execute')
     and not has_function_privilege('authenticated', p.oid, 'execute')
     and not has_function_privilege('public', p.oid, 'execute')
     and has_function_privilege('service_role', p.oid, 'execute');
  insert into _t31_res values ('33 blindagem (#10, #117): security definer, stable (nao escreve), search_path fixo, EXECUTE so para service_role',
    v_n = 1, v_n::text);

  select md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')))
    into v_txt from pg_proc p where p.oid = to_regprocedure('public.ob_li_engagement_status(uuid, uuid)');
  insert into _t31_res values ('34 arquivo = banco: corpo normalizado igual ao do 038 (#111)', v_txt = c_md5, v_txt);

  -- ################################ M) as tres lacunas do review (m8) e o M1 ################
  select x into v_x from jsonb_array_elements(v_st->'comentarios_publicados') x where x->>'lead_id' = v_l[3]::text;
  insert into _t31_res values ('35 comentario que SUMIU do ar continua na lista de remocao, com sumiu_em e sem acompanhamento',
    v_x is not null and v_x->>'sumiu_em' is not null and jsonb_typeof(v_x->'sumiu_em') = 'string'
    and (select comment_gone_at is not null and next_watch_at is null
           from public.ob_li_engagements where lead_id = v_l[3] and action = 'comment'),
    coalesce(v_x::text, '(L03 fora da lista)'));

  insert into _t31_res values ('36 aviso ABANDONADO pelo prazo sai de avisos_pendentes, entra em avisos_abandonados e aparece na lista com o motivo',
    (select (x->>'aviso_abandonado') = 'prazo' and jsonb_typeof(x->'avisado_em') = 'null'
       from jsonb_array_elements(v_st->'respostas'->'lista') x where x->>'lead_id' = v_l[16]::text)
    and (v_st->'respostas'->>'avisos_abandonados')::int = 1
    and (v_st->'respostas'->>'avisos_pendentes')::int = 1
    and (select count(*) from jsonb_array_elements(v_st->'respostas'->'lista') x
          where jsonb_typeof(x->'avisado_em') = 'null') = 2,
    (v_st->'respostas'->'lista')::text);

  -- A linha devolvida (M1) conta no registro do dia (5 linhas de comentario da conta A que ja
  -- passaram do ponto da reserva) e aparece na lista irma. A `usado` do status mostra 8 porque o
  -- 429 travou a cota do dia; o que prova "a linha conta" e o registro, nao o teto travado.
  insert into _t31_res values ('37 review M1: a linha devolvida a fila conta no registro do dia da conta e aparece na lista irma, e a que falhou ANTES do provedor (L08, post fora da data) fica fora das duas',
    (select count(*) from public.ob_li_engagements g
      where g.unipile_account_id = c_a and g.action = 'comment'
        and g.status in ('queued', 'in_flight', 'done', 'uncertain', 'failed')) = 5
    and exists (select 1 from jsonb_array_elements(v_st->'pode_ter_sido_publicado') x where x->>'lead_id' = v_l[15]::text)
    and not exists (select 1 from jsonb_array_elements(v_st->'pode_ter_sido_publicado') x where x->>'lead_id' = v_l[8]::text)
    and not exists (select 1 from jsonb_array_elements(v_st->'comentarios_publicados') x where x->>'lead_id' = v_l[8]::text)
    and (select status = 'failed' and payload ? 'noop' and not (payload ? 'ultimo_adiamento')
           from public.ob_li_engagements where lead_id = v_l[8] and action = 'comment'),
    (select payload::text from public.ob_li_engagements where lead_id = v_l[8] and action = 'comment'));

  -- ############### N) BUG-01/02/03 do QA de 2026-09-25: a linha HERDADA ###############
  -- Esta asercao existe por dois motivos. (1) Provar, na mesma leitura, que a linha da
  -- pre-conferencia entra na lista de remocao (para apagar A MAO ela conta) mas NAO entra no
  -- denominador da taxa nem no acompanhamento. (2) Impedir que o `em_acompanhamento: 0` da
  -- asercao 20 vire uma asercao que nao pode falhar: aqui um comentario DE VERDADE e publicado
  -- agora, e o agregado tem de sair de 0 para 1. Sem isto, um bug que zerasse o campo passaria.
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_done'), pg_temp._t31_map(v_e[13], 13, v_j));
  v_j := public.ob_li_engagement_status(v_camp);

  insert into _t31_res values ('38 BUG-01/02/03: a linha da pre-conferencia fica na lista de remocao com origem=ja_estava_no_ar, mas FORA da taxa e FORA do acompanhamento — e um comentario publicado agora entra nos dois',
    -- a herdada: esta na lista, marcada, e sem agenda nenhuma
    (select x->>'origem' = 'ja_estava_no_ar' from jsonb_array_elements(v_j->'comentarios_publicados') x
      where x->>'lead_id' = v_l[4]::text)
    and (select next_watch_at is null and watch_until is null
           from public.ob_li_engagements where lead_id = v_l[4] and action = 'comment' and status = 'done')
    -- a publicada de verdade: marcada como da campanha e COM agenda
    and (select x->>'origem' = 'campanha' from jsonb_array_elements(v_j->'comentarios_publicados') x
          where x->>'lead_id' = v_l[13]::text)
    and (select next_watch_at is not null and watch_until is not null
           from public.ob_li_engagements where lead_id = v_l[13] and action = 'comment' and status = 'done')
    -- o agregado saiu de 0 para 1, e o denominador contou a nova e nao a herdada
    and (v_j->'respostas'->>'em_acompanhamento')::int = 1
    and (v_j->'metricas'->'taxa_de_resposta'->>'leads_comentados')::int = 5,
    format('herdada=%s publicada=%s acompanhamento=%s denominador=%s',
      (select x->>'origem' from jsonb_array_elements(v_j->'comentarios_publicados') x where x->>'lead_id' = v_l[4]::text),
      (select x->>'origem' from jsonb_array_elements(v_j->'comentarios_publicados') x where x->>'lead_id' = v_l[13]::text),
      v_j->'respostas'->>'em_acompanhamento',
      v_j->'metricas'->'taxa_de_resposta'->>'leads_comentados'));

  -- ######## O) C1 do review de 2026-10-01: `achado_por` TEM DOIS AUTORES ############
  -- A asercao 38 prova o caso da PRE-CONFERENCIA. Falta o outro valor da mesma chave, que e o
  -- OPOSTO dele: no `reconcile` o POST SAIU (a linha estava `uncertain`), e a pre-conferencia
  -- provada, antes do POST, ja havia dito que a conta nao tinha comentario naquele post - logo o
  -- que o reconcile acha e o NOSSO comentario, publicado por ESTA campanha. Enquanto os leitores
  -- testavam a PRESENCA de `achado_por`, essa linha saia da taxa pelos dois lados, aparecia na
  -- lista de remocao como "a campanha nao publicou nada" e nascia SEM a agenda do RF-39 - isto e,
  -- RF-39 e RF-40 deixavam de valer em silencio justo no comentario de envio incerto.
  -- O cenario e capturado da edge de producao (#77): `comment_reconcile_achou_o_nosso`, do teste
  -- 97 da suite Node, com o corpo real `{"achado_por":"reconcile","texto_divergente":false}`.
  -- ATENCAO ao 3o argumento: `v_j` deixou de ser o mapa de passos na asercao 38 (virou o
  -- status). O mapa tem de ser montado aqui, como a asercao 32 faz - e este cenario so cita o
  -- passo de comentario (`...a2403`). Passar o `v_j` de status deixa `step_id` nulo e o escritor
  -- recusa com 22023 "linha nova exige action, campaign_id, enrollment_id, step_id e lead_id".
  perform pg_temp._t31_replay(pg_temp._t31_sc(v_corpos, 'comment_reconcile_achou_o_nosso'),
                              pg_temp._t31_map(v_e[12], 12,
                                jsonb_build_object('00000000-0000-4000-8000-0000000a2403', v_s_com)));
  v_j := public.ob_li_engagement_status(v_camp);

  insert into _t31_res values ('39 C1: `achado_por` = reconcile e comentario que ESTA campanha publicou — origem=campanha, CONTA na taxa e GANHA agenda de 14 dias (so pre_conferencia e herdado)',
    -- o corpo veio da edge com o valor certo: a fixture prova o caso, nao um done qualquer
    (select payload->>'achado_por' = 'reconcile'
       from public.ob_li_engagements where lead_id = v_l[12] and action = 'comment' and status = 'done')
    -- na lista de remocao ela e da CAMPANHA (pela presenca, diria 'ja_estava_no_ar')
    and (select x->>'origem' = 'campanha' from jsonb_array_elements(v_j->'comentarios_publicados') x
          where x->>'lead_id' = v_l[12]::text)
    -- e tem agenda: RF-39 e RF-40 valem para ela (pela presenca, nasceria sem nenhuma)
    and (select next_watch_at is not null and watch_until is not null
           from public.ob_li_engagements where lead_id = v_l[12] and action = 'comment' and status = 'done')
    -- os dois agregados a contam: denominador 5 -> 6 e acompanhamento 1 -> 2
    and (v_j->'metricas'->'taxa_de_resposta'->>'leads_comentados')::int = 6
    and (v_j->'respostas'->>'em_acompanhamento')::int = 2
    -- e a herdada segue de fora dos dois, sem agenda: um valor nao contaminou o outro
    and (select x->>'origem' = 'ja_estava_no_ar' from jsonb_array_elements(v_j->'comentarios_publicados') x
          where x->>'lead_id' = v_l[4]::text)
    and (select next_watch_at is null from public.ob_li_engagements
          where lead_id = v_l[4] and action = 'comment' and status = 'done'),
    format('reconcile: achado_por=%s origem=%s agenda=%s | denominador=%s acompanhamento=%s | herdada=%s',
      (select payload->>'achado_por' from public.ob_li_engagements where lead_id = v_l[12] and action = 'comment' and status = 'done'),
      (select x->>'origem' from jsonb_array_elements(v_j->'comentarios_publicados') x where x->>'lead_id' = v_l[12]::text),
      (select next_watch_at is not null from public.ob_li_engagements where lead_id = v_l[12] and action = 'comment' and status = 'done'),
      v_j->'metricas'->'taxa_de_resposta'->>'leads_comentados',
      v_j->'respostas'->>'em_acompanhamento',
      (select x->>'origem' from jsonb_array_elements(v_j->'comentarios_publicados') x where x->>'lead_id' = v_l[4]::text)));

  -- ===================== PLACAR, com guarda (#48) ===========================
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail from _t31_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t31_res where ok is not true;
  raise exception E'PLACAR 031 (ob_li_engagement_status): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
