-- =============================================================================
-- Suite das migracoes 022 e 024 (tarefa 8.0, D42, e o tratamento do review): alerta por pedido sem
-- retorno, fecho dos omitidos e o vigia do fecho.
--   ob_cold_call_enrich_alerts() ramo 1 (cold_call_enrich:pedido_sem_retorno), ramo 1b (024,
--   cold_call_enrich:fecho_omitidos_parado), os ramos 2 e 3 intactos, checagem_falhou;
--   ob_cold_call_enrich_fecha_omitidos(p_dry_run) com a prova de retorno da 024 (error_reason nulo), o cron
--   ob_cold_call_enrich_omitidos, o ramo 19 de ob_engine_alerts() e os corpos que nao podiam mudar.
--   Casos 01-20 desde a 022; 21-27 desde a 024. Os md5 de corpo (16, 18) sao os da 024. O 17 espera o detector e o
--   motivo do motor como estao desde 21/12/2026 (alertas_14c: b6a79aac / 9bb1507c; ver o comentario no caso).
-- NAO e' migracao. Um bloco so: colar o arquivo inteiro (ou executa-lo por `execute` num envelope que
-- calcula o md5 do texto) numa chamada de execute_sql. Ele SEMPRE termina em erro proposital
-- ('SUITE_023 ...'): o placar vem na mensagem e tudo o que ele gravou e' desfeito. Sem DELETE.
-- Fixture fictícia: pk / apollo_person_id / apollo_request_id com prefixo zz-teste-, sem lead, sem
-- people, sem dado pessoal. As linhas reais pending sao neutralizadas DENTRO do bloco (desfeito), para
-- as contagens serem so da fixture. O caso 27 renomeia ob_cold_call_enrich_runs dentro do bloco (trava a
-- tabela por alguns segundos; a busca diaria roda as 13:17 UTC - nao rodar a suite nesse minuto).
-- =============================================================================
do $suite$
declare
  r     text[] := '{}';
  o     text;
  e     text;
  v_j   jsonb;
  v_ok  integer;
  v_b   record;
