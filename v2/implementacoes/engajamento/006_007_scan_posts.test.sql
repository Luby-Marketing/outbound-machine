-- =============================================================================
-- 006_007_scan_posts.test.sql — testes da tarefa 4.0 (schema + integracao SQL)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- >>> ESTA SUITE TERMINA SEMPRE COM UM ERRO DE PROPOSITO.
-- A ultima linha e um `raise exception` com o placar. Nao e falha: e o unico
-- jeito de o `execute_sql` (MCP) MOSTRAR o resultado — `raise notice` nao volta
-- por ali. Foi exatamente por nao enxergar o placar que a 4.0 chegou a relatar
-- "31/31" quando a suite estava em 30/31. Se voce nao viu o numero, voce nao
-- rodou a suite. Como todo o bloco e revertido, nada fica gravado.
--
-- Cenario sintetico auto-limpante: 2 leads de teste + 1 rotina, apagados no fim
-- (inclusive se abortar no meio). Nenhuma linha real de ob_leads/li_senders e
-- alterada — os senders so sao referenciados por FK.
--
-- Armadilhas herdadas das suites da 2.0 e da 3.0:
--   - expect_fail exige o SQLSTATE (23505 unique, 23503 FK, 23514 check).
--     Capturar `when others` faz erro de digitacao passar por "constraint ok".
--   - intervalos em HORAS, nunca em dias (timestamptz + dias e calendar-aware e
--     a suite quebraria sozinha na semana de horario de verao).
--   - nao fixe id de modelo de LLM numa assercao (ver a 32 e o contrato #24).
--
-- Resultado em 2026-09-09: 36/36 PASS, sem residuo.
-- =============================================================================
do $suite$
declare
  v_routine uuid; v_t1 uuid; v_t2 uuid;
  v_lead1 uuid := gen_random_uuid(); v_lead2 uuid := gen_random_uuid();
  v_acct text;
  v_post text := 'urn:li:activity:9990000000000000001';
  v_post2 text := 'urn:li:activity:9990000000000000002';
  v_pass int := 0; v_fail int := 0; v_msgs text := '';
  v_n int; v_txt text; v_bool boolean; v_num numeric;
begin
  create temporary table if not exists _eng4_res(name text, ok boolean, detail text) on commit drop;
  delete from _eng4_res;

  select unipile_account_id into v_acct from public.li_senders order by unipile_account_id limit 1;
  if v_acct is null then raise exception 'sem li_senders para o teste'; end if;

  insert into public.ob_leads (id, first_name, last_name, email, linkedin_url, company)
  values (v_lead1,'_eng4','Lead1','_eng4_lead1@teste.invalid','https://www.linkedin.com/in/_eng4_lead1','_eng4'),
         (v_lead2,'_eng4','Lead2','_eng4_lead2@teste.invalid','https://www.linkedin.com/in/_eng4_lead2','_eng4');
  insert into public.ob_eng_routines (name,status,duration_days,market,starts_at)
  values ('_eng4_scan_posts','active',7,'us',now()) returning id into v_routine;
  insert into public.ob_eng_accounts (routine_id,unipile_account_id) values (v_routine,v_acct);
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id,provider_id)
  values (v_routine,v_lead1,v_acct,'PROVIDER_1') returning id into v_t1;
  insert into public.ob_eng_targets (routine_id,lead_id,assigned_account_id,provider_id)
  values (v_routine,v_lead2,v_acct,'PROVIDER_2') returning id into v_t2;

  -- ── 1) A tabela existe com a forma esperada ───────────────────────────────
  select count(*) into v_n from information_schema.columns
   where table_schema='public' and table_name='ob_eng_post_candidates';
  insert into _eng4_res values ('01 tabela existe', v_n >= 15, 'colunas='||v_n);

  select count(*) into v_n from pg_indexes where schemaname='public' and tablename='ob_eng_post_candidates'
    and indexname in ('idx_ob_eng_cand_queue','idx_ob_eng_cand_post','idx_ob_eng_cand_target','idx_ob_eng_cand_lead');
  insert into _eng4_res values ('02 quatro indices', v_n = 4, 'indices='||v_n);

  select relrowsecurity into v_bool from pg_class where oid='public.ob_eng_post_candidates'::regclass;
  insert into _eng4_res values ('03 RLS ligada', coalesce(v_bool,false), null);
  insert into _eng4_res select '04 anon sem leitura', not has_table_privilege('anon','public.ob_eng_post_candidates','SELECT'), null::text;
  insert into _eng4_res select '05 authenticated le mas nao escreve',
    has_table_privilege('authenticated','public.ob_eng_post_candidates','SELECT')
    and not has_table_privilege('authenticated','public.ob_eng_post_candidates','INSERT')
    and not has_table_privilege('authenticated','public.ob_eng_post_candidates','UPDATE')
    and not has_table_privilege('authenticated','public.ob_eng_post_candidates','DELETE'), null::text;

  -- ── 2) CHECK do social_id (contrato #13) ──────────────────────────────────
  begin
    insert into public.ob_eng_post_candidates (routine_id,target_id,lead_id,post_id)
    values (v_routine,v_t1,v_lead1,'7000000000000000001');
    insert into _eng4_res values ('06 candidato recusa id curto', false, 'aceitou!');
  exception when check_violation then insert into _eng4_res values ('06 candidato recusa id curto', true, null); end;

  begin
    perform public.ob_eng_record_action(v_routine,v_t1,v_lead1,v_acct,'7000000000000000009','screened_out',
      null,null,null,null,null,false,'teste');
    insert into _eng4_res values ('07 LEDGER recusa id curto', false, 'aceitou!');
  exception when check_violation then insert into _eng4_res values ('07 LEDGER recusa id curto', true, null); end;

  -- ── 3) Gravacao normal + unicidade ────────────────────────────────────────
  insert into public.ob_eng_post_candidates
    (routine_id,target_id,lead_id,post_id,post_url,posted_at,post_summary,screen_safe,screened_at,screen_model,screen_source)
  values (v_routine,v_t1,v_lead1,v_post,'https://www.linkedin.com/feed/update/'||v_post,
          now() - interval '20 hours','Post sobre engenharia de software.',true,now(),'google/gemini-3.8-flash','llm');
  select count(*) into v_n from public.ob_eng_post_candidates
   where target_id=v_t1 and post_id=v_post and screen_safe and screen_source='llm';
  insert into _eng4_res values ('08 candidato liberado gravado', v_n = 1, 'linhas='||v_n);

  begin
    insert into public.ob_eng_post_candidates (routine_id,target_id,lead_id,post_id)
    values (v_routine,v_t1,v_lead1,v_post);
    insert into _eng4_res values ('09 UNIQUE barra duplicata', false, 'aceitou');
  exception when unique_violation then insert into _eng4_res values ('09 UNIQUE barra duplicata', true, null); end;

  insert into public.ob_eng_post_candidates (routine_id,target_id,lead_id,post_id,post_summary,screen_safe,screen_source)
  values (v_routine,v_t1,v_lead1,v_post,'Resumo atualizado.',true,'cache')
  on conflict (target_id,post_id) do update set post_summary=excluded.post_summary, screen_source=excluded.screen_source;
  select count(*) into v_n from public.ob_eng_post_candidates where target_id=v_t1 and post_id=v_post;
  insert into _eng4_res values ('10 upsert nao duplica', v_n = 1, 'linhas='||v_n);

  -- ── 4) LGPD ───────────────────────────────────────────────────────────────
  begin
    insert into public.ob_eng_post_candidates (routine_id,target_id,lead_id,post_id,post_summary)
    values (v_routine,v_t2,v_lead2,v_post2,repeat('x',281));
    insert into _eng4_res values ('11 resumo > 280 recusado', false, 'aceitou 281');
  exception when check_violation then insert into _eng4_res values ('11 resumo > 280 recusado', true, null); end;

  select count(*) into v_n from information_schema.columns
   where table_schema='public' and table_name='ob_eng_post_candidates'
     and column_name in ('post_text','text','body','content');
  insert into _eng4_res values ('12 sem coluna de texto integral', v_n = 0, 'colunas='||v_n);

  begin
    insert into public.ob_eng_post_candidates (routine_id,target_id,lead_id,post_id,screen_source)
    values (v_routine,v_t2,v_lead2,v_post2,'chute');
    insert into _eng4_res values ('13 screen_source fechado', false, 'aceitou livre');
  exception when check_violation then insert into _eng4_res values ('13 screen_source fechado', true, null); end;

  -- ── 5) Reprovado: ledger + evento na MESMA transacao (contratos #16 e #20) ─
  perform public.ob_eng_record_action(v_routine,v_t2,v_lead2,v_acct,v_post2,'screened_out',
    null,'https://www.linkedin.com/feed/update/'||v_post2,'Post sobre politica.',
    null,null,false,'politica partidaria',jsonb_build_object('source','ob-eng-scan-posts'));

  select status into v_txt from public.ob_eng_actions where target_id=v_t2 and post_id=v_post2;
  insert into _eng4_res values ('14 reprovado vira screened_out', v_txt='screened_out', 'status='||coalesce(v_txt,'null'));
  select count(*) into v_n from public.ob_eng_actions
   where target_id=v_t2 and post_id=v_post2 and screen_safe=false and reacted_at is null;
  insert into _eng4_res values ('15 screened_out sem reacted_at', v_n=1, null);
  select count(*) into v_n from public.ob_eng_events
   where target_id=v_t2 and post_id=v_post2 and event_type='li_post_screened';
  insert into _eng4_res values ('16 evento li_post_screened emitido', v_n=1, 'eventos='||v_n);
  select reactions_done into v_n from public.ob_eng_targets where id=v_t2;
  insert into _eng4_res values ('17 screened_out nao conta reacao', v_n=0, 'done='||v_n);

  -- ── 6) A FILA QUE O ob_eng_tick (6.0) VAI LER — contrato #21 ──────────────
  -- Ela tem de olhar o status da ROTINA e do ALVO. A primeira versao desta
  -- suite abencoou uma query que so olhava o candidato: um lead parado pelo
  -- usuario (RF-10) continuava na fila com candidato de ontem. Achado C-2 do
  -- review da 4.0.
  select count(*) into v_n
    from public.ob_eng_post_candidates c
    join public.ob_eng_targets  t on t.id = c.target_id
    join public.ob_eng_routines r on r.id = c.routine_id
   where c.routine_id = v_routine
     and r.status = 'active' and t.status = 'active'
     and t.assigned_account_id is not null
     and t.reactions_done < r.max_per_lead
     and c.screen_safe is not false
     and not exists (select 1 from public.ob_eng_actions a
                      where a.target_id=c.target_id and a.post_id=c.post_id
                        and a.status in ('reacted','undone','screened_out'));
  insert into _eng4_res values ('18 fila traz so o candidato liberado', v_n=1, 'fila='||v_n);

  update public.ob_eng_targets set status='stopped' where id=v_t1;
  select count(*) into v_n
    from public.ob_eng_post_candidates c
    join public.ob_eng_targets  t on t.id = c.target_id
    join public.ob_eng_routines r on r.id = c.routine_id
   where c.routine_id=v_routine and r.status='active' and t.status='active'
     and t.assigned_account_id is not null and t.reactions_done < r.max_per_lead
     and c.screen_safe is not false
     and not exists (select 1 from public.ob_eng_actions a
                      where a.target_id=c.target_id and a.post_id=c.post_id
                        and a.status in ('reacted','undone','screened_out'));
  insert into _eng4_res values ('19 alvo parado sai da fila (RF-10)', v_n=0, 'fila='||v_n);

  update public.ob_eng_targets set status='active' where id=v_t1;
  update public.ob_eng_routines set status='paused' where id=v_routine;
  select count(*) into v_n
    from public.ob_eng_post_candidates c
    join public.ob_eng_targets  t on t.id = c.target_id
    join public.ob_eng_routines r on r.id = c.routine_id
   where c.routine_id=v_routine and r.status='active' and t.status='active'
     and c.screen_safe is not false;
  insert into _eng4_res values ('20 rotina pausada zera a fila (RF-10)', v_n=0, 'fila='||v_n);
  update public.ob_eng_routines set status='active' where id=v_routine;

  perform public.ob_eng_record_action(v_routine,v_t1,v_lead1,v_acct,v_post,'reacted','linkedin_like',
    'https://www.linkedin.com/feed/update/'||v_post,null,null,null,null,null,'{}'::jsonb);
  select count(*) into v_n
    from public.ob_eng_post_candidates c
   where c.routine_id=v_routine and c.screen_safe is not false
     and not exists (select 1 from public.ob_eng_actions a
                      where a.target_id=c.target_id and a.post_id=c.post_id
                        and a.status in ('reacted','undone','screened_out'));
  insert into _eng4_res values ('21 candidato reagido sai da fila', v_n=0, 'fila='||v_n);
  select count(*) into v_n from public.ob_eng_post_candidates where target_id=v_t1 and post_id=v_post;
  insert into _eng4_res values ('22 linha do candidato continua (cache)', v_n=1, null);

  -- ── 7) Cache cruzado por post_id ──────────────────────────────────────────
  select count(*) into v_n from public.ob_eng_post_candidates where post_id=v_post and screen_safe is not null;
  insert into _eng4_res values ('23 cache por post_id acha veredito', v_n>=1, 'vereditos='||v_n);
  insert into public.ob_eng_post_candidates (routine_id,target_id,lead_id,post_id,screen_safe,screen_source)
  values (v_routine,v_t2,v_lead2,v_post,true,'cache');
  select count(*) into v_n from public.ob_eng_post_candidates where post_id=v_post;
  insert into _eng4_res values ('24 mesmo post em 2 alvos = 2 linhas', v_n=2, 'linhas='||v_n);

  -- ── 8) FKs: coerencia e erasure LGPD (contrato #18) ───────────────────────
  begin
    insert into public.ob_eng_post_candidates (routine_id,target_id,lead_id,post_id)
    values (v_routine,v_t1,v_lead2,'urn:li:activity:9990000000000000003');
    insert into _eng4_res values ('25 FK barra lead divergente', false, 'aceitou');
  exception when foreign_key_violation then insert into _eng4_res values ('25 FK barra lead divergente', true, null); end;
  begin
    insert into public.ob_eng_post_candidates (routine_id,target_id,lead_id,post_id)
    values (gen_random_uuid(),v_t1,v_lead1,'urn:li:activity:9990000000000000004');
    insert into _eng4_res values ('26 FK barra rotina divergente', false, 'aceitou');
  exception when foreign_key_violation then insert into _eng4_res values ('26 FK barra rotina divergente', true, null); end;

  delete from public.ob_leads where id = v_lead2;
  select count(*) into v_n from public.ob_eng_post_candidates where lead_id=v_lead2;
  insert into _eng4_res values ('27 erasure cascateia nos candidatos', v_n=0, 'sobrou='||v_n);
  select count(*) into v_n from public.ob_eng_targets where lead_id=v_lead2;
  insert into _eng4_res values ('28 erasure nao trava no alvo', v_n=0, 'sobrou='||v_n);

  -- ── 9) updated_at automatico ──────────────────────────────────────────────
  update public.ob_eng_post_candidates set updated_at = now() - interval '48 hours'
   where target_id=v_t1 and post_id=v_post;
  update public.ob_eng_post_candidates set screen_reason='toque' where target_id=v_t1 and post_id=v_post;
  select count(*) into v_n from public.ob_eng_post_candidates
   where target_id=v_t1 and post_id=v_post and updated_at > now() - interval '1 hours';
  insert into _eng4_res values ('29 moddatetime sobrescreve updated_at', v_n=1, null);

  -- ── 10) Prompt de triagem (migration 007) ─────────────────────────────────
  select prompt into v_txt from public.prompts where id='eng-screen-post-v1';
  insert into _eng4_res values ('30 prompt registrado com placeholder',
    v_txt is not null and v_txt like '%{{post_text}}%', null);
  insert into _eng4_res select '31 prompt manda REPROVAR na duvida', v_txt ilike '%REPROVE%', null::text;

  -- NAO fixe o id do modelo aqui. A primeira versao desta assercao gravou
  -- google/gemini-2.0-flash-001 e quebrou no mesmo dia, quando o contrato #24
  -- descobriu que ele tinha sido retirado do OpenRouter. A assercao util e a
  -- negativa: a config existe e NAO aponta para um modelo que ja sabemos morto.
  select llm_model into v_txt from public.prompt_configs where prompt_id='eng-screen-post-v1' and active;
  -- Dois motivos diferentes para reprovar um id, e os dois valem:
  --   * gemini-flash-1.5 e gemini-2.0-flash-001 foram RETIRADOS (404);
  --   * gemini-3.8-flash existe e responde 200, mas com data_collection:"deny"
  --     devolve corpo SEM JSON (testado em 2026-09-09) — triagem ilegivel.
  insert into _eng4_res values ('32 config ativa e nao aponta para modelo reprovado',
    v_txt is not null and v_txt not in ('google/gemini-2.0-flash-001',
                                        'google/gemini-flash-1.5',
                                        'google/gemini-3.8-flash'),
    'modelo='||coalesce(v_txt,'null'));
  select temperature into v_num from public.prompt_configs where prompt_id='eng-screen-post-v1';
  insert into _eng4_res values ('33 temperatura 0', v_num=0, 'temp='||v_num);

  -- ── 11) A QUERY PUBLICADA NO CONTRATO #21, LITERALMENTE ──────────────────
  -- Os testes 18-21 exercitavam uma versao REDUZIDA da query, sem o teto diario.
  -- Resultado: a unica clausula sem cobertura era a unica quebrada — a publicada
  -- referenciava `mc.business_tz` sem o join e morria com 42P01. Achado N-1 da
  -- segunda rodada do review. Daqui pra frente o teste roda a query INTEIRA, do
  -- jeito que a 6.0 vai copiar: se ela nao compilar, a suite quebra.
  --
  -- Neste ponto v_t1 ja tem uma reacao de HOJE (teste 21), entao o teto diario
  -- (max_per_lead_per_day = 1, default) tem de esvaziar a fila mesmo com
  -- candidato liberado e teto TOTAL sobrando (reactions_done=1 < max_per_lead=3).
  insert into public.ob_eng_post_candidates
    (routine_id, target_id, lead_id, post_id, screen_safe, screened_at, screen_model, screen_source)
  values (v_routine, v_t1, v_lead1, 'urn:li:activity:9990000000000000010',
          true, now(), 'openai/gpt-4o-mini', 'llm');

  select count(*) into v_n
    from public.ob_eng_post_candidates c
    join public.ob_eng_targets   t  on t.id = c.target_id
    join public.ob_eng_routines  r  on r.id = c.routine_id
    join public.li_senders       s  on s.unipile_account_id = t.assigned_account_id
    left join public.li_market_config mc on mc.market = lower(s.market)
   where r.status = 'active'
     and t.status = 'active'
     and t.reactions_done < r.max_per_lead
     and (select count(*) from public.ob_eng_actions a2
           where a2.target_id = t.id and a2.status = 'reacted'
             and (a2.reacted_at at time zone coalesce(mc.business_tz,'America/New_York'))::date
               = (now()         at time zone coalesce(mc.business_tz,'America/New_York'))::date
         ) < r.max_per_lead_per_day
     and c.screen_safe is not false
     and not exists (select 1 from public.ob_eng_actions a
                      where a.target_id = c.target_id and a.post_id = c.post_id
                        and a.status in ('reacted','undone','screened_out'));
  insert into _eng4_res values ('34 teto DIARIO esvazia a fila (query do #21 roda)', v_n = 0, 'fila='||v_n);

  -- E o teto diario le o valor da ROTINA, nao um 1 hardcoded: com 2/dia o mesmo
  -- lead volta para a fila.
  update public.ob_eng_routines set max_per_lead_per_day = 2 where id = v_routine;
  select count(*) into v_n
    from public.ob_eng_post_candidates c
    join public.ob_eng_targets   t  on t.id = c.target_id
    join public.ob_eng_routines  r  on r.id = c.routine_id
    join public.li_senders       s  on s.unipile_account_id = t.assigned_account_id
    left join public.li_market_config mc on mc.market = lower(s.market)
   where r.status = 'active'
     and t.status = 'active'
     and t.reactions_done < r.max_per_lead
     and (select count(*) from public.ob_eng_actions a2
           where a2.target_id = t.id and a2.status = 'reacted'
             and (a2.reacted_at at time zone coalesce(mc.business_tz,'America/New_York'))::date
               = (now()         at time zone coalesce(mc.business_tz,'America/New_York'))::date
         ) < r.max_per_lead_per_day
     and c.screen_safe is not false
     and not exists (select 1 from public.ob_eng_actions a
                      where a.target_id = c.target_id and a.post_id = c.post_id
                        and a.status in ('reacted','undone','screened_out'));
  insert into _eng4_res values ('35 teto diario le max_per_lead_per_day da rotina', v_n = 1, 'fila='||v_n);
  update public.ob_eng_routines set max_per_lead_per_day = 1 where id = v_routine;

  -- O join com li_senders ja exige conta atribuida: alvo sem conta some da fila
  -- sem precisar de clausula extra (RF-06 / janela do RF-12).
  update public.ob_eng_targets set assigned_account_id = null where id = v_t1;
  select count(*) into v_n
    from public.ob_eng_post_candidates c
    join public.ob_eng_targets   t  on t.id = c.target_id
    join public.ob_eng_routines  r  on r.id = c.routine_id
    join public.li_senders       s  on s.unipile_account_id = t.assigned_account_id
   where r.status='active' and t.status='active' and c.screen_safe is not false;
  insert into _eng4_res values ('36 alvo sem conta fixa some da fila (RF-06)', v_n = 0, 'fila='||v_n);
  update public.ob_eng_targets set assigned_account_id = v_acct where id = v_t1;

  -- ── Resultado + limpeza ───────────────────────────────────────────────────
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _eng4_res;
  select string_agg(name||coalesce(' - '||detail,''), ' | ') into v_msgs from _eng4_res where not ok;

  delete from public.ob_eng_events          where routine_id=v_routine;
  delete from public.ob_eng_post_candidates where routine_id=v_routine;
  delete from public.ob_eng_actions         where routine_id=v_routine;
  delete from public.ob_eng_targets         where routine_id=v_routine;
  delete from public.ob_eng_accounts        where routine_id=v_routine;
  delete from public.ob_eng_routines        where id=v_routine;
  delete from public.ob_leads               where id in (v_lead1,v_lead2);

  select count(*) into v_n from public.ob_eng_routines where name='_eng4_scan_posts';
  if v_n <> 0 then raise exception 'residuo'; end if;

  -- Erro DE PROPOSITO: e o unico jeito de o placar aparecer no execute_sql.
  raise exception 'RESULTADO 4.0: %/% PASS. %', v_pass, v_pass+v_fail, coalesce(v_msgs,'sem falhas');
exception when others then
  delete from public.ob_eng_events          where routine_id=v_routine;
  delete from public.ob_eng_post_candidates where routine_id=v_routine;
  delete from public.ob_eng_actions         where routine_id=v_routine;
  delete from public.ob_eng_targets         where routine_id=v_routine;
  delete from public.ob_eng_accounts        where routine_id=v_routine;
  delete from public.ob_eng_routines        where id=v_routine;
  delete from public.ob_leads               where id in (v_lead1,v_lead2);
  raise;
end $suite$;
