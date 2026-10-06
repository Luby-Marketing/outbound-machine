-- =============================================================================
-- 024_ob_li_engage_adiamento.test.sql — Tarefa 4.0 (prd-comentarios-linkedin)
-- Trava do dia, escritor unico v2 (adiamento, reconcile_miss, incerto_desde), leitores
-- de ob_activities e os CORPOS REAIS da edge ob-li-engage reexecutados no Postgres.
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48).
-- >>> Conta, mercado, campanha, lead e matricula sinteticos; nenhuma linha real.
--
-- Bloco D (#77, #108): o JSON da variavel v_corpos foi CAPTURADO pela suite Node rodando
-- o index.ts de producao - sao exatamente os corpos que a edge manda ao
-- ob_li_record_engagement. Cada cenario roda num sub-bloco que se desfaz sozinho (as
-- vagas de um nao atrapalham o outro). NAO edite o JSON a mao: rode
--   node ob-li-engage.unit.test.mjs --atualizar-corpos
-- e o teste 117 da suite Node confere que este bloco e identico ao capturado.
-- =============================================================================
do $suite$
declare
  c_total constant int := 54;  -- 01/10: +1 cenario capturado (comment_reconcile_achou_o_nosso, C1 do review)

  c_camp  constant uuid := '00000000-0000-4000-8000-0000000c2401';
  c_lead  constant uuid := '00000000-0000-4000-8000-0000000d2401';
  c_enr   constant uuid := '00000000-0000-4000-8000-0000000e2401';
  c_seq   constant uuid := '00000000-0000-4000-8000-0000000f2401';
  c_s_vis constant uuid := '00000000-0000-4000-8000-0000000a2401';
  c_s_lik constant uuid := '00000000-0000-4000-8000-0000000a2402';
  c_s_com constant uuid := '00000000-0000-4000-8000-0000000a2403';
  c_acc   constant text := '_t24_conta';
  c_acc2  constant text := '_t24_conta_zero';
  c_mkt   constant text := '_t24';
  c_tz    constant text := 'America/Sao_Paulo';

  -- >>> CORPOS CAPTURADOS (gerado; nao editar a mao)
  v_corpos jsonb := $corpos${"gerado_por":"ob-li-engage.unit.test.mjs","observacao":"Corpos que a edge ob-li-engage manda ao ob_li_record_engagement, capturados rodando o index.ts de producao. Reexecutados no Postgres pela suite 024. Regerar com --atualizar-corpos.","cenarios":[{"nome":"like_prepare_ready","linha_inicial":null,"chamadas":[{"alvo":"nova","transition":"ready","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/posts/lead-teste_activity-7498558229036331009","posted_at":"2026-09-11T15:00:00.000Z","reaction_type":"linkedin_like","payload":{"triagem_curtida":"ok","triagem_comentario":"ok"}}}],"espera":{"linhas":[{"status":"ready","action":"like"}],"eventos":[]}},{"nome":"comment_prepare_ready","linha_inicial":null,"chamadas":[{"alvo":"nova","transition":"ready","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/posts/lead-teste_activity-7498558229036331009","posted_at":"2026-09-11T15:00:00.000Z","post_language":"en","comment_language":"pt-BR","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","payload":{"triagem_comentario":"ok","confianca":0.95,"validador":"ok","juiz":"ok"}}}],"espera":{"linhas":[{"status":"ready","action":"comment"}],"eventos":[]}},{"nome":"comment_prepare_sem_idioma","linha_inicial":null,"chamadas":[{"alvo":"nova","transition":"skipped","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","family":"validacao","reason":"li_engage:sem_idioma","payload":{}}}],"espera":{"linhas":[{"status":"skipped","reason":"li_engage:sem_idioma"}],"eventos":[]}},{"nome":"comment_prepare_juiz_reprova_e_tenta_o_proximo","linha_inicial":null,"chamadas":[{"alvo":"nova","transition":"discarded","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:1","post_url":"https://www.linkedin.com/posts/lead-teste_activity-1","posted_at":"2026-09-16T10:00:00.000Z","family":"validacao","reason":"li_engage:juiz","payload":{"specific":false,"no_pitch":true,"language_ok":true}}},{"alvo":"nova","transition":"ready","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:2","post_url":"https://www.linkedin.com/posts/lead-teste_activity-2","posted_at":"2026-09-14T13:00:00.000Z","post_language":"en","comment_language":"pt-BR","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","payload":{"triagem_comentario":"ok","confianca":0.95,"validador":"ok","juiz":"ok"}}}],"espera":{"linhas":[{"status":"discarded","family":"validacao"},{"status":"ready","action":"comment"}],"eventos":[]}},{"nome":"comment_prepare_tres_descartes_e_pula","linha_inicial":null,"chamadas":[{"alvo":"nova","transition":"discarded","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:1","post_url":"https://www.linkedin.com/posts/lead-teste_activity-1","posted_at":"2026-09-16T14:00:00.000Z","family":"tema_sensivel","reason":"li_engage:triagem_comentario:duro","payload":{"confianca":0.9}}},{"alvo":"nova","transition":"discarded","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:2","post_url":"https://www.linkedin.com/posts/lead-teste_activity-2","posted_at":"2026-09-16T13:00:00.000Z","family":"tema_sensivel","reason":"li_engage:triagem_comentario:duro","payload":{"confianca":0.9}}},{"alvo":"nova","transition":"discarded","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:3","post_url":"https://www.linkedin.com/posts/lead-teste_activity-3","posted_at":"2026-09-16T12:00:00.000Z","family":"tema_sensivel","reason":"li_engage:triagem_comentario:duro","payload":{"confianca":0.9}}},{"alvo":"nova","transition":"skipped","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","family":"contexto_post","reason":"li_engage:sem_post_elegivel","payload":{"posts_listados":4,"descartes_gratuitos":{"no_social_id":0,"repost":0,"cannot_react":0,"other_author":0,"before_year":0,"sem_autor":0,"ja_tentado":0,"sem_texto":0,"ja_reagido":0,"sem_permissao_comentario":0,"comentarios_demais":0,"mais_de_60_dias":0,"ja_usado_pela_conta":0},"tentados":3,"descartados":["li_engage:triagem_comentario:duro","li_engage:triagem_comentario:duro","li_engage:triagem_comentario:duro"]}}}],"espera":{"linhas":[{"status":"discarded"},{"status":"discarded"},{"status":"discarded"},{"status":"skipped","reason":"li_engage:sem_post_elegivel"}],"eventos":[]}},{"nome":"visit_done","linha_inicial":{"transition":"queued","patch":{"action":"visit","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2401","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"done","patch":{"payload":{"http":200}}}],"espera":{"status":"done","eventos":["li_profile_visited"]}},{"nome":"like_done","linha_inicial":{"transition":"queued","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","reaction_type":"linkedin_insightful"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"done","patch":{"reaction_type":"linkedin_insightful","payload":{"http":201}}}],"espera":{"status":"done","eventos":["li_post_liked"]}},{"nome":"like_post_invalido","linha_inicial":{"transition":"queued","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","reaction_type":"linkedin_like"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"failed","patch":{"family":"contexto_post","reason":"li_engage:post_indisponivel","payload":{"noop":"invalid_post","http":422,"type":"errors/invalid_post"}}}],"espera":{"status":"failed","eventos":["li_engage_failed"],"noop":"invalid_post"}},{"nome":"like_conta_indisponivel","linha_inicial":{"transition":"queued","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","reaction_type":"linkedin_like"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"requeue","patch":{"reason":"li_engage:account_unavailable","adiamento":{"classe":"indisponivel","status":401,"type":"errors/disconnected_account","motivo":"account_unavailable","grita":false,"corpo":"{\"type\":\"errors/disconnected_account\"}"}}}],"espera":{"status":"queued","eventos":["li_engage_deferred"],"classe":"indisponivel","trava":true}},{"nome":"like_limite_429","linha_inicial":{"transition":"queued","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","reaction_type":"linkedin_like"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"requeue","patch":{"reason":"li_engage:limite_429","adiamento":{"classe":"recusou","status":429,"type":"errors/too_many_requests","motivo":"limite_429","grita":false,"corpo":"{\"type\":\"errors/too_many_requests\"}"}}}],"espera":{"status":"queued","eventos":["li_engage_deferred"],"classe":"recusou","trava":true}},{"nome":"comment_done","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"done","patch":{"comment_id":"7505999999999999999","payload":{"http":201}}}],"espera":{"status":"done","eventos":["li_post_commented"],"comment_id":"7505999999999999999"}},{"nome":"comment_pre_conferencia_achou","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"done","patch":{"comment_id":"7505719191321317378","payload":{"achado_por":"pre_conferencia","texto_divergente":false}}}],"espera":{"status":"done","eventos":["li_post_commented"],"comment_id":"7505719191321317378"}},{"nome":"comment_reconferencia_antes_do_post","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"requeue","patch":{"reason":"li_engage:reconferencia_antes_do_post:campanha_nao_ativa"}}],"espera":{"status":"queued","eventos":[],"reason":"li_engage:reconferencia_antes_do_post:campanha_nao_ativa"}},{"nome":"comment_timeout_uncertain","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"uncertain","patch":{"reason":"li_engage:incerto:rede_ou_timeout","payload":{"http":0,"type":null}}}],"espera":{"status":"uncertain","eventos":["li_comment_uncertain"]}},{"nome":"comment_fila_sem_texto_failed","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"failed","patch":{"family":"validacao","reason":"li_engage:sem_texto_na_linha","payload":{"problema":"sem_texto_na_linha"}}}],"espera":{"status":"failed","eventos":["li_engage_failed"],"reason":"li_engage:sem_texto_na_linha"}},{"nome":"comment_422_desconhecido_duas_vezes","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"requeue","patch":{"reason":"li_engage:422_type_desconhecido","adiamento":{"classe":"422_desconhecido","status":422,"type":"errors/limite_desconhecido","motivo":"422_type_desconhecido","grita":false,"corpo":"{\"type\":\"errors/limite_desconhecido\",\"title\":\"?\"}"}}},{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"failed","patch":{"reason":"li_engage:422_desconhecido","payload":{"http":422,"type":"errors/limite_desconhecido","ocorrencias":2,"corpo":"{\"type\":\"errors/limite_desconhecido\",\"title\":\"?\"}"}}}],"espera":{"status":"failed","eventos":["li_engage_deferred","li_engage_failed"],"classe":"422_desconhecido","trava":true}},{"nome":"comment_limite_429","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"requeue","patch":{"reason":"li_engage:limite_429","adiamento":{"classe":"recusou","status":429,"type":"errors/too_many_requests","motivo":"limite_429","grita":false,"corpo":"{\"type\":\"errors/too_many_requests\"}"}}}],"espera":{"status":"queued","eventos":["li_engage_deferred"],"classe":"recusou","trava":true}},{"nome":"comment_fora_da_data","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-07-17T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"failed","patch":{"family":"contexto_post","reason":"li_engage:post_fora_da_data","payload":{"noop":"post_fora_da_data","http":null,"type":null}}}],"espera":{"status":"failed","eventos":["li_engage_failed"],"noop":"post_fora_da_data"}},{"nome":"comment_reconcile_achou_o_nosso","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"uncertain","patch":{}},{"alvo":"linha","transition":"done","patch":{"comment_id":"7505000000000000777","payload":{"achado_por":"reconcile","texto_divergente":false}}}],"espera":{"status":"done","eventos":["li_comment_uncertain","li_post_commented"],"comment_id":"7505000000000000777"}},{"nome":"comment_reconcile_quatro_buscas_e_failed","linha_inicial":{"transition":"queued","patch":{"action":"comment","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2403","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","comment_text":"Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.","comment_language":"pt-BR"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"uncertain","patch":{}},{"alvo":"linha","transition":"reconcile_miss","patch":{}},{"alvo":"linha","transition":"reconcile_miss","patch":{}},{"alvo":"linha","transition":"reconcile_miss","patch":{}},{"alvo":"linha","transition":"reconcile_miss","patch":{}},{"alvo":"linha","transition":"failed","patch":{"reason":"li_engage:reconcile_nao_achou","payload":{"noop":"reconcile_nao_achou","buscas":4}}}],"espera":{"status":"failed","eventos":["li_comment_uncertain","li_engage_failed"],"noop":"reconcile_nao_achou","buscas":4}},{"nome":"like_indisponivel_e_depois_done","linha_inicial":{"transition":"queued","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:7498558229036331009","post_url":"https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/","posted_at":"2026-09-11T15:00:00.000Z","reaction_type":"linkedin_like"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"requeue","patch":{"reason":"li_engage:account_unavailable","adiamento":{"classe":"indisponivel","status":401,"type":"errors/disconnected_account","motivo":"account_unavailable","grita":false,"corpo":"{\"type\":\"errors/disconnected_account\"}"}}},{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"done","patch":{"reaction_type":"linkedin_like","payload":{"http":201}}}],"espera":{"status":"done","eventos":["li_engage_deferred","li_post_liked"],"classe":"indisponivel","trava":true}},{"nome":"visit_perfil_inexistente","linha_inicial":{"transition":"queued","patch":{"action":"visit","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2401","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"skipped","patch":{"family":"nao_avaliavel","reason":"li_engage:perfil_nao_encontrado","payload":{"http":404,"type":"errors/resource_not_found"}}}],"espera":{"status":"skipped","eventos":[],"reason":"li_engage:perfil_nao_encontrado"}},{"nome":"visit_4xx_desconhecido_duas_vezes","linha_inicial":{"transition":"queued","patch":{"action":"visit","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2401","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta"}},"chamadas":[{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"requeue","patch":{"reason":"li_engage:422_type_desconhecido","adiamento":{"classe":"422_desconhecido","status":422,"type":"errors/limite_desconhecido","motivo":"422_type_desconhecido","grita":false,"corpo":"{\"type\":\"errors/limite_desconhecido\",\"title\":\"?\"}"}}},{"alvo":"linha","transition":"in_flight","patch":{}},{"alvo":"linha","transition":"failed","patch":{"reason":"li_engage:422_desconhecido","payload":{"http":422,"type":"errors/limite_desconhecido","ocorrencias":2,"corpo":"{\"type\":\"errors/limite_desconhecido\",\"title\":\"?\"}"}}}],"espera":{"status":"failed","eventos":["li_engage_deferred","li_engage_failed"],"classe":"422_desconhecido","trava":true}},{"nome":"like_prepare_descarte_e_ready","linha_inicial":null,"chamadas":[{"alvo":"nova","transition":"discarded","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:1","post_url":"https://www.linkedin.com/posts/lead-teste_activity-1","posted_at":"2026-09-16T13:00:00.000Z","family":"tema_sensivel","reason":"li_engage:triagem_curtida","payload":{"motivo":"reprovado_pela_triagem"}}},{"alvo":"nova","transition":"ready","patch":{"action":"like","campaign_id":"00000000-0000-4000-8000-0000000c2401","enrollment_id":"00000000-0000-4000-8000-0000000e2401","step_id":"00000000-0000-4000-8000-0000000a2402","lead_id":"00000000-0000-4000-8000-0000000d2401","unipile_account_id":"_t24_conta","post_id":"urn:li:activity:2","post_url":"https://www.linkedin.com/posts/lead-teste_activity-2","posted_at":"2026-09-16T06:00:00.000Z","reaction_type":"linkedin_like","payload":{"triagem_curtida":"ok","triagem_comentario":"ok"}}}],"espera":{"linhas":[{"status":"discarded","family":"tema_sensivel"},{"status":"ready","action":"like"}],"eventos":[]}}]}$corpos$::jsonb;

  v_base jsonb;
  v_r jsonb; v_r2 jsonb;
  v_id uuid; v_id2 uuid;
  v_ids uuid[];
  v_n int; v_txt text; v_b boolean; v_md5 text;
  v_sc jsonb; v_call jsonb; v_esp jsonb; v_line jsonb;
  v_ok boolean; v_detail text; v_i int;
  v_row public.ob_li_engagements%rowtype;
  v_events text[]; v_expected text[];
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t24_res(name text, ok boolean, detail text) on commit drop;
  delete from _t24_res;

  create or replace function pg_temp._t24_erro(p_sql text)
  returns text language plpgsql as $h$
  declare v_m text;
  begin
    execute p_sql;
    return 'SEM_ERRO';
  exception when others then
    get stacked diagnostics v_m = message_text;
    return sqlstate || ' :: ' || v_m;
  end $h$;

  -- ============================ CENARIO SINTETICO ===========================
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values (c_mkt, c_tz, 9, 18, true, false);
  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (c_acc, '_t24 conta', c_mkt, true);
  insert into public.li_senders (unipile_account_id, display_name, market, active, daily_comment_cap)
  values (c_acc2, '_t24 conta zero', c_mkt, true, 0);
  insert into public.ob_leads (id, first_name, last_name) values (c_lead, '_t24', 'lead');
  insert into public.ob_campaigns (id, name, status) values (c_camp, '_t24 campanha', 'paused');
  insert into public.ob_sequences (id, campaign_id, name, version, is_active) values (c_seq, c_camp, '_t24 seq', 'A', true);
  insert into public.ob_steps (id, sequence_id, sort_order, type, content) values
    (c_s_vis, c_seq, 1, 'linkedin_visit', '{}'::jsonb),
    (c_s_lik, c_seq, 2, 'linkedin_react_post', '{"reaction_type":"linkedin_like"}'::jsonb),
    (c_s_com, c_seq, 3, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb);
  insert into public.ob_enrollments (id, lead_id, campaign_id, sequence_id, status, assigned_linkedin_account)
  values (c_enr, c_lead, c_camp, c_seq, 'active', c_acc);

  v_base := jsonb_build_object('campaign_id', c_camp, 'enrollment_id', c_enr, 'lead_id', c_lead,
                               'unipile_account_id', c_acc);

  -- ##################### A) ob_li_lock_engagement_day #######################
  v_txt := pg_temp._t24_erro(format('select public.ob_li_lock_engagement_day(%L, ''share'')', c_acc));
  insert into _t24_res values ('01 trava: acao invalida levanta 22023 com a mensagem da trava',
    v_txt like '22023 :: ob_li_lock_engagement_day: acao invalida%', v_txt);

  insert into _t24_res values ('02 trava: conta inexistente devolve not_found',
    public.ob_li_lock_engagement_day('_t24_fantasma', 'comment') = 'not_found', null);

  select md5(row(s.*)::text) into v_md5 from public.li_senders s where s.unipile_account_id = c_acc;
  v_txt := public.ob_li_lock_engagement_day(c_acc, 'comment');
  select reserved_count into v_n from public.li_sender_engagement_usage
   where unipile_account_id = c_acc and action = 'comment'
     and usage_date = (now() at time zone c_tz)::date;
  insert into _t24_res values ('03 trava: leva a contagem do dia ao teto da acao (8 de 8), no dia do fuso da conta',
    v_txt = 'ok' and v_n = 8, v_txt || '/' || coalesce(v_n::text, '(sem linha)'));

  insert into _t24_res values ('04 depois da trava a reserva do COMENTARIO devolve cap, e a VISITA segue livre',
    public.ob_li_reserve_engagement(c_acc, 'comment') = 'cap'
    and public.ob_li_reserve_engagement(c_acc, 'visit') = 'ok', null);

  insert into _t24_res values ('05 a trava NUNCA escreve em li_senders: daily_*_cap e a linha inteira intocados',
    (select md5(row(s.*)::text) from public.li_senders s where s.unipile_account_id = c_acc) = v_md5, v_md5);

  update public.li_sender_engagement_usage set reserved_count = 11
   where unipile_account_id = c_acc and action = 'comment';
  perform public.ob_li_lock_engagement_day(c_acc, 'comment');
  select reserved_count into v_n from public.li_sender_engagement_usage
   where unipile_account_id = c_acc and action = 'comment';
  insert into _t24_res values ('06 trava nunca DIMINUI a contagem (greatest)', v_n = 11, v_n::text);

  update public.li_sender_engagement_usage set usage_date = usage_date - 1
   where unipile_account_id = c_acc and action = 'comment';
  update public.li_sender_engagement_usage set last_reserved_at = now() - interval '1 day'
   where unipile_account_id = c_acc and action = 'comment';
  insert into _t24_res values ('07 a trava expira na virada do dia no fuso da conta: a reserva volta a passar',
    public.ob_li_reserve_engagement(c_acc, 'comment') = 'ok', null);
  delete from public.li_sender_engagement_usage where unipile_account_id = c_acc;

  perform public.ob_li_lock_engagement_day(c_acc2, 'comment');
  select reserved_count into v_n from public.li_sender_engagement_usage where unipile_account_id = c_acc2;
  insert into _t24_res values ('08 conta com teto ZERO (parada de emergencia) trava em 0 e segue em cap',
    v_n = 0 and public.ob_li_reserve_engagement(c_acc2, 'comment') = 'cap', coalesce(v_n::text, '(sem linha)'));

  -- ##################### B) ob_li_record_engagement v2 ######################
  v_r := public.ob_li_record_engagement(null, 'queued', v_base || jsonb_build_object(
    'action','comment','step_id',c_s_com,'post_id','urn:li:activity:7924000000000000001',
    'post_url','https://x/1','comment_text','texto','comment_language','pt-BR'));
  v_id := (v_r->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  v_r := public.ob_li_record_engagement(v_id, 'requeue', jsonb_build_object(
    'reason','li_engage:limite_429',
    'adiamento', jsonb_build_object('classe','recusou','status',429,'type','errors/too_many_requests',
                                    'motivo','limite_429','grita',false,'corpo',repeat('c', 500))));
  select payload into v_r2 from public.ob_activities
   where enrollment_id = c_enr and event_type = 'li_engage_deferred' and payload->>'engagement_id' = v_id::text;
  insert into _t24_res values ('09 requeue com adiamento grava li_engage_deferred com classe, status, type e corpo truncado em 300',
    v_r->>'event_type' = 'li_engage_deferred' and v_r2->>'classe' = 'recusou' and (v_r2->>'status')::int = 429
    and v_r2->>'type' = 'errors/too_many_requests' and char_length(v_r2->>'corpo') = 300
    and (v_r2->>'conta_recusou')::boolean, coalesce(v_r2::text, '(sem evento)'));

  select reserved_count into v_n from public.li_sender_engagement_usage
   where unipile_account_id = c_acc and action = 'comment';
  insert into _t24_res values ('10 ... e a trava do dia na MESMA transacao (a linha volta a queued, cota 8 de 8)',
    v_n = 8 and v_r->>'status' = 'queued' and v_r->>'trava_do_dia' = 'ok', coalesce(v_n::text, '(sem uso)'));
  delete from public.li_sender_engagement_usage where unipile_account_id = c_acc;

  select payload into v_r2 from public.ob_li_engagements where id = v_id;
  insert into _t24_res values ('11 a linha guarda so o RESUMO do ultimo adiamento (sem o corpo)',
    v_r2->'ultimo_adiamento'->>'classe' = 'recusou' and not (v_r2->'ultimo_adiamento' ? 'corpo'), v_r2::text);

  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  v_txt := pg_temp._t24_erro(format('select public.ob_li_record_engagement(%L, ''failed'', %L::jsonb)', v_id,
    jsonb_build_object('adiamento', jsonb_build_object('classe','recusou'))::text));
  insert into _t24_res values ('12 adiamento com outra transicao que nao requeue e recusado',
    v_txt like '22023 :: %adiamento so vale com requeue%', v_txt);

  v_txt := pg_temp._t24_erro(format('select public.ob_li_record_engagement(%L, ''requeue'', %L::jsonb)', v_id,
    jsonb_build_object('adiamento', jsonb_build_object('classe','conta_caiu'))::text));
  insert into _t24_res values ('13 adiamento com classe fora das tres e recusado',
    v_txt like '22023 :: %adiamento.classe invalida%', v_txt);

  v_txt := pg_temp._t24_erro(format('select public.ob_li_record_engagement(null, ''requeue'', %L::jsonb)',
    (v_base || jsonb_build_object('action','like','step_id',c_s_lik,'post_id','urn:li:activity:7924000000000000009',
      'adiamento', jsonb_build_object('classe','recusou')))::text));
  insert into _t24_res values ('14 adiamento em linha nova e recusado (so linha que ja existe)',
    v_txt like '22023 :: %adiamento so vale com requeue de uma linha que ja existe%', v_txt);

  v_r := public.ob_li_record_engagement(v_id, 'requeue', jsonb_build_object(
    'adiamento', jsonb_build_object('classe','indisponivel','status',401,'type','errors/disconnected_account')));
  select payload into v_r2 from public.ob_activities
   where event_type = 'li_engage_deferred' and payload->>'engagement_id' = v_id::text and payload->>'classe' = 'indisponivel';
  insert into _t24_res values ('15 classe indisponivel grava conta_recusou=false (nao conta no alerta, #93)',
    v_r2 is not null and not (v_r2->>'conta_recusou')::boolean, coalesce(v_r2::text, '(sem evento)'));
  delete from public.li_sender_engagement_usage where unipile_account_id = c_acc;

  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  v_r := public.ob_li_record_engagement(v_id, 'uncertain', jsonb_build_object(
    'payload', jsonb_build_object('incerto_desde', '1999-01-01T00:00:00Z', 'http', 0)));
  select payload into v_r2 from public.ob_li_engagements where id = v_id;
  insert into _t24_res values ('16 entrar em uncertain carimba incerto_desde, e o patch nao consegue forjar o relogio',
    (v_r2->>'incerto_desde')::timestamptz = now() and v_r->>'event_type' = 'li_comment_uncertain', v_r2::text);

  select count(*) into v_n from public.ob_activities where payload->>'engagement_id' = v_id::text;
  v_r := public.ob_li_record_engagement(v_id, 'reconcile_miss', '{}'::jsonb);
  v_r := public.ob_li_record_engagement(v_id, 'reconcile_miss', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t24_res values ('17 reconcile_miss conta as buscas, a linha segue uncertain e NENHUM evento sai',
    v_row.status = 'uncertain' and (v_row.payload->>'reconcile_buscas')::int = 2
    and (v_r->>'reconcile_buscas')::int = 2 and v_r->>'event_type' is null
    and (select count(*) from public.ob_activities where payload->>'engagement_id' = v_id::text) = v_n,
    v_r::text);

  v_txt := pg_temp._t24_erro(format('select public.ob_li_record_engagement(%L, ''reconcile_miss'', ''{"reason":"x"}''::jsonb)', v_id));
  insert into _t24_res values ('18 reconcile_miss com patch e recusado',
    v_txt like '22023 :: %reconcile_miss exige uma linha que ja existe e patch vazio%', v_txt);

  v_r := public.ob_li_record_engagement(null, 'queued', v_base || jsonb_build_object(
    'action','like','step_id',c_s_lik,'post_id','urn:li:activity:7924000000000000002','post_url','https://x/2'));
  v_id2 := (v_r->>'engagement_id')::uuid;
  v_txt := pg_temp._t24_erro(format('select public.ob_li_record_engagement(%L, ''reconcile_miss'', ''{}''::jsonb)', v_id2));
  insert into _t24_res values ('19 reconcile_miss fora de comentario em uncertain e recusado (curtida queued)',
    v_txt like '22023 :: %reconcile_miss so vale para comentario em uncertain%', v_txt);

  -- Payload no limite: o carimbo de incerto_desde empurra para alem de 2 KB, e a
  -- truncagem tem de preservar o relogio do reconcile.
  v_r := public.ob_li_record_engagement(null, 'queued', v_base || jsonb_build_object(
    'action','comment','step_id',c_s_com,'post_id','urn:li:activity:7924000000000000003',
    'post_url','https://x/3','comment_text','texto','comment_language','pt-BR',
    'payload', jsonb_build_object('corpo', repeat('p', 2000))));
  v_id := (v_r->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'uncertain', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'reconcile_miss', '{}'::jsonb);
  select payload into v_r2 from public.ob_li_engagements where id = v_id;
  insert into _t24_res values ('20 payload no limite e truncado PRESERVANDO os carimbos da funcao',
    (v_r2->>'truncated')::boolean and v_r2 ? 'incerto_desde' and (v_r2->>'reconcile_buscas')::int = 1
    and char_length(v_r2::text) <= 2048, v_r2::text);

  -- (D) o failed do reconcile traz payload novo: os carimbos da funcao ficam, e o patch
  -- nao consegue escrever um deles.
  perform public.ob_li_record_engagement(v_id, 'failed', jsonb_build_object('reason','li_engage:reconcile_nao_achou',
    'payload', jsonb_build_object('noop','reconcile_nao_achou','reconcile_buscas',99)));
  select payload into v_r2 from public.ob_li_engagements where id = v_id;
  insert into _t24_res values ('30 transicao seguinte com payload novo PRESERVA os carimbos e o patch nao os escreve',
    v_r2->>'noop' = 'reconcile_nao_achou' and (v_r2->>'reconcile_buscas')::int = 1 and v_r2 ? 'incerto_desde',
    v_r2::text);

  perform public.ob_li_record_engagement(v_id2, 'done', '{}'::jsonb);
  select count(*) into v_n from public.ob_activities where event_type = 'li_engage_deferred' and payload->>'engagement_id' = v_id2::text;
  v_r := public.ob_li_record_engagement(v_id2, 'requeue', jsonb_build_object('adiamento', jsonb_build_object('classe','recusou')));
  insert into _t24_res values ('21 requeue com adiamento sobre done e no-op: sem evento, sem trava, e avisa patch_ignorado',
    (v_r->>'noop')::boolean and (v_r->>'patch_ignorado')::boolean and v_n = 0
    and not exists (select 1 from public.ob_activities where event_type = 'li_engage_deferred' and payload->>'engagement_id' = v_id2::text)
    and not exists (select 1 from public.li_sender_engagement_usage where unipile_account_id = c_acc and action = 'like'),
    v_r::text);

  v_txt := pg_temp._t24_erro(format('select public.ob_li_record_engagement(%L, ''done'', ''{"comment_txt":"x"}''::jsonb)', v_id2));
  insert into _t24_res values ('22 v2 mantem o 019: chave desconhecida no patch continua levantando erro',
    v_txt like '22023 :: %chave desconhecida no patch%', v_txt);

  -- ############### C) inventario dos leitores de ob_activities (#130) ##########
  -- Desde a 028 (tarefa 5.0) a view conta os passos CONCLUIDOS como envio. O concluido vai
  -- para 2 dias atras e o adiamento fica em now(): se o adiamento contasse, seria now().
  update public.ob_activities set created_at = now() - interval '2 days'
   where campaign_id = c_camp
     and event_type in ('li_profile_visited','li_post_liked','li_post_commented');
  select (h.last_dispatch_at = now() - interval '2 days') into v_b
    from public.ob_campaign_health h where h.campaign_id = c_camp;
  insert into _t24_res values ('23 ob_campaign_health nao conta li_engage_deferred como envio (e conta o passo concluido, 028)',
    coalesce(v_b, false), coalesce(v_b::text, '(sem linha)'));

  select (f.total_emailed = 0 and f.total_replied = 0 and f.total_opened = 0) into v_b
    from public.ob_campaign_funnel f where f.campaign_id = c_camp;
  insert into _t24_res values ('24 funil, supressao do v1 e dono do opt-out ignoram o evento de adiamento',
    coalesce(v_b, false)
    and (select count(*) from public.ob_eng_lead_suppression(array[c_lead])) = 0
    and (select count(*) from public.ob_lead_opt_out(array[c_lead])) = 0,
    coalesce(v_b::text, '(sem linha)'));

  select count(*) into v_n from (
    select p.proname from pg_proc p
     where p.pronamespace = 'public'::regnamespace and p.prosrc ilike '%ob_activities%'
       and p.prosrc ~* 'event_type\s*(not\s+)?(like|ilike|similar|~)'
    union all
    select c.relname from pg_class c
     where c.relnamespace = 'public'::regnamespace and c.relkind in ('v','m')
       and pg_get_viewdef(c.oid) ilike '%ob_activities%'
       and pg_get_viewdef(c.oid) ~* 'event_type\s*(not\s+)?(like|ilike|similar|~)') x;
  insert into _t24_res values ('25 nenhum leitor de ob_activities filtra event_type por padrao (um li_* novo nao e contado por acaso)',
    v_n = 0, v_n::text);

  -- ####################### E) catalogo e arquivo = banco ####################
  select count(*) into v_n from pg_proc p
   where p.oid in (to_regprocedure('public.ob_li_lock_engagement_day(text, text)'),
                   to_regprocedure('public.ob_li_record_engagement(uuid, text, jsonb)'))
     and p.prosecdef and p.proconfig = array['search_path=public, pg_temp']
     and not has_function_privilege('anon', p.oid, 'execute')
     and not has_function_privilege('authenticated', p.oid, 'execute')
     and has_function_privilege('service_role', p.oid, 'execute');
  insert into _t24_res values ('26 as duas funcoes: security definer, search_path fixo, EXECUTE so para service_role (#117)',
    v_n = 2, v_n::text);

  select string_agg(p.proname || '=' || md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g'))), ',' order by p.proname)
    into v_txt from pg_proc p
   where p.oid in (to_regprocedure('public.ob_li_lock_engagement_day(text, text)'),
                   to_regprocedure('public.ob_li_record_engagement(uuid, text, jsonb)'));
  -- Desde a 6.0 o corpo vivo do escritor e o v4 do 029 (a v2 deste arquivo acrescida da agenda e
  -- das transicoes de acompanhamento, com o review da 6.0); a trava do dia continua a deste arquivo.
  -- 25/09: v5 (037, BUG-03). 01/10: v6 (039, C1 do review - a agenda so e suprimida quando
  -- `achado_por` vale 'pre_conferencia'). O pin segue o VIVO, que e o 039.
  insert into _t24_res values ('27 arquivo = banco: trava do dia igual ao 024 e escritor igual ao 029 (#111)',
    v_txt = 'ob_li_lock_engagement_day=582754521d88a4ec7c93bdb6c420a87c,ob_li_record_engagement=9ad402feb859f4f794fe6593f581e0a4',
    v_txt);

  insert into _t24_res values ('28 o comentario da tabela de uso registra as DUAS escritoras',
    obj_description('public.li_sender_engagement_usage'::regclass) like '%DUAS escritoras%ob_li_lock_engagement_day%', null);

  -- ############ D) corpos REAIS da edge reexecutados no Postgres (#77) ########
  -- Um sub-bloco por cenario: roda, confere, e se desfaz com um erro proprio. As
  -- variaveis (v_ok, v_detail) sobrevivem ao rollback do sub-bloco.
  for v_sc in select c from jsonb_array_elements(v_corpos->'cenarios') c loop
    v_ok := false;
    v_detail := null;
    begin
      v_id := null;
      v_ids := '{}';
      if jsonb_typeof(v_sc->'linha_inicial') = 'object' then
        v_r := public.ob_li_record_engagement(null, v_sc->'linha_inicial'->>'transition', v_sc->'linha_inicial'->'patch');
        v_id := (v_r->>'engagement_id')::uuid;
      end if;
      for v_call in select c from jsonb_array_elements(v_sc->'chamadas') c loop
        if v_call->>'alvo' = 'nova' then
          v_r := public.ob_li_record_engagement(null, v_call->>'transition', v_call->'patch');
          v_ids := v_ids || (v_r->>'engagement_id')::uuid;
        else
          v_r := public.ob_li_record_engagement(v_id, v_call->>'transition', v_call->'patch');
        end if;
      end loop;

      v_esp := v_sc->'espera';
      if v_esp ? 'linhas' then
        v_ok := coalesce(array_length(v_ids, 1), 0) = jsonb_array_length(v_esp->'linhas');
        v_i := 0;
        for v_line in select l from jsonb_array_elements(v_esp->'linhas') l loop
          v_i := v_i + 1;
          select * into v_row from public.ob_li_engagements where id = v_ids[v_i];
          v_ok := v_ok and v_row.status = v_line->>'status'
            and (not v_line ? 'action' or v_row.action = v_line->>'action')
            and (not v_line ? 'family' or v_row.family = v_line->>'family')
            and (not v_line ? 'reason' or v_row.reason = v_line->>'reason');
        end loop;
        v_detail := (select string_agg(e.status || ':' || coalesce(e.reason, '-'), ' ' order by u.ord)
                       from unnest(v_ids) with ordinality u(id, ord)
                       join public.ob_li_engagements e on e.id = u.id);
      else
        select * into v_row from public.ob_li_engagements where id = v_id;
        select coalesce(array_agg(a.event_type order by a.event_type), '{}') into v_events
          from public.ob_activities a where a.payload->>'engagement_id' = v_id::text;
        select coalesce(array_agg(x order by x), '{}') into v_expected
          from jsonb_array_elements_text(v_esp->'eventos') x;
        v_ok := v_row.status = v_esp->>'status' and v_events = v_expected
          and (not v_esp ? 'noop' or v_row.payload->>'noop' = v_esp->>'noop')
          and (not v_esp ? 'reason' or v_row.reason = v_esp->>'reason')
          and (not v_esp ? 'comment_id' or v_row.comment_id = v_esp->>'comment_id')
          and (not v_esp ? 'buscas' or (v_row.payload->>'reconcile_buscas')::int = (v_esp->>'buscas')::int)
          and (not v_esp ? 'classe' or exists (select 1 from public.ob_activities a
                 where a.event_type = 'li_engage_deferred' and a.payload->>'engagement_id' = v_id::text
                   and a.payload->>'classe' = v_esp->>'classe'))
          and (not v_esp ? 'trava' or exists (select 1 from public.li_sender_engagement_usage u
                 join public.li_senders s on s.unipile_account_id = u.unipile_account_id
                where u.unipile_account_id = v_row.unipile_account_id and u.action = v_row.action
                  and u.reserved_count = case v_row.action when 'visit' then s.daily_visit_cap
                                                          when 'like' then s.daily_step_like_cap
                                                          else s.daily_comment_cap end));
        v_detail := format('status=%s eventos=%s noop=%s reason=%s', v_row.status, v_events,
                           v_row.payload->>'noop', v_row.reason);
      end if;
      raise exception using errcode = 'T2401', message = 'desfaz o cenario';
    exception
      when sqlstate 'T2401' then null;
      when others then
        v_ok := false;
        v_detail := 'ERRO ' || sqlstate || ': ' || sqlerrm;
    end;
    insert into _t24_res values ('D ' || (v_sc->>'nome') || ' (corpos reais da edge)', v_ok, v_detail);
  end loop;

  select count(*) into v_n from _t24_res where name like 'D %';
  insert into _t24_res values ('29 o bloco D rodou TODOS os cenarios capturados (e havia cenarios)',
    v_n = jsonb_array_length(coalesce(v_corpos->'cenarios', '[]'::jsonb)) and v_n >= 11, v_n::text);

  -- ===================== PLACAR, com guarda (#48) ===========================
  -- `ok` NULL e FALHA: uma asercao que nao consegue decidir nao pode sumir do placar.
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail from _t24_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t24_res where ok is not true;
  raise exception E'PLACAR 024 (trava do dia, escritor unico v2, corpos da edge): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