begin
  -- ponto de partida: nenhuma linha real pending (desfeito no fim)
  update ob_cold_call_phone_enrich set status = 'found', resolved_at = now()
   where status = 'pending' and pk not like 'zz-teste-%';

  insert into ob_cold_call_phone_enrich
         (pk, apollo_person_id, apollo_request_id, status, attempted_at, resolved_at, attempts, credits_est, error_reason)
  values -- A: pedido inteiro pendente ha 3 h (3 pessoas) -> abre o alerta
         ('zz-teste-a1', 'zz-teste-ap-a1', 'zz-teste-req-a', 'pending', now() - interval '3 hours', null, 1, 1, null),
         ('zz-teste-a2', 'zz-teste-ap-a2', 'zz-teste-req-a', 'pending', now() - interval '3 hours', null, 1, 1, null),
         ('zz-teste-a3', 'zz-teste-ap-a3', 'zz-teste-req-a', 'pending', now() - interval '3 hours', null, 1, 1, null),
         -- B: pedido que voltou com 1 omitido, ha 90 min -> nao abre; o fecho pega o b3
         ('zz-teste-b1', 'zz-teste-ap-b1', 'zz-teste-req-b', 'found',     now() - interval '90 minutes', now() - interval '89 minutes', 1, 9, null),
         ('zz-teste-b2', 'zz-teste-ap-b2', 'zz-teste-req-b', 'not_found', now() - interval '90 minutes', now() - interval '89 minutes', 1, 1, null),
         ('zz-teste-b3', 'zz-teste-ap-b3', 'zz-teste-req-b', 'pending',   now() - interval '90 minutes', null, 2, 7, null),
         -- C: pedido que voltou com 1 omitido, mas ha so 30 min -> nao fecha ainda
         ('zz-teste-c1', 'zz-teste-ap-c1', 'zz-teste-req-c', 'found',   now() - interval '30 minutes', now() - interval '29 minutes', 1, 9, null),
         ('zz-teste-c2', 'zz-teste-ap-c2', 'zz-teste-req-c', 'pending', now() - interval '30 minutes', null, 1, 1, null),
         -- D: linha pending sem apollo_request_id, ha 3 h -> conta como pedido proprio
         ('zz-teste-d1', 'zz-teste-ap-d1', null, 'pending', now() - interval '3 hours', null, 1, 1, null),
         -- E: pedido inteiro pendente ha 1 h -> abaixo das 2 h, nao abre
         ('zz-teste-e1', 'zz-teste-ap-e1', 'zz-teste-req-e', 'pending', now() - interval '1 hour', null, 1, 1, null),
         -- F: pedido inteiro pendente ha 8 dias -> fora da janela de 7 dias
         ('zz-teste-f1', 'zz-teste-ap-f1', 'zz-teste-req-f', 'pending', now() - interval '8 days', null, 1, 1, null),
         -- G: a unica outra linha resolvida e' um fecho desta feature -> nao e' prova de retorno
         ('zz-teste-g1', 'zz-teste-ap-g1', 'zz-teste-req-g', 'not_found', now() - interval '150 minutes', now() - interval '2 hours', 1, 1, 'apollo_omitiu'),
         ('zz-teste-g2', 'zz-teste-ap-g2', 'zz-teste-req-g', 'pending',   now() - interval '150 minutes', null, 1, 1, null);

  -- ------------------------------------------------------------------ alerta (ramo 1)
  o := (select string_agg(alert_key || '|' || severity || '|' || notify, ',' order by alert_key)
          from ob_cold_call_enrich_alerts() where alert_key like 'cold_call_enrich:pe%');
  e := 'cold_call_enrich:pedido_sem_retorno|warn|true';
  r := r || ('01 pedido inteiro pendente abre pedido_sem_retorno; a chave pendente_48h nao existe mais: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  o := (select left(detail, 81) from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:pedido_sem_retorno');
  e := '2 pedido(s) de telefone ao Apollo (4 pessoa(s)) sem nenhum retorno ha mais de 2 h';
  r := r || ('02 conta A (3) + D sem request id (1); B, C, E (1 h), F (8 dias) e G fora: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  o := (select (detail like '%nao devolveu nenhum retorno do pedido%webhook%pode ter parado%')::text
          from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:pedido_sem_retorno');
  r := r || ('03 o texto diz que o pedido nao voltou e que o webhook pode ter parado: '
             || case when o = 'true' then 'OK ' else 'FALHOU ' end || coalesce(o, 'null'));

  o := (select count(*)::text from ob_engine_alerts() where alert_key = 'cold_call_enrich:pedido_sem_retorno');
  r := r || ('04 ob_engine_alerts() (ramo 19) entrega a chave nova: '
             || case when o = '1' then 'OK ' else 'FALHOU esperado 1 veio ' end || coalesce(o, 'null'));

  -- ------------------------------------------------------------------ fecho: simulacao
  v_j := ob_cold_call_enrich_fecha_omitidos();   -- sem argumento = dry_run
  o := v_j->>'dry_run' || '|' || (v_j->>'fechados') || '|' || (v_j->>'pedidos') || '|' || (v_j->>'mais_antigo_horas')
       || '|' || (select string_agg(k, ',' order by k) from jsonb_object_keys(v_j) k);
  e := 'true|1|1|1|dry_run,fechados,mais_antigo_horas,pedidos,pendentes_restantes';
  r := r || ('05 simulacao (padrao): 1 omitido (b3) em 1 pedido; so contagens na resposta: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  o := (select status from ob_cold_call_phone_enrich where pk = 'zz-teste-b3');
  r := r || ('06 a simulacao nao grava: '
             || case when o = 'pending' then 'OK ' else 'FALHOU ' end || coalesce(o, 'null'));

  v_j := ob_cold_call_enrich_fecha_omitidos(null);
  r := r || ('07 p_dry_run nulo = simulacao: '
             || case when v_j->>'dry_run' = 'true' and (select status from ob_cold_call_phone_enrich where pk = 'zz-teste-b3') = 'pending'
                     then 'OK ' else 'FALHOU ' end || v_j::text);

  -- ------------------------------------------------------------------ fecho: real
  v_j := ob_cold_call_enrich_fecha_omitidos(false);
  o := v_j->>'dry_run' || '|' || (v_j->>'fechados') || '|' || (v_j->>'pedidos') || '|' || (v_j->>'pendentes_restantes');
  e := 'false|1|1|8';
  r := r || ('08 real: fecha 1 em 1 pedido; restam 8 pendentes (a1, a2, a3, c2, d1, e1, f1, g2): '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  select * into v_b from ob_cold_call_phone_enrich where pk = 'zz-teste-b3';
  o := v_b.status || '|' || v_b.error_reason || '|' || (v_b.resolved_at = now()) || '|'
       || (v_b.attempted_at = now() - interval '90 minutes') || '|' || v_b.attempts || '|' || v_b.credits_est
       || '|' || v_b.apollo_request_id || '|' || v_b.apollo_person_id;
  e := 'not_found|apollo_omitiu|true|true|2|7|zz-teste-req-b|zz-teste-ap-b3';
  r := r || ('09 b3 vira not_found/apollo_omitiu, resolved_at = now(); attempted_at, attempts, credits_est e ids intactos: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  o := (select string_agg(pk || ':' || status || ':' || coalesce(error_reason, '-'), ',' order by pk)
          from ob_cold_call_phone_enrich where pk like 'zz-teste-%' and pk <> 'zz-teste-b3');
  e := 'zz-teste-a1:pending:-,zz-teste-a2:pending:-,zz-teste-a3:pending:-,zz-teste-b1:found:-,zz-teste-b2:not_found:-,'
       || 'zz-teste-c1:found:-,zz-teste-c2:pending:-,zz-teste-d1:pending:-,zz-teste-e1:pending:-,zz-teste-f1:pending:-,'
       || 'zz-teste-g1:not_found:apollo_omitiu,zz-teste-g2:pending:-';
  r := r || ('10 ninguem mais muda: pedido inteiro (A, E, F), 30 min (c2), sem request id (d1), prova so de fecho (g2): '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  v_j := ob_cold_call_enrich_fecha_omitidos(false);
  r := r || ('11 segunda execucao real nao fecha nada (idempotente): '
             || case when v_j->>'fechados' = '0' and v_j->>'pedidos' = '0' and v_j->'mais_antigo_horas' = 'null'::jsonb
                     then 'OK ' else 'FALHOU ' end || v_j::text);

  -- o retorno que chegar atrasado para a linha fechada e' ignorado (o risco registrado)
  v_j := ob_cold_call_phone_apply('[{"evento":"webhook","apollo_person_id":"zz-teste-ap-b3","phone_numbers":[]}]'::jsonb, true);
  o := (v_j->>'ja_resolvidos') || '|' || (v_j->'resultados'->0->>'resultado');
  r := r || ('12 webhook atrasado para a linha fechada = ja_resolvido (nada muda): '
             || case when o = '1|ja_resolvido' then 'OK ' else 'FALHOU ' end || coalesce(o, 'null'));

  -- c2 passa de 1 h: o proximo fecho pega
  update ob_cold_call_phone_enrich set attempted_at = now() - interval '61 minutes' where apollo_request_id = 'zz-teste-req-c';
  v_j := ob_cold_call_enrich_fecha_omitidos(false);
  o := (v_j->>'fechados') || '|' || (select status || ':' || error_reason from ob_cold_call_phone_enrich where pk = 'zz-teste-c2');
  r := r || ('13 o omitido de 30 min e'' fechado quando passa de 1 h: '
             || case when o = '1|not_found:apollo_omitiu' then 'OK ' else 'FALHOU ' end || coalesce(o, 'null'));

  -- o alerta depois do fecho: so A e D; sem eles, nada
  o := (select left(detail, 49) from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:pedido_sem_retorno');
  r := r || ('14 depois do fecho o alerta segue so com A e D: '
             || case when o = '2 pedido(s) de telefone ao Apollo (4 pessoa(s)) s' then 'OK ' else 'FALHOU ' end || coalesce(o, 'null'));
  update ob_cold_call_phone_enrich set status = 'found', resolved_at = now() where pk in ('zz-teste-a1', 'zz-teste-d1');
  o := (select count(*)::text from ob_cold_call_enrich_alerts() where alert_key like 'cold_call_enrich:pe%');
  r := r || ('15 basta 1 retorno no pedido A (e o d1 resolvido) para o alerta sumir: '
             || case when o = '0' then 'OK ' else 'FALHOU ' end || coalesce(o, 'null'));

  -- ------------------------------------------------------------------ corpos e atributos
  o := (select md5(prosrc) || '|' || md5(substr(prosrc, strpos(prosrc, '  -- 2) as duas'))) || '|'
               || md5(left(prosrc, strpos(prosrc, '  -- 1b) ') - 1)) || '|' || provolatile::text
               || '|' || prosecdef || '|' || array_to_string(proconfig, ';') || '|' || pg_get_function_result(oid)
          from pg_proc where oid = 'public.ob_cold_call_enrich_alerts()'::regprocedure);
  e := '84da0f99c5a299ea235a74bb2fe3ea16|6d312256c965b8d2f8df22b3e116d5d3|f6c6a0d3297b0183f096e361f509e368|s|true|search_path=public|'
       || 'TABLE(alert_key text, severity text, title text, detail text, notify boolean)';
  r := r || ('16 alertas: corpo = arquivo 024; ramos 2, 3 e o tratamento de erro = 017 e o trecho ate o ramo 1b = 022 (md5 dos trechos); atributos e assinatura iguais: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  o := (select string_agg(p.proname || ':' || md5(p.prosrc), ',' order by p.proname)
          from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname = 'public'
           and p.proname in ('ob_engine_alerts', 'ob_cold_call_phone_apply', 'ob_cold_call_enrich_candidates', 'ob_alert_motivo'));
  -- ob_engine_alerts e ob_alert_motivo: os do motor DEPOIS da tarefa 13.0 de prd-alertas-acionaveis (alertas_14c, 21/12/2026,
  -- migracao 20261221182055), que pos a peca 20 (OpenRouter) ANTES do ramo 19 e tres ramos novos no motivo. O ramo 19 ficou
  -- byte a byte (a peca 18 de b6a79aac = a peca 17 de 95932fce, conferido na migracao; o caso 04 prova que ele segue
  -- entregando a chave). Historico do md5 do detector aqui: 85efb7fe (06/11) -> 95932fce (alertas_13, 17/11, esta suite
  -- nao foi atualizada entao e passou a falhar por construcao) -> b6a79aac (alertas_14c). A 022/024 nao tocam nenhum dos dois.
  e := 'ob_alert_motivo:9bb1507c18ce91b1462308784859aa86,ob_cold_call_enrich_candidates:ae1876380c23f6f6ee257e10d0a052e5,'
       || 'ob_cold_call_phone_apply:69303fa52f8d245663b5e42ca107a62c,ob_engine_alerts:b6a79aace867cd33bf609561284f8f02';
  r := r || ('17 a 022 e a 024 nao mudam ob_engine_alerts, ob_alert_motivo, ob_cold_call_phone_apply nem ob_cold_call_enrich_candidates: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  o := (select md5(prosrc) || '|' || provolatile::text || '|' || prosecdef || '|' || array_to_string(proconfig, ';')
               || '|' || has_function_privilege('anon', oid, 'execute') || '|' || has_function_privilege('authenticated', oid, 'execute')
               || '|' || has_function_privilege('service_role', oid, 'execute') || '|' || pg_get_function_identity_arguments(oid)
          from pg_proc where oid = 'public.ob_cold_call_enrich_fecha_omitidos(boolean)'::regprocedure);
  e := '0bfb6be72f33d3ebdb336eef286504a9|v|true|search_path=public|false|false|true|p_dry_run boolean';
  r := r || ('18 fecho: corpo = arquivo 024, security definer, so service_role executa: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  o := (select schedule || '|' || active || '|' || command || '|' || username
          from cron.job where jobname = 'ob_cold_call_enrich_omitidos');
  e := '41 * * * *|true|select public.ob_cold_call_enrich_fecha_omitidos(false)|postgres';
  r := r || ('19 cron de hora em hora no minuto 41, chamada real: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  o := (select string_agg(jobname, ',' order by jobname) from cron.job
         where schedule like '41 %' or schedule like '41,%' or schedule like '%,41 %' or schedule like '%,41,%');
  r := r || ('20 nenhum outro cron declara o minuto 41 literal (o ob_tick_linkedin, 1-59/2, roda no 41 e nao toca esta tabela): '
             || case when o = 'ob_cold_call_enrich_omitidos' then 'OK ' else 'FALHOU ' end || coalesce(o, 'null'));

  -- ------------------------------------------------------------------ 024: vigia do fecho, prova de retorno, casos do review (m6)
  -- ponto de partida desta parte: o pedido A inteiro resolvido (sobram pendentes e1 de 1 h, f1 de 8 dias, g2)
  update ob_cold_call_phone_enrich set status = 'found', resolved_at = now() where apollo_request_id = 'zz-teste-req-a';

  -- H: pedido de UMA pessoa, omitida, ha 3 h. Indistinguivel de webhook parado: abre pedido_sem_retorno (D4)
  insert into ob_cold_call_phone_enrich
         (pk, apollo_person_id, apollo_request_id, status, attempted_at, resolved_at, attempts, credits_est, error_reason)
  values ('zz-teste-h1', 'zz-teste-ap-h1', 'zz-teste-req-h', 'pending', now() - interval '3 hours', null, 1, 1, null);
  o := (select left(detail, 81) from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:pedido_sem_retorno')
       || '|' || (ob_cold_call_enrich_fecha_omitidos(true)->>'fechados');
  e := '1 pedido(s) de telefone ao Apollo (1 pessoa(s)) sem nenhum retorno ha mais de 2 h|0';
  r := r || ('21 pedido de uma pessoa so, omitida: abre pedido_sem_retorno (G, E e F fora) e o fecho nao o toca: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  -- I: pedido que voltou, omitido ha 4 h (o fecho ja devia ter fechado) -> abre fecho_omitidos_parado
  insert into ob_cold_call_phone_enrich
         (pk, apollo_person_id, apollo_request_id, status, attempted_at, resolved_at, attempts, credits_est, error_reason)
  values ('zz-teste-i1', 'zz-teste-ap-i1', 'zz-teste-req-i', 'found',   now() - interval '4 hours', now() - interval '4 hours' + interval '10 seconds', 1, 9, null),
         ('zz-teste-i2', 'zz-teste-ap-i2', 'zz-teste-req-i', 'pending', now() - interval '4 hours', null, 1, 1, null);
  o := (select alert_key || '|' || severity || '|' || notify || '|' || left(detail, 26) || '|'
               || (detail like '%cron ob_cold_call_enrich_omitidos%')
          from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:fecho_omitidos_parado');
  e := 'cold_call_enrich:fecho_omitidos_parado|warn|true|1 pessoa(s) em 1 pedido(s)|true';
  r := r || ('22 omitido de 4 h num pedido que voltou: abre fecho_omitidos_parado e o texto aponta o cron: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  -- J: omitido de 2 h (o fecho ainda pode estar no prazo) -> nao entra no vigia
  insert into ob_cold_call_phone_enrich
         (pk, apollo_person_id, apollo_request_id, status, attempted_at, resolved_at, attempts, credits_est, error_reason)
  values ('zz-teste-j1', 'zz-teste-ap-j1', 'zz-teste-req-j', 'found',   now() - interval '2 hours', now() - interval '2 hours' + interval '10 seconds', 1, 9, null),
         ('zz-teste-j2', 'zz-teste-ap-j2', 'zz-teste-req-j', 'pending', now() - interval '2 hours', null, 1, 1, null);
  o := (select left(detail, 26) from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:fecho_omitidos_parado');
  r := r || ('23 omitido de 2 h nao entra no vigia (3 h): '
             || case when o = '1 pessoa(s) em 1 pedido(s)' then 'OK ' else 'FALHOU ' end || coalesce(o, 'null'));

  -- G com 3 linhas (uma apollo_omitiu + duas pending) e K (irma fechada a mao, com motivo), ha 5 h e 4 h
  update ob_cold_call_phone_enrich set attempted_at = now() - interval '5 hours' where apollo_request_id = 'zz-teste-req-g';
  insert into ob_cold_call_phone_enrich
         (pk, apollo_person_id, apollo_request_id, status, attempted_at, resolved_at, attempts, credits_est, error_reason)
  values ('zz-teste-g3', 'zz-teste-ap-g3', 'zz-teste-req-g', 'pending',   now() - interval '5 hours', null, 1, 1, null),
         ('zz-teste-k1', 'zz-teste-ap-k1', 'zz-teste-req-k', 'not_found', now() - interval '4 hours', now() - interval '1 hour', 1, 1, 'fechado_a_mao'),
         ('zz-teste-k2', 'zz-teste-ap-k2', 'zz-teste-req-k', 'pending',   now() - interval '4 hours', null, 1, 1, null);
  o := (select left(detail, 26) from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:fecho_omitidos_parado')
       || '|' || (select count(*)::text from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:pedido_sem_retorno'
                     and detail like '1 pedido(s)%');
  e := '4 pessoa(s) em 3 pedido(s)|1';
  r := r || ('24 o vigia ve i2, g2, g3 e k2 (irma resolvida de qualquer jeito); G e K nao sao pedido inteiro: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  v_j := ob_cold_call_enrich_fecha_omitidos(true);
  o := (v_j->>'dry_run') || '|' || (v_j->>'fechados') || '|' || (v_j->>'pedidos');
  r := r || ('25 prova de retorno = error_reason nulo: a simulacao fecha i2 e j2, nao g2/g3 (irma apollo_omitiu) nem k2 (irma fechado_a_mao): '
             || case when o = 'true|2|2' then 'OK ' else 'FALHOU esperado true|2|2 veio ' end || coalesce(o, 'null'));

  v_j := ob_cold_call_enrich_fecha_omitidos(false);
  o := (v_j->>'fechados') || '|'
       || (select string_agg(pk || ':' || status || ':' || coalesce(error_reason, '-'), ',' order by pk)
             from ob_cold_call_phone_enrich where pk in ('zz-teste-g2', 'zz-teste-g3', 'zz-teste-i2', 'zz-teste-j2', 'zz-teste-k2'))
       || '|' || (select left(detail, 26) from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:fecho_omitidos_parado');
  e := '2|zz-teste-g2:pending:-,zz-teste-g3:pending:-,zz-teste-i2:not_found:apollo_omitiu,zz-teste-j2:not_found:apollo_omitiu,'
       || 'zz-teste-k2:pending:-|3 pessoa(s) em 2 pedido(s)';
  r := r || ('26 fecho real: i2 e j2 fechados; g2, g3 e k2 ficam pending e seguem no vigia (2 pedidos): '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  -- a checagem que falha (tabela de execucoes some dentro do bloco): os ramos 1 e 1b que ja sairam ficam
  alter table ob_cold_call_enrich_runs rename to zz_teste_runs_fora;
  o := (select string_agg(alert_key, ',' order by alert_key) from ob_cold_call_enrich_alerts()) || '|'
       || (select (count(*) > 0)::text from ob_engine_alerts() where alert_key = 'cold_call_enrich:checagem_falhou');
  alter table zz_teste_runs_fora rename to ob_cold_call_enrich_runs;
  e := 'cold_call_enrich:checagem_falhou,cold_call_enrich:fecho_omitidos_parado,cold_call_enrich:pedido_sem_retorno|true';
  r := r || ('27 checagem que falha no ramo 2: devolve checagem_falhou junto dos ramos 1 e 1b, e ob_engine_alerts() segue respondendo: '
             || case when o is not distinct from e then 'OK ' else 'FALHOU esperado ' || e || ' veio ' end || coalesce(o, 'null'));

  v_ok := (select count(*) from unnest(r) x where x like '%: OK %');
  raise exception 'SUITE_023 % de % OK || %', v_ok, cardinality(r), array_to_string(r, ' || ');
end
$suite$;
