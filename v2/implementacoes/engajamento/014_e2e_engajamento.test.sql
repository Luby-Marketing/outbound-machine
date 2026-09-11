-- =============================================================================
-- 014_e2e_engajamento.test.sql — E2E de sistema da tarefa 10.0
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- O QUE ESTA SUITE PROVA, e por que ela existe mesmo com 9 suites verdes antes dela:
-- cada suite anterior prova UMA peca. Esta prova a COMPOSICAO, na ordem em que a
-- skill /engajamento opera e o motor executa:
--
--   criar -> carregar (supressao) -> resumo -> ativar -> tick(varredura)
--   -> [o que a ob-eng-scan-posts grava] -> tick(reacao) -> [o que a unipile-push
--   grava, montado a partir do CORPO QUE O TICK ENFILEIROU] -> status/saude
--   -> desfazer (recusa) -> alertas -> editar -> parar -> religar -> encerrar
--
-- >>> O ELO QUE NENHUMA SUITE TINHA. A escrita do ledger aqui NAO usa fixture: ela
-- le o corpo real que o ob_eng_tick colocou em net.http_request_queue e chama a
-- ob_eng_record_action com o MESMO mapeamento da unipile-push (recordEng). E a
-- licao do contrato #77 aplicada ao sistema inteiro: se o tick parar de mandar
-- post_url, account_id ou reaction_type, a lista de remocao manual quebra AQUI.
-- Os dois saltos HTTP (edge de varredura e edge de reacao) sao os unicos pontos
-- simulados — e o formato do que eles gravam foi copiado do codigo de producao
-- (upsertCandidate / recordScreenedOut / recordEng), nao inventado.
--
-- >>> RELOGIO FIXO SEM RELOGIO FALSO. ob_li_in_window le now(). Como na suite da
-- 8.0, o fuso do mercado sintetico e escolhido para a hora local ser SEMPRE 14h, e
-- o mercado "fechado" tem janela 0h-1h. A suite da o mesmo resultado a qualquer
-- hora do dia e em qualquer dia da semana (days_mon_fri=false).
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO (o placar). O `raise` aborta a transacao:
-- nada fica gravado e — porque net.http_post e transacional (#51) — nenhuma chamada
-- sai para a Unipile nem para o Discord.
-- >>> RECUSA IMPRIMIR O PLACAR se nao rodarem exatamente c_total asercoes (#48).
-- >>> RECUSA RODAR com rotina `active` no banco (#60) ou com o tick do cron em
-- andamento (o advisory lock e tomado no inicio e segurado ate o fim). Por isso
-- NAO rode esta suite ao mesmo tempo que a 009 ou a 010, que tambem chamam o tick.
-- >>> CENARIO 100% SINTETICO: dois mercados, duas contas, seis leads. Lida da
-- producao: uma empresa de block_company. A ultima asercao prova, por md5, que
-- nenhuma linha do ledger de producao mudou.
-- =============================================================================
do $suite$
declare
  c_total constant int := 45;
  c_a     constant text := '_e2e_a';
  c_b     constant text := '_e2e_b';
  c_c     constant text := '_e2e_c';   -- aberta e FORA de rotina: forca o caminho por conta no tick (m1)
  v_off int; v_tz text; v_hoje date;
  v_bc_dom text; v_bc_name text;
  l_ana   uuid := gen_random_uuid(); l_bruno uuid := gen_random_uuid();
  l_carla uuid := gen_random_uuid(); l_dora  uuid := gen_random_uuid();
  l_eva   uuid := gen_random_uuid(); l_fabi  uuid := gen_random_uuid();
  v_leads uuid[];
  v_r uuid;
  t_ana uuid; t_bruno uuid; t_carla uuid; t_fabi uuid;
  acc_ana text; acc_bruno text; acc_carla text; acc_fabi text;
  v_j jsonb; v_j2 jsonb; v_dry jsonb; v_res jsonb;
  v_q bigint; v_q_evt bigint;
  v_n int; v_n2 int; v_n3 int; v_cap int;
  v_txt text; v_txt2 text; v_ts timestamptz; v_ts2 timestamptz;
  v_num numeric; v_num2 numeric;
  v_md5_prod text; v_md5_prod2 text; v_md5a text; v_md5b text;
  rec record;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _e2e_res(name text, ok boolean, detail text) on commit drop;
  delete from _e2e_res;
  create temporary table if not exists _e2e_push(body jsonb) on commit drop;
  delete from _e2e_push;

  -- ============================ GUARDAS ===================================
  select count(*) into v_n from public.ob_eng_routines where status = 'active';
  if v_n <> 0 then
    raise exception 'AMBIENTE IMPROPRIO: % rotina(s) ATIVAS. O E2E mede contadores globais do tick.', v_n;
  end if;
  -- o mesmo lock do ob_eng_tick (#64). Tomado aqui, ele e reentrante para as chamadas
  -- da suite e faz o tick do cron (inerte, sem rotina ativa) pular uma vez — em vez de
  -- a suite receber `tick_em_andamento` no meio e medir errado.
  if not pg_try_advisory_xact_lock(hashtext('ob_eng_tick')) then
    raise exception 'AMBIENTE IMPROPRIO: o tick do cron esta rodando agora. Rode de novo em alguns segundos.';
  end if;

  -- linha de base do ledger de PRODUCAO (asercao 45)
  select md5(coalesce(string_agg(id::text || status || post_id || coalesce(post_url,'')
                                 || coalesce(reacted_at::text,''), ',' order by id), ''))
    into v_md5_prod from public.ob_eng_actions;

  -- ============================== SETUP ===================================
  v_off := 14 - extract(hour from now() at time zone 'UTC')::int;
  v_tz  := case when v_off = 0 then 'UTC'
                when v_off > 0 then 'Etc/GMT-' || v_off::text
                else 'Etc/GMT+' || (-v_off)::text end;
  if extract(hour from now() at time zone v_tz)::int <> 14 then
    raise exception 'SETUP: o fuso % nao da hora local 14', v_tz;
  end if;
  v_hoje := (now() at time zone v_tz)::date;

  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values ('_e2eopen', v_tz, 9, 18, false, true),   -- aberto: 14h esta entre 9h e 18h
         ('_e2eshut', v_tz, 0,  1, false, true);   -- fechado: 14h esta fora de 0h-1h

  insert into public.li_senders (unipile_account_id, display_name, market, active, daily_react_cap)
  values (c_a, 'E2E Alfa', '_e2eopen', true, 80),
         (c_b, 'E2E Beta', '_e2eopen', true, 80),
         (c_c, 'E2E Gama', '_e2eopen', true, 80);
  -- #61/#94: sem balde de leitura semeado a conta nunca varre.
  update public.li_senders
     set read_tokens = 20, read_tokens_max = 20, read_refill_per_hour = 60, read_tokens_refilled_at = now()
   where unipile_account_id in (c_a, c_b);

  select company_name, domain_norm into v_bc_name, v_bc_dom
    from public.block_company where blocked and domain_norm is not null
   order by company_name limit 1;
  if v_bc_dom is null then raise exception 'SETUP: precisa de 1 empresa bloqueada com dominio'; end if;

  -- o cenario da 10.1: dois leads normais, um sem posts, um de empresa bloqueada, um
  -- que ja respondeu — e a Fabi, que entra depois por edicao (RF-12).
  insert into public.ob_leads (id, first_name, last_name, email, linkedin_url, company, created_at) values
   (l_ana,  'Ana',  'E2E', '_e2e_ana@teste.invalid',   'https://www.linkedin.com/in/_e2e_ana',   'E2E Corp', now() - interval '50 hours'),
   (l_bruno,'Bruno','E2E', '_e2e_bruno@teste.invalid', 'https://www.linkedin.com/in/_e2e_bruno', 'E2E Corp', now() - interval '49 hours'),
   (l_carla,'Carla','E2E', '_e2e_carla@teste.invalid', 'https://www.linkedin.com/in/_e2e_carla', 'E2E Corp', now() - interval '48 hours'),
   (l_dora, 'Dora', 'E2E', '_e2e_dora@' || v_bc_dom,   'https://www.linkedin.com/in/_e2e_dora',  'E2E Bloq', now() - interval '47 hours'),
   (l_eva,  'Eva',  'E2E', '_e2e_eva@teste.invalid',   'https://www.linkedin.com/in/_e2e_eva',   'E2E Corp', now() - interval '46 hours'),
   (l_fabi, 'Fabi', 'E2E', '_e2e_fabi@teste.invalid',  'https://www.linkedin.com/in/_e2e_fabi',  'E2E Corp', now() - interval '45 hours');
  -- "ja respondeu" pela fonte mais fragil (#34: lead_id e TEXT).
  insert into public.messages_received (lead_id, reply_key) values (l_eva::text, '_e2e_reply');
  v_leads := array[l_ana, l_bruno, l_carla, l_dora, l_eva];

  -- ============ BLOCO 1 — criar: nasce parada e independente (RF-01/02) =====
  -- backfill 3, e nao o default 1: a edge (pickPosts) guarda os posts NOVOS + os N mais
  -- recentes ANTERIORES a entrada do lead, e todo post deste cenario e anterior (now() e
  -- fixo na transacao). Com 1, a edge real nunca gravaria a 2a publicacao da Ana nem a
  -- reprovada do Bruno: o fixture divergiria do produtor (review da 10.0, M1; #77).
  v_j := public.ob_eng_create_routine(p_name := '_e2e_piloto', p_market := '_e2eopen',
           p_reaction_type := 'linkedin_like', p_duration_days := 7, p_accounts := array[c_a, c_b],
           p_max_per_lead := 3, p_max_per_lead_per_day := 1, p_screen_enabled := true,
           p_backfill_recent := 3, p_source_campaign_id := null, p_created_by := 'E2E 10.0',
           p_dry_run := true);
  select count(*) into v_n from public.ob_eng_routines where name = '_e2e_piloto';
  insert into _e2e_res values ('01 criar simulado nao escreve nada',
    v_n = 0 and (v_j->>'ok') = 'true', format('linhas=%s ok=%s', v_n, v_j->>'ok'));

  v_j := public.ob_eng_create_routine(p_name := '_e2e_piloto', p_market := '_e2eopen',
           p_reaction_type := 'linkedin_like', p_duration_days := 7, p_accounts := array[c_a, c_b],
           p_max_per_lead := 3, p_max_per_lead_per_day := 1, p_screen_enabled := true,
           p_backfill_recent := 3, p_source_campaign_id := null, p_created_by := 'E2E 10.0',
           p_dry_run := false);
  v_r := (v_j->>'routine_id')::uuid;
  select count(*) into v_n from public.ob_eng_accounts where routine_id = v_r and is_active;
  select status, starts_at into v_txt, v_ts from public.ob_eng_routines where id = v_r;
  insert into _e2e_res values ('02 a rotina nasce PARADA, sem inicio, sem campanha e com as 2 contas (RF-02)',
    v_txt = 'paused' and v_ts is null and v_n = 2
      and (select source_campaign_id from public.ob_eng_routines where id = v_r) is null,
    format('%s starts_at=%s contas=%s', v_txt, v_ts, v_n));

  -- ======= BLOCO 2 — carregar: supressao e numero honesto (RF-03/09/16) =====
  v_j := public.ob_eng_load_targets(v_r, v_leads, true);
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r;
  insert into _e2e_res values ('03 carga simulada: 5 entram, 3 elegiveis, bloqueio e resposta de fora, nada gravado',
    v_n = 0 and (v_j->>'entrada')::int = 5 and (v_j->>'criados')::int = 3
      and (v_j->>'suprimidos_total')::int = 2
      and (v_j#>>'{suprimidos,empresa_bloqueada}')::int = 1
      and (v_j#>>'{suprimidos,ja_respondeu}')::int = 1
      and exists (select 1 from jsonb_array_elements(v_j->'empresas_bloqueadas') e
                   where e->>'company_name' = v_bc_name),
    format('gravados=%s entrada=%s criados=%s sup=%s', v_n, v_j->>'entrada', v_j->>'criados', v_j->>'suprimidos'));

  v_j2 := public.ob_eng_load_targets(v_r, v_leads, false);
  select id, assigned_account_id into t_ana,   acc_ana   from public.ob_eng_targets where routine_id = v_r and lead_id = l_ana;
  select id, assigned_account_id into t_bruno, acc_bruno from public.ob_eng_targets where routine_id = v_r and lead_id = l_bruno;
  select id, assigned_account_id into t_carla, acc_carla from public.ob_eng_targets where routine_id = v_r and lead_id = l_carla;
  select count(*) into v_n  from public.ob_eng_targets where routine_id = v_r and status = 'active';
  select count(*) into v_n2 from public.ob_eng_targets where routine_id = v_r and lead_id in (l_dora, l_eva);
  insert into _e2e_res values ('04 simulado = real, e os suprimidos NAO recebem alvo (10.1/RF-09)',
    (v_j->>'criados')::int = (v_j2->>'criados')::int and v_n = 3 and v_n2 = 0,
    format('simulou=%s aplicou=%s ativos=%s suprimidos_com_alvo=%s', v_j->>'criados', v_j2->>'criados', v_n, v_n2));

  select count(distinct t.assigned_account_id),
         count(*) filter (where not exists (select 1 from public.ob_eng_accounts ea
                                             where ea.routine_id = v_r and ea.unipile_account_id = t.assigned_account_id
                                               and ea.is_active))
    into v_n, v_n2 from public.ob_eng_targets t where t.routine_id = v_r;
  select coalesce(sum((d->>'nesta_rotina')::int), 0) into v_n3 from jsonb_array_elements(v_j2->'distribuicao') d;
  insert into _e2e_res values ('05 rodizio usa as duas contas, toda conta e da rotina e a divisao soma 3 (RF-06)',
    v_n = 2 and v_n2 = 0 and v_n3 = 3, format('contas=%s fora=%s soma=%s', v_n, v_n2, v_n3));

  -- ============= BLOCO 3 — resumo de seguranca e ativacao (RF-16) ===========
  v_j := public.ob_eng_activate(v_r, true);
  v_res := v_j->'resumo';
  select status into v_txt from public.ob_eng_routines where id = v_r;
  insert into _e2e_res values ('06 o resumo e simulacao: traz pessoas, contas, irreversibilidade e alcance, e NAO ativa',
    v_txt = 'paused' and (v_j->>'aplicou') = 'false'
      and (v_res->>'alvos_ativos')::int = 3 and jsonb_array_length(v_res->'contas') = 2
      and (v_res->>'irreversivel') = 'true' and length(coalesce(v_res->>'aviso_irreversibilidade','')) > 60
      and (v_j#>>'{capacidade,alvos_alcancaveis_estimado}') is not null,
    format('%s aplicou=%s alvos=%s', v_txt, v_j->>'aplicou', v_res->>'alvos_ativos'));

  select count(*) into v_q_evt from net.http_request_queue
   where url like '%/functions/v1/ob-engine-alert'
     and convert_from(body, 'UTF8')::jsonb = jsonb_build_object('mode', 'event');
  v_j := public.ob_eng_activate(v_r, false);
  select status, starts_at into v_txt, v_ts from public.ob_eng_routines where id = v_r;
  select count(*) into v_n from public.ob_alert_log
   where alert_key = 'eng_lifecycle:activated:' || v_r::text and transition = 'fired' and posted_at is null;
  select count(*) into v_n2 from net.http_request_queue
   where url like '%/functions/v1/ob-engine-alert'
     and convert_from(body, 'UTF8')::jsonb = jsonb_build_object('mode', 'event');
  insert into _e2e_res values ('07 depois do "sim": no ar, com inicio, e o embed de ciclo de vida enfileirado (8.0)',
    v_txt = 'active' and v_ts is not null and v_n = 1 and v_n2 - v_q_evt = 1,
    format('%s starts_at=%s log=%s fila=+%s', v_txt, v_ts, v_n, v_n2 - v_q_evt));

  -- ============ BLOCO 4 — tick: a varredura sai para os 3 alvos =============
  select coalesce(max(id), 0) into v_q from net.http_request_queue;
  v_j := public.ob_eng_tick(false, 50, false);
  select count(*),
         count(*) filter (where (convert_from(q.body, 'UTF8')::jsonb->>'target_id')::uuid in (t_ana, t_bruno, t_carla)),
         count(*) filter (where length(coalesce(q.headers->>'x-li-secret', '')) > 0)
    into v_n, v_n2, v_n3
    from net.http_request_queue q
   where q.id > v_q and q.url like '%/functions/v1/ob-eng-scan-posts'
     and convert_from(q.body, 'UTF8') like '%' || v_r::text || '%';
  insert into _e2e_res values ('08 tick dispara 3 varreduras, so para os alvos, com o segredo no header',
    (v_j->>'scan_fired')::int = 3 and (v_j->>'react_fired')::int = 0 and v_n = 3 and v_n2 = 3 and v_n3 = 3,
    format('scan=%s react=%s fila=%s alvos=%s segredo=%s', v_j->>'scan_fired', v_j->>'react_fired', v_n, v_n2, v_n3));

  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r and locked_at is not null;
  select sum(read_tokens) into v_num from public.li_senders where unipile_account_id in (c_a, c_b);
  insert into _e2e_res values ('09 varrer trava o alvo e gasta o balde de LEITURA da conta (#61), 1 por alvo',
    v_n = 3 and v_num between 36.99 and 37.01, format('travados=%s tokens=%s', v_n, v_num));

  -- ======= o que a ob-eng-scan-posts grava (upsertCandidate/recordScreenedOut) ======
  -- Ana: 2 publicacoes aprovadas pela triagem. Bruno: 1 aprovada e 1 reprovada.
  -- Carla: nenhuma publicacao (sentinela no_posts, RF-15).
  insert into public.ob_eng_post_candidates
    (routine_id, target_id, lead_id, post_id, post_url, posted_at, post_summary,
     screen_safe, screen_reason, screened_at, screen_model, screen_source)
  values
    (v_r, t_ana,   l_ana,   'urn:li:activity:e2eana1',   'https://www.linkedin.com/feed/update/urn:li:activity:e2eana1/',
     now() - interval '3 hours',  'lancamento de produto', true, null, now(), 'openai/gpt-4o-mini', 'llm'),
    (v_r, t_ana,   l_ana,   'urn:li:activity:e2eana2',   'https://www.linkedin.com/feed/update/urn:li:activity:e2eana2/',
     now() - interval '26 hours', 'evento do setor',       true, null, now(), 'openai/gpt-4o-mini', 'llm'),
    (v_r, t_bruno, l_bruno, 'urn:li:activity:e2ebruno1', 'https://www.linkedin.com/feed/update/urn:li:activity:e2ebruno1/',
     now() - interval '4 hours',  'vaga aberta',           true, null, now(), 'openai/gpt-4o-mini', 'llm');
  perform public.ob_eng_record_action(
    p_routine_id := v_r, p_target_id := t_bruno, p_lead_id := l_bruno, p_account_id := acc_bruno,
    p_post_id := 'urn:li:activity:e2ebruno2', p_outcome := 'screened_out', p_reaction_type := null,
    p_post_url := 'https://www.linkedin.com/feed/update/urn:li:activity:e2ebruno2/',
    p_post_summary := 'opiniao politica', p_screen_safe := false, p_screen_reason := 'politica',
    p_payload := jsonb_build_object('source', 'ob-eng-scan-posts'));
  insert into public.ob_eng_post_candidates
    (routine_id, target_id, lead_id, post_id, post_url, posted_at, post_summary,
     screen_safe, screen_reason, screened_at, screen_model, screen_source)
  values (v_r, t_bruno, l_bruno, 'urn:li:activity:e2ebruno2', 'https://www.linkedin.com/feed/update/urn:li:activity:e2ebruno2/',
          now() - interval '5 hours', 'opiniao politica', false, 'politica', now(), 'openai/gpt-4o-mini', 'llm');
  update public.ob_eng_targets set locked_at = null, next_poll_at = now() + interval '21 hours'
   where id in (t_ana, t_bruno);
  update public.ob_eng_targets set locked_at = null, error_reason = 'no_posts', next_poll_at = now() + interval '21 hours'
   where id = t_carla;

  -- ============ BLOCO 5 — janela (RF-08), simulacao = real, reacao ==========
  update public.li_senders set market = '_e2eshut' where unipile_account_id in (c_a, c_b);
  select coalesce(max(id), 0) into v_q from net.http_request_queue;
  v_j := public.ob_eng_tick(false, 50, false);
  select count(*) into v_n from net.http_request_queue
   where id > v_q and convert_from(body, 'UTF8') like '%' || v_r::text || '%';
  select count(*) into v_n2 from public.ob_eng_targets where routine_id = v_r and locked_at is not null;
  -- a conta _e2e_c (aberta, fora de rotina) impede a saida antecipada do tick (#66): o
  -- caminho medido e SEMPRE o por conta, a qualquer hora do dia, e as 3 publicacoes
  -- aprovadas sao puladas porque a janela e da CONTA (#54) - nao porque o banco inteiro
  -- esta fora do horario (review da 10.0, m1).
  insert into _e2e_res values ('10 contas fora do horario: nenhuma reacao, nada enfileirado, nada travado (RF-08)',
    (v_j->>'react_fired')::int = 0 and v_n = 0 and v_n2 = 0
      and not coalesce((v_j->>'fora_da_janela')::boolean, false) and (v_j->>'skipped_window')::int = 3,
    format('react=%s fila=%s travados=%s fora=%s skip_win=%s', v_j->>'react_fired', v_n, v_n2,
           v_j->>'fora_da_janela', v_j->>'skipped_window'));
  update public.li_senders set market = '_e2eopen' where unipile_account_id in (c_a, c_b);

  select coalesce(sum(react_reserved_count), 0) into v_n3 from public.li_senders where unipile_account_id in (c_a, c_b);
  select coalesce(max(id), 0) into v_q from net.http_request_queue;
  v_dry := public.ob_eng_tick(true, 50, false);
  select count(*) into v_n from net.http_request_queue
   where id > v_q and convert_from(body, 'UTF8') like '%' || v_r::text || '%';
  select count(*) into v_n2 from public.ob_eng_targets where routine_id = v_r and locked_at is not null;
  select coalesce(sum(react_reserved_count), 0) into v_cap from public.li_senders where unipile_account_id in (c_a, c_b);
  insert into _e2e_res values ('11 tick simulado na janela: diz 2 reacoes e nao enfileira, nao trava, nao reserva (#55)',
    (v_dry->>'react_fired')::int = 2 and v_n = 0 and v_n2 = 0 and v_cap = v_n3,
    format('react=%s fila=%s travados=%s reservas %s->%s', v_dry->>'react_fired', v_n, v_n2, v_n3, v_cap));

  select coalesce(max(id), 0) into v_q from net.http_request_queue;
  v_j := public.ob_eng_tick(false, 50, false);
  insert into _e2e_push
  select convert_from(q.body, 'UTF8')::jsonb from net.http_request_queue q
   where q.id > v_q and q.url like '%/functions/v1/unipile-push'
     and convert_from(q.body, 'UTF8') like '%' || v_r::text || '%';
  select count(*),
         count(*) filter (where body->>'lead_id' = l_ana::text),
         count(*) filter (where body->>'post_id' = 'urn:li:activity:e2ebruno2' or body->>'lead_id' = l_carla::text)
    into v_n, v_n2, v_n3 from _e2e_push;
  insert into _e2e_res values ('12 real = simulado (2); Ana recebe 1 apesar de 2 aprovadas; reprovado e sem-post nao saem',
    (v_j->>'react_fired')::int = (v_dry->>'react_fired')::int and v_n = 2 and v_n2 = 1 and v_n3 = 0,
    format('real=%s simulado=%s corpos=%s ana=%s indevidos=%s', v_j->>'react_fired', v_dry->>'react_fired', v_n, v_n2, v_n3));

  select count(*) into v_n
    from _e2e_push p
    join public.ob_eng_targets t on t.id = (p.body->>'target_id')::uuid
    join public.ob_eng_post_candidates c on c.target_id = t.id and c.post_id = p.body->>'post_id'
   where p.body->>'action' = 'react'
     and p.body->>'account_id' = t.assigned_account_id
     and p.body->>'post_url' = c.post_url and c.post_url is not null
     and p.body->>'reaction_type' = 'linkedin_like'
     and p.body->>'routine_id' = v_r::text and p.body->>'lead_id' = t.lead_id::text;
  insert into _e2e_res values ('13 o corpo leva a conta FIXA do lead e o endereco da publicacao (RF-06, #77)',
    v_n = 2, format('corpos completos=%s de 2', v_n));

  select t.status, t.error_reason into v_txt, v_txt2 from public.ob_eng_targets t where t.id = t_carla;
  insert into _e2e_res values ('14 lead sem publicacao: o tick nao mexe nele (segue ativo, sentinela preservada) e a rotina segue no ar (RF-15)',
    v_txt = 'active' and v_txt2 = 'no_posts'
      and (select status from public.ob_eng_routines where id = v_r) = 'active',
    format('%s/%s', v_txt, v_txt2));

  -- a unipile-push recebe o corpo e grava — MESMO mapeamento do recordEng('reacted')
  for rec in select body from _e2e_push loop
    perform public.ob_eng_record_action(
      p_routine_id    := (rec.body->>'routine_id')::uuid,
      p_target_id     := (rec.body->>'target_id')::uuid,
      p_lead_id       := (rec.body->>'lead_id')::uuid,
      p_account_id    := rec.body->>'account_id',
      p_post_id       := rec.body->>'post_id',
      p_outcome       := 'reacted',
      p_reaction_type := coalesce(rec.body->>'reaction_type', 'linkedin_like'),
      p_post_url      := rec.body->>'post_url',
      p_post_summary  := rec.body->>'post_summary',
      p_payload       := jsonb_build_object('api', 'v1', 'http', 201));
  end loop;
  select count(*) filter (where status = 'reacted'),
         count(*) filter (where status = 'reacted' and post_id like 'urn:li:%' and post_url is not null
                                and reacted_at is not null and unipile_account_id is not null),
         count(*) filter (where status = 'screened_out')
    into v_n, v_n2, v_n3 from public.ob_eng_actions where routine_id = v_r;
  insert into _e2e_res values ('15 o ledger nasce do corpo enfileirado: 2 reacoes completas + 1 reprovada',
    v_n = 2 and v_n2 = 2 and v_n3 = 1, format('reacted=%s completas=%s screened_out=%s', v_n, v_n2, v_n3));

  select count(*) filter (where event_type = 'li_post_reacted'),
         count(*) filter (where event_type = 'li_post_screened'),
         count(*) filter (where event_type = 'li_react_failed')
    into v_n, v_n2, v_n3 from public.ob_eng_events where routine_id = v_r;
  insert into _e2e_res values ('16 o log append-only acompanha: 2 reagidos, 1 triado, 0 falhas',
    v_n = 2 and v_n2 = 1 and v_n3 = 0, format('%s/%s/%s', v_n, v_n2, v_n3));

  -- ================ BLOCO 6 — tetos com relogio fixo (RF-07) ================
  update public.ob_eng_targets set locked_at = null where routine_id = v_r;
  select coalesce(max(id), 0) into v_q from net.http_request_queue;
  v_j := public.ob_eng_tick(false, 50, false);
  select count(*) into v_n from net.http_request_queue
   where id > v_q and url like '%/unipile-push' and convert_from(body, 'UTF8') like '%' || v_r::text || '%';
  -- lado positivo (review da 10.0, m4): o zero acima tem de ser da regra de 1 por pessoa por
  -- DIA. Com a reacao da Ana recuada 24h (so nesta transacao), a 2a publicacao dela volta a
  -- ser elegivel. O recuo e desfeito logo em seguida: sem isso, os ticks REAIS dos blocos
  -- seguintes disparariam para ela e mediriam outra coisa.
  update public.ob_eng_actions set reacted_at = reacted_at - interval '24 hours'
   where routine_id = v_r and lead_id = l_ana and status = 'reacted';
  v_dry := public.ob_eng_tick(true, 50, false);
  select count(*) into v_n2 from tmp_eng_react where target_id = t_ana;
  update public.ob_eng_actions set reacted_at = reacted_at + interval '24 hours'
   where routine_id = v_r and lead_id = l_ana and status = 'reacted';
  insert into _e2e_res values ('17 mesmo dia a 2a publicacao da Ana NAO sai, e sai quando a reacao dela e de ontem (1 por pessoa por dia)',
    (v_j->>'react_fired')::int = 0 and v_n = 0 and (v_dry->>'react_fired')::int = 1 and v_n2 = 1,
    format('react=%s fila=%s | reacao de ontem: react=%s ana_no_lote=%s', v_j->>'react_fired', v_n, v_dry->>'react_fired', v_n2));

  -- Carla publicou: a varredura seguinte grava o candidato e limpa a sentinela (#4).
  insert into public.ob_eng_post_candidates
    (routine_id, target_id, lead_id, post_id, post_url, posted_at, post_summary,
     screen_safe, screen_reason, screened_at, screen_model, screen_source)
  values (v_r, t_carla, l_carla, 'urn:li:activity:e2ecarla1', 'https://www.linkedin.com/feed/update/urn:li:activity:e2ecarla1/',
          now() - interval '1 hour', 'case de cliente', true, null, now(), 'openai/gpt-4o-mini', 'llm');
  update public.ob_eng_targets set error_reason = null, locked_at = null where id = t_carla;
  -- a conta da Carla fica com o teto IGUAL ao que ja usou hoje: folga zero.
  -- (baixar teto e o gesto seguro; nunca subir para um teste passar.)
  update public.li_senders s
     set daily_react_cap = case when s.react_reserved_on = v_hoje then s.react_reserved_count else 0 end
   where s.unipile_account_id = acc_carla
  returning daily_react_cap into v_cap;
  select coalesce(max(id), 0) into v_q from net.http_request_queue;
  v_j := public.ob_eng_tick(false, 50, false);
  select count(*) into v_n from net.http_request_queue
   where id > v_q and url like '%/unipile-push' and convert_from(body, 'UTF8') like '%' || v_r::text || '%';
  select count(*) into v_n2 from public.ob_eng_post_candidates where target_id = t_carla;
  select status into v_txt from public.ob_eng_targets where id = t_carla;
  insert into _e2e_res values ('18 conta no teto do dia: ADIA (skipped_cap), nao perde a publicacao nem o lead',
    (v_j->>'react_fired')::int = 0 and (v_j->>'skipped_cap')::int = 1 and v_n = 0 and v_n2 = 1 and v_txt = 'active',
    format('teto=%s react=%s skip_cap=%s fila=%s candidato=%s alvo=%s', v_cap, v_j->>'react_fired',
           v_j->>'skipped_cap', v_n, v_n2, v_txt));

  update public.li_senders set daily_react_cap = 80 where unipile_account_id = acc_carla;
  delete from _e2e_push;
  select coalesce(max(id), 0) into v_q from net.http_request_queue;
  v_j := public.ob_eng_tick(false, 50, false);
  insert into _e2e_push
  select convert_from(q.body, 'UTF8')::jsonb from net.http_request_queue q
   where q.id > v_q and q.url like '%/functions/v1/unipile-push'
     and convert_from(q.body, 'UTF8') like '%' || v_r::text || '%';
  for rec in select body from _e2e_push loop
    perform public.ob_eng_record_action(
      p_routine_id    := (rec.body->>'routine_id')::uuid,
      p_target_id     := (rec.body->>'target_id')::uuid,
      p_lead_id       := (rec.body->>'lead_id')::uuid,
      p_account_id    := rec.body->>'account_id',
      p_post_id       := rec.body->>'post_id',
      p_outcome       := 'reacted',
      p_reaction_type := coalesce(rec.body->>'reaction_type', 'linkedin_like'),
      p_post_url      := rec.body->>'post_url',
      p_post_summary  := rec.body->>'post_summary',
      p_payload       := jsonb_build_object('api', 'v1', 'http', 201));
  end loop;
  select error_reason, reactions_done into v_txt, v_n2 from public.ob_eng_targets where id = t_carla;
  select count(*) into v_n from _e2e_push where body->>'lead_id' = l_carla::text and body->>'account_id' = acc_carla;
  insert into _e2e_res values ('19 com folga de novo, a publicacao adiada sai no ciclo seguinte, pela mesma conta, e conta no teto do lead',
    (v_j->>'react_fired')::int = 1 and v_n = 1 and v_n2 = 1,
    format('react=%s corpo=%s feitas=%s', v_j->>'react_fired', v_n, v_n2));

  select coalesce(sum(react_reserved_count), 0) into v_n from public.li_senders where unipile_account_id in (c_a, c_b);
  select count(*) into v_n2
    from public.ob_eng_health h, jsonb_array_elements(h.accounts_usage) u
   where h.routine_id = v_r and (u->>'used_today')::int > (u->>'daily_react_cap')::int;
  insert into _e2e_res values ('20 teto duro: 3 reservas para 3 reacoes, e nenhuma conta passou do teto (#67)',
    v_n = 3 and v_n2 = 0, format('reservas=%s contas_acima=%s', v_n, v_n2));

  -- =============== BLOCO 7 — status e metricas do PRD (10.5) ================
  v_j := public.ob_eng_status(v_r);
  insert into _e2e_res values ('21 status nos 4 blocos: 3 reacoes, 3 pessoas, cobertura >= 90%, nada sem endereco',
    (v_j->'progresso') is not null and (v_j->'saude') is not null
      and (v_j#>>'{volume,reacoes}')::int = 3 and (v_j#>>'{volume,leads_alcancados}')::int = 3
      and (v_j#>>'{progresso,cobertura_pct}')::numeric >= 90
      and (v_j#>>'{remocao_manual,total_no_ar}')::int = 3
      and (v_j#>>'{remocao_manual,sem_url_no_ledger}')::int = 0
      and (v_j->>'detalhe_truncado') = 'false',
    format('reacoes=%s leads=%s cobertura=%s sem_url=%s', v_j#>>'{volume,reacoes}', v_j#>>'{volume,leads_alcancados}',
           v_j#>>'{progresso,cobertura_pct}', v_j#>>'{remocao_manual,sem_url_no_ledger}'));

  select count(*) into v_n
    from jsonb_array_elements(v_j->'detalhe_por_lead') d
    cross join lateral jsonb_array_elements(d->'publicacoes') p
    join public.ob_eng_actions a on a.routine_id = v_r and a.post_id = p->>'post_id' and a.status = 'reacted'
    join public.li_senders s on s.unipile_account_id = a.unipile_account_id
   where p->>'post_url' = a.post_url and p->>'conta_nome' = s.display_name;
  insert into _e2e_res values ('22 a lista de remocao manual bate com o ledger: endereco e o perfil que CURTIU',
    v_n = 3, format('publicacoes conferidas=%s de 3', v_n));

  select h.failure_pct, h.coverage_pct, h.reactions_undone into v_num, v_num2, v_n
    from public.ob_eng_health h where h.routine_id = v_r;
  insert into _e2e_res values ('23 metas do PRD na saude: falha < 5%, cobertura >= 90%, zero desfeitas',
    coalesce(v_num, 0) < 5 and v_num2 >= 90 and v_n = 0,
    format('falha=%s cobertura=%s desfeitas=%s', v_num, v_num2, v_n));

  select count(*) filter (where a.status = 'reacted'),
         count(*) filter (where a.status = 'reacted' and a.post_id like 'urn:li:%' and a.post_url is not null
                                and a.unipile_account_id = t.assigned_account_id)
    into v_n, v_n2
    from public.ob_eng_actions a join public.ob_eng_targets t on t.id = a.target_id
   where a.routine_id = v_r;
  insert into _e2e_res values ('24 100% das reacoes rastreadas com post_id, endereco e a conta fixa do lead',
    v_n = 3 and v_n2 = v_n, format('%s de %s', v_n2, v_n));

  -- chaves das tres condicoes: eng_error/eng_stale:<rotina> e eng_account_down:<conta> (m3)
  select count(*) into v_n from public.ob_alert_log
   where alert_key not like 'eng_lifecycle:%'
     and (alert_key like 'eng\_%:' || v_r::text or alert_key in ('eng_account_down:' || c_a, 'eng_account_down:' || c_b));
  select count(*) into v_n2 from public.ob_alert_log where alert_key like 'eng_lifecycle:%:' || v_r::text;
  select count(*) into v_n3 from public.ob_engine_alerts()
   where alert_key like 'eng\_%:' || v_r::text or alert_key in ('eng_account_down:' || c_a, 'eng_account_down:' || c_b);
  insert into _e2e_res values ('25 sem spam por reacao: 3 curtidas geraram so o evento de ativacao, nenhum alerta',
    v_n = 0 and v_n2 = 1 and v_n3 = 0, format('outros=%s ciclo=%s condicoes=%s', v_n, v_n2, v_n3));

  -- ================ BLOCO 8 — o pedido de desfazer (ex-RF-11) ===============
  select md5(string_agg(id::text || status || post_id || coalesce(post_url,'') || updated_at::text, ',' order by id))
    into v_md5a from public.ob_eng_actions where routine_id = v_r;
  v_j := public.ob_eng_status(v_r, l_ana);
  select md5(string_agg(id::text || status || post_id || coalesce(post_url,'') || updated_at::text, ',' order by id))
    into v_md5b from public.ob_eng_actions where routine_id = v_r;
  select count(*) into v_n from public.ob_eng_actions where routine_id = v_r and (status = 'undone' or undone_at is not null);
  insert into _e2e_res values ('26 desfazer: devolve a lista da pessoa com endereco e perfil, e o ledger NAO muda',
    jsonb_array_length(v_j->'detalhe_por_lead') = 1
      and jsonb_array_length(v_j#>'{detalhe_por_lead,0,publicacoes}') = 1
      and (v_j#>>'{detalhe_por_lead,0,publicacoes,0,post_url}') like 'https://www.linkedin.com/feed/update/urn:li:activity:e2eana%'
      and coalesce(v_j#>>'{detalhe_por_lead,0,publicacoes,0,conta_nome}', '') <> ''
      and (v_j#>>'{remocao_manual,como}') ilike '%manual%'
      and v_md5a = v_md5b and v_n = 0,
    format('leads=%s ledger_igual=%s desfeitas=%s', jsonb_array_length(v_j->'detalhe_por_lead'), v_md5a = v_md5b, v_n));

  -- ====== BLOCO 9 — alertas de saude/erro: abre -> nao repete -> recupera ======
  update public.li_senders set active = false where unipile_account_id = c_a;
  select count(*) into v_n from public.ob_engine_alerts()
   where alert_key = 'eng_account_down:' || c_a and severity = 'error';
  insert into _e2e_res values ('27 conta caida com lead esperando abre eng_account_down (erro)',
    v_n = 1, v_n::text);

  select count(*) into v_n from public.ob_alert_reconcile('engine')
   where alert_key = 'eng_account_down:' || c_a and transition = 'open';
  select count(*) into v_n2 from public.ob_alert_state where alert_key = 'eng_account_down:' || c_a and notify;
  insert into _e2e_res values ('28 o reconcile ABRE e guarda o estado (o que a edge posta no Discord)',
    v_n = 1 and v_n2 = 1, format('%s/%s', v_n, v_n2));

  select count(*) into v_n from public.ob_alert_reconcile('engine') where alert_key = 'eng_account_down:' || c_a;
  insert into _e2e_res values ('29 segundo ciclo com a conta ainda caida nao repete (caiu -> voltou, sem spam)',
    v_n = 0, v_n::text);

  update public.li_senders set active = true where unipile_account_id = c_a;
  select count(*) into v_n from public.ob_alert_reconcile('engine')
   where alert_key = 'eng_account_down:' || c_a and transition = 'recover';
  select count(*) into v_n2 from public.ob_alert_state where alert_key = 'eng_account_down:' || c_a;
  insert into _e2e_res values ('30 conta volta: o reconcile RECUPERA e o estado sai',
    v_n = 1 and v_n2 = 0, format('%s/%s', v_n, v_n2));

  -- taxa de falha, com o payload que a unipile-push grava de verdade (#93)
  for v_n3 in 1..5 loop
    perform public.ob_eng_record_action(
      p_routine_id := v_r, p_target_id := t_bruno, p_lead_id := l_bruno, p_account_id := acc_bruno,
      p_post_id := 'urn:li:activity:e2efail' || v_n3, p_outcome := 'failed', p_reaction_type := 'linkedin_like',
      p_post_url := 'https://www.linkedin.com/feed/update/urn:li:activity:e2efail' || v_n3 || '/',
      p_error_reason := 'react 500 [transient]', p_target_error := null,
      p_payload := jsonb_build_object('api', 'v1', 'http', 500, 'klass', 'transient', 'noop', null));
  end loop;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key = 'eng_error:' || v_r::text and severity = 'error';
  insert into _e2e_res values ('31 5 falhas reais em 8 tentativas abrem UM eng_error agregado por rotina, nao 5',
    v_n = 1, format('eng_error=%s', v_n));

  -- ============ BLOCO 10 — editar, parar, religar, encerrar ================
  select ends_at into v_ts from public.ob_eng_routines where id = v_r;
  v_j := public.ob_eng_edit_routine(p_routine_id := v_r, p_duration_days := 14, p_dry_run := true);
  select ends_at into v_ts2 from public.ob_eng_routines where id = v_r;
  insert into _e2e_res values ('32 editar duracao simulado: mostra o efeito e avisa que vale no proximo ciclo, sem mudar',
    (v_j->>'aplicou') = 'false' and v_ts2 = v_ts
      and (v_j#>>'{mudancas,duracao_dias,para}')::int = 14
      and exists (select 1 from jsonb_array_elements_text(v_j->'avisos') x where x = 'rotina_no_ar_vale_no_proximo_ciclo'),
    format('aplicou=%s avisos=%s', v_j->>'aplicou', v_j->>'avisos'));

  select count(*) into v_q_evt from net.http_request_queue
   where url like '%/functions/v1/ob-engine-alert'
     and convert_from(body, 'UTF8')::jsonb = jsonb_build_object('mode', 'event');
  v_j := public.ob_eng_edit_routine(p_routine_id := v_r, p_duration_days := 14, p_dry_run := false);
  select ends_at into v_ts2 from public.ob_eng_routines where id = v_r;
  select count(*) into v_n from public.ob_alert_log where alert_key = 'eng_lifecycle:edited:' || v_r::text;
  select count(*) into v_n2 from net.http_request_queue
   where url like '%/functions/v1/ob-engine-alert'
     and convert_from(body, 'UTF8')::jsonb = jsonb_build_object('mode', 'event');
  insert into _e2e_res values ('33 editar real: prazo +7 dias, auditoria gravada e NENHUM embed (#83)',
    v_ts2 = v_ts + interval '7 days' and v_n = 1 and v_n2 = v_q_evt,
    format('%s -> %s edited=%s fila=+%s', v_ts, v_ts2, v_n, v_n2 - v_q_evt));

  v_j := public.ob_eng_edit_leads(v_r, array[l_fabi], '{}'::uuid[], true);
  select count(*) into v_n from public.ob_eng_targets where routine_id = v_r and lead_id = l_fabi;
  insert into _e2e_res values ('34 adicionar pessoa com a rotina no ar: simula e AVISA que dispara em minutos',
    v_n = 0 and v_j::text like '%rotina_no_ar_dispara_no_proximo_ciclo%', format('alvos=%s', v_n));

  v_j := public.ob_eng_edit_leads(v_r, array[l_fabi], '{}'::uuid[], false);
  select id, assigned_account_id into t_fabi, acc_fabi from public.ob_eng_targets where routine_id = v_r and lead_id = l_fabi;
  insert into _e2e_res values ('35 adicionar real: a Fabi entra ativa e com uma das contas da rotina (RF-12)',
    t_fabi is not null and acc_fabi in (c_a, c_b)
      and (select status from public.ob_eng_targets where id = t_fabi) = 'active',
    format('alvo=%s conta=%s', t_fabi, acc_fabi));

  insert into public.ob_eng_post_candidates
    (routine_id, target_id, lead_id, post_id, post_url, posted_at, post_summary,
     screen_safe, screen_reason, screened_at, screen_model, screen_source)
  values (v_r, t_fabi, l_fabi, 'urn:li:activity:e2efabi1', 'https://www.linkedin.com/feed/update/urn:li:activity:e2efabi1/',
          now() - interval '2 hours', 'palestra', true, null, now(), 'openai/gpt-4o-mini', 'llm');
  update public.ob_eng_targets set locked_at = null, next_poll_at = now() + interval '21 hours' where id = t_fabi;
  v_j := public.ob_eng_tick(true, 50, false);
  insert into _e2e_res values ('36 lado positivo antes de parar: sem a parada, a Fabi receberia 1 reacao agora',
    (v_j->>'react_fired')::int = 1, format('react=%s', v_j->>'react_fired'));

  select count(*) into v_n from public.ob_eng_actions where routine_id = v_r and status = 'reacted';
  v_j := public.ob_eng_stop(v_r, true, 'pausar');
  select status into v_txt from public.ob_eng_routines where id = v_r;
  insert into _e2e_res values ('37 parar simulado: continua no ar e ja diz quantas reacoes ficam publicas (RF-10)',
    v_txt = 'active' and (v_j->>'aplicou') = 'false' and (v_j->>'reversivel') = 'true'
      and (v_j->>'reacoes_no_ar')::int = v_n and (v_j->>'leads_com_reacao')::int = 3,
    format('%s no_ar=%s ledger=%s', v_txt, v_j->>'reacoes_no_ar', v_n));

  v_j := public.ob_eng_stop(v_r, false, 'pausar');
  select status into v_txt from public.ob_eng_routines where id = v_r;
  select count(*) into v_n from public.ob_alert_log where alert_key = 'eng_lifecycle:paused:' || v_r::text;
  insert into _e2e_res values ('38 parar real: pausada, com o aviso de que as reacoes continuam no ar e o evento gravado',
    v_txt = 'paused' and v_n = 1
      and exists (select 1 from jsonb_array_elements_text(v_j->'avisos') x where x = 'reacoes_permanecem_no_ar'),
    format('%s evento=%s avisos=%s', v_txt, v_n, v_j->>'avisos'));

  update public.ob_eng_targets set locked_at = null, next_poll_at = now() - interval '1 hour' where routine_id = v_r;
  select count(*) into v_n from public.ob_eng_actions where routine_id = v_r;
  select coalesce(max(id), 0) into v_q from net.http_request_queue;
  v_j := public.ob_eng_tick(false, 50, false);
  select count(*) into v_n2 from net.http_request_queue
   where id > v_q and convert_from(body, 'UTF8') like '%' || v_r::text || '%';
  select count(*) into v_n3 from public.ob_eng_actions where routine_id = v_r;
  insert into _e2e_res values ('39 depois de parar NADA sai: nem reacao, nem varredura, nem linha nova (parada efetiva)',
    (v_j->>'react_fired')::int = 0 and (v_j->>'scan_fired')::int = 0 and v_n2 = 0 and v_n3 = v_n,
    format('react=%s scan=%s fila=%s ledger %s->%s', v_j->>'react_fired', v_j->>'scan_fired', v_n2, v_n, v_n3));

  v_j := public.ob_eng_activate(v_r, true);
  select status into v_txt from public.ob_eng_routines where id = v_r;
  insert into _e2e_res values ('40 religar passa pelo resumo de novo: simulado, com 4 pessoas e a irreversibilidade (#104)',
    v_txt = 'paused' and (v_j->>'aplicou') = 'false' and (v_j#>>'{resumo,alvos_ativos}')::int = 4
      and length(coalesce(v_j#>>'{resumo,aviso_irreversibilidade}', '')) > 60,
    format('%s alvos=%s', v_txt, v_j#>>'{resumo,alvos_ativos}'));

  perform public.ob_eng_activate(v_r, false);
  -- relogio da rotina: starts_at no passado; ends_at e DERIVADO (#6) e fica vencido.
  update public.ob_eng_routines set starts_at = now() - interval '400 hours' where id = v_r;
  select coalesce(max(id), 0) into v_q from net.http_request_queue;
  v_j := public.ob_eng_tick(false, 50, false);
  select status into v_txt from public.ob_eng_routines where id = v_r;
  select count(*) into v_n from net.http_request_queue
   where id > v_q and url like '%/unipile-push' and convert_from(body, 'UTF8') like '%' || v_r::text || '%';
  select count(*) into v_n2 from public.ob_alert_log
   where alert_key = 'eng_lifecycle:completed:' || v_r::text and source = 'ob_eng_tick'
     and public.ob_eng_lifecycle_notifiable('completed');
  insert into _e2e_res values ('41 fim da duracao: o tick encerra ANTES de reagir e grava o evento que vai ao Discord (RF-13)',
    (v_j->>'routines_completed')::int = 1 and v_txt = 'completed' and (v_j->>'react_fired')::int = 0
      and v_n = 0 and v_n2 = 1,
    format('completed=%s %s react=%s fila=%s evento=%s', v_j->>'routines_completed', v_txt, v_j->>'react_fired', v_n, v_n2));

  v_j := public.ob_eng_load_targets(v_r, array[l_ana], true);
  insert into _e2e_res values ('42 rotina encerrada recusa carga com motivo (a skill oferece estender)',
    (v_j->>'ok') = 'false' and (v_j->>'motivo') = 'rotina_encerrada', v_j->>'motivo');

  -- ======================= BLOCO 11 — invariantes ===========================
  select count(*) into v_n from public.ob_eng_actions where status = 'undone' or undone_at is not null;
  insert into _e2e_res values ('43 nenhuma linha `undone` no ledger inteiro (RF-11 fora do v1)',
    v_n = 0, v_n::text);

  select string_agg(split_part(alert_key, ':', 2), ',' order by id) filter (where split_part(alert_key, ':', 2) <> 'edited'),
         count(*) filter (where split_part(alert_key, ':', 2) = 'edited'),
         count(*) filter (where transition <> 'fired')
    into v_txt, v_n, v_n2
    from public.ob_alert_log where alert_key like 'eng_lifecycle:%:' || v_r::text;
  insert into _e2e_res values ('44 a historia no Discord e a da operacao: ativou, pausou, religou, encerrou (edicoes so na auditoria)',
    v_txt = 'activated,paused,activated,completed' and v_n >= 1 and v_n2 = 0,
    format('%s | edited=%s nao_fired=%s', v_txt, v_n, v_n2));

  select md5(coalesce(string_agg(id::text || status || post_id || coalesce(post_url,'')
                                 || coalesce(reacted_at::text,''), ',' order by id), ''))
    into v_md5_prod2 from public.ob_eng_actions where routine_id is distinct from v_r;
  insert into _e2e_res values ('45 o ledger de PRODUCAO nao foi tocado (md5 antes = depois)',
    v_md5_prod = v_md5_prod2, format('%s vs %s', v_md5_prod, v_md5_prod2));

  -- ============================= LIMPEZA ==================================
  delete from public.ob_alert_state where alert_key in (
    'eng_account_down:' || c_a, 'eng_account_down:' || c_b,
    'eng_error:' || v_r::text, 'eng_stale:' || v_r::text);
  delete from public.ob_alert_log where alert_key in (
    'eng_account_down:' || c_a, 'eng_account_down:' || c_b,
    'eng_error:' || v_r::text, 'eng_stale:' || v_r::text);
  -- RECORTADO POR ROTINA (nunca `like 'eng_lifecycle:%'` solto — contrato #74).
  delete from public.ob_alert_log
   where alert_key like 'eng_lifecycle:%' and split_part(alert_key, ':', 3) = v_r::text;
  delete from public.ob_eng_events          where routine_id = v_r;
  delete from public.ob_eng_actions         where routine_id = v_r;
  delete from public.ob_eng_post_candidates where routine_id = v_r;
  delete from public.ob_eng_targets         where routine_id = v_r;
  delete from public.ob_eng_accounts        where routine_id = v_r;
  delete from public.ob_eng_routines        where id = v_r;
  delete from public.messages_received      where reply_key = '_e2e_reply';
  delete from public.ob_leads               where id in (l_ana, l_bruno, l_carla, l_dora, l_eva, l_fabi);
  delete from public.li_senders             where unipile_account_id in (c_a, c_b, c_c);
  delete from public.li_market_config       where market in ('_e2eopen', '_e2eshut');

  -- ==================== PLACAR, com guarda (contrato #48) =================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _e2e_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;
  select count(*) into v_n  from public.li_senders where unipile_account_id like '\_e2e\_%';
  select count(*) into v_n2 from public.ob_eng_routines where name = '_e2e_piloto';
  if v_n <> 0 or v_n2 <> 0 then raise exception 'RESIDUO: senders=% rotinas=%', v_n, v_n2; end if;
  select count(*) into v_n from public.ob_leads where id in (l_ana, l_bruno, l_carla, l_dora, l_eva, l_fabi);
  if v_n <> 0 then raise exception 'RESIDUO em ob_leads: %', v_n; end if;
  select count(*) into v_n from public.ob_engine_alerts() where alert_key like 'eng_%' and detail like '%\_e2e\_%';
  if v_n <> 0 then raise exception 'RESIDUO: detector ainda ve % condicao(oes) do E2E', v_n; end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n') into v_msgs from _e2e_res where not ok;
  raise exception E'PLACAR 10.0 (E2E de sistema): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
