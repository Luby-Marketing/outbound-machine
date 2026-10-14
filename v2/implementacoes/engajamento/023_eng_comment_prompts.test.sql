-- =============================================================================
-- 023_eng_comment_prompts.test.sql — Tarefa 4.0 (prd-comentarios-linkedin)
-- Os tres prompts da ob-li-engage (eng-screen-comment-v1, eng-write-comment-v1,
-- eng-judge-comment-v1) e o cache de veredito que depende deles (#30).
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48). `ok` NULL e FALHA.
-- >>> Posts sinteticos (urn:li:activity:79230000000000000xx). As edicoes de prompt
--     e de config das asercoes 13 a 16 rodam em sub-bloco desfeito, e o raise final
--     desfaz o resto. Nenhuma linha real e escrita.
--
-- O QUE PROVA
--   A) o texto no banco e o do arquivo (md5), as configs sao as da techspec, e o
--      prompt conversa com a edge: os placeholders sao EXATAMENTE os que a edge
--      preenche (placeholder desconhecido sai cru no prompt, renderPrompt nao
--      reclama), o dado fica entre as marcas, as chaves de saida sao as que os
--      parsers leem, e verdict/family do prompt sao os que o CHECK do cache aceita.
--   B) #30 do lado do banco: editar o prompt ou a config carimba updated_at (os
--      triggers moddatetime), e isso invalida o veredito gravado antes. A regra de
--      validade abaixo e o espelho de cacheStillValid + latestIso da edge (a suite
--      Node prova a funcao; esta prova que o banco entrega o carimbo que ela le).
--   C) o cache aceita a linha no formato que a edge grava, a vaga e por
--      (post_id, prompt_id), a tabela continua sem coluna para texto de post, e o CHECK
--      da 025 barra verdict x family incoerentes (asercao 22, review da 4.0).
--
-- ATENCAO ao recalibrar um prompt: as constantes c_md5_* e c_notes_* mudam junto
-- com o arquivo 023 (a asercao 01/03 reprova ate alguem atualizar as duas coisas).
-- =============================================================================
do $suite$
declare
  c_total constant int := 22;

  c_screen constant text := 'eng-screen-comment-v1';
  c_writer constant text := 'eng-write-comment-v1';
  c_judge  constant text := 'eng-judge-comment-v1';
  c_v1     constant text := 'eng-screen-post-v1';

  -- md5 do texto entre $prompt$ e das notes, calculados do ARQUIVO 023 (os tres ja
  -- calibrados, ob_li_eng_comment_prompts_v5).
  c_md5_screen constant text := '6faac5f7bf69acdfc373178a81c86f64';
  c_md5_writer constant text := '358b857ee721aecb65493c5ed21e40aa';
  c_md5_judge  constant text := '219996212ccf1ee4586fa8285799047d';
  c_notes_screen constant text := 'b6cee88246c48a71ca5aa94029c04444';
  c_notes_writer constant text := '0fa210b605c3126f246a0e2376bcaf27';
  c_notes_judge  constant text := '0d1c68fd4f1858c7f5148e9860fdb5dc';

  -- eng-screen-post-v1 como estava ANTES da 4.0 (RF-34: a curtida usa o v1 sem mudanca).
  c_v1_md5     constant text := '8de04d17992a93d7ac6781f7857019ad';
  c_v1_upd     constant timestamptz := '2026-09-10 01:26:46.007706+00';
  c_v1_cfg_upd constant timestamptz := '2026-09-10 02:56:49.5289+00';

  c_post  constant text := 'urn:li:activity:7923000000000000001';
  c_post2 constant text := 'urn:li:activity:7923000000000000002';

  v_screen text; v_writer text; v_judge text;
  v_txt text; v_txt2 text; v_n int; v_b boolean; v_b2 boolean;
  v_arr text[]; v_arr2 text[];
  v_ts timestamptz; v_model text; v_model_v1 text;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t23_res(name text, ok boolean, detail text) on commit drop;
  delete from _t23_res;

  create or replace function pg_temp._t23_erro(p_sql text)
  returns text language plpgsql as $h$
  declare v_c text; v_m text;
  begin
    execute p_sql;
    return 'SEM_ERRO';
  exception when others then
    get stacked diagnostics v_c = constraint_name, v_m = message_text;
    return sqlstate || '/' || coalesce(nullif(v_c, ''), '-') || ' :: ' || v_m;
  end $h$;

  create or replace function pg_temp._t23_placeholders(p text)
  returns text[] language sql immutable as $h$
    select coalesce(array_agg(distinct x.m[1] order by x.m[1]), '{}')
      from regexp_matches(p, '\{\{(\w+)\}\}', 'g') as x(m);
  $h$;

  create or replace function pg_temp._t23_conta(p text, agulha text)
  returns int language sql immutable as $h$
    select (length(p) - length(replace(p, agulha, ''))) / length(agulha);
  $h$;

  -- Espelho de cacheStillValid(hit, cfg.model, latestIso(p.updated_at, c.updated_at)):
  -- modelo igual, screened_at presente, e nao anterior a ultima edicao do prompt OU
  -- da config. Sem linha de cache, NULL; as asercoes tratam NULL como falha.
  create or replace function pg_temp._t23_valido(p_post text, p_prompt text)
  returns boolean language sql stable as $h$
    select s.screen_model = c.llm_model
           and s.screened_at is not null
           and s.screened_at >= greatest(p.updated_at, c.updated_at)
      from public.ob_li_post_screenings s
      join public.prompts p on p.id = s.prompt_id
      join public.prompt_configs c on c.prompt_id = s.prompt_id
     where s.post_id = p_post and s.prompt_id = p_prompt;
  $h$;

  select prompt into v_screen from public.prompts where id = c_screen;
  select prompt into v_writer from public.prompts where id = c_writer;
  select prompt into v_judge  from public.prompts where id = c_judge;

  -- ########################## A) conteudo e contrato ##########################
  insert into _t23_res values ('01 os tres prompts existem e o texto no banco e o do arquivo 023 (md5)',
    md5(v_screen) = c_md5_screen and md5(v_writer) = c_md5_writer and md5(v_judge) = c_md5_judge,
    format('screen=%s writer=%s judge=%s', md5(v_screen), md5(v_writer), md5(v_judge)));

  select count(*) into v_n from public.prompt_configs c
   where c.channel = 'linkedin' and c.mode = 'ai' and c.active
     and ((c.prompt_id = c_screen and c.llm_model = 'openai/gpt-4o-mini' and c.temperature = 0)
       or (c.prompt_id = c_writer and c.llm_model = 'anthropic/claude-sonnet-4.6' and c.temperature = 0.7
           and c.msg_char_limit = 300)
       or (c.prompt_id = c_judge and c.llm_model = 'openai/gpt-4o-mini' and c.temperature = 0));
  select string_agg(format('%s=%s/%s/%s/ativo=%s/lim=%s', prompt_id, llm_model, temperature, channel, active, msg_char_limit), ' | ')
    into v_txt from public.prompt_configs where prompt_id in (c_screen, c_writer, c_judge);
  insert into _t23_res values ('02 configs: linkedin/ai, ativas, modelo e temperatura de cada papel; redator com limite 300',
    v_n = 3, v_txt);

  select count(*) into v_n from public.prompt_configs c
   where ((c.prompt_id = c_screen and md5(c.notes) = c_notes_screen)
       or (c.prompt_id = c_writer and md5(c.notes) = c_notes_writer)
       or (c.prompt_id = c_judge and md5(c.notes) = c_notes_judge))
     and position('data_collection=deny' in c.notes) > 0
     and position('Sem fallback' in c.notes) > 0;
  insert into _t23_res values ('03 notes = arquivo, e as tres registram data_collection=deny fixo e sem fallback',
    v_n = 3, v_n::text);

  select w.llm_model <> j.llm_model into v_b
    from public.prompt_configs w, public.prompt_configs j
   where w.prompt_id = c_writer and j.prompt_id = c_judge;
  insert into _t23_res values ('04 o juiz e de OUTRO modelo que o redator (RF-37)', v_b, null);

  insert into _t23_res values
    ('05 placeholders: cada prompt usa EXATAMENTE o que a edge preenche (nenhum sai cru, nenhum falta)',
     pg_temp._t23_placeholders(v_screen) = array['post_text']
     and pg_temp._t23_placeholders(v_writer) = array['language','language_name','post_text','tone_hint']
     and pg_temp._t23_placeholders(v_judge) = array['comment','language','language_name','post_text'],
     format('screen=%s writer=%s judge=%s', pg_temp._t23_placeholders(v_screen),
            pg_temp._t23_placeholders(v_writer), pg_temp._t23_placeholders(v_judge)));

  insert into _t23_res values
    ('06 o dado fica entre as marcas: {{post_text}} uma vez so, dentro de PUBLICACAO/FIM; {{comment}} dentro de COMENTARIO/FIM',
     pg_temp._t23_conta(v_screen, '{{post_text}}') = 1
     and pg_temp._t23_conta(v_writer, '{{post_text}}') = 1
     and pg_temp._t23_conta(v_judge, '{{post_text}}') = 1
     and pg_temp._t23_conta(v_judge, '{{comment}}') = 1
     and position(E'<<<PUBLICACAO>>>\n{{post_text}}\n<<<FIM>>>' in v_screen) > 0
     and position(E'<<<PUBLICACAO>>>\n{{post_text}}\n<<<FIM>>>' in v_writer) > 0
     and position(E'<<<PUBLICACAO>>>\n{{post_text}}\n<<<FIM>>>' in v_judge) > 0
     and position(E'<<<COMENTARIO>>>\n{{comment}}\n<<<FIM>>>' in v_judge) > 0,
     null);

  -- As familias que o prompt manda usar sao as que o CHECK do cache aceita, nem uma a
  -- mais (a linha nao gravaria) nem uma a menos (a edge nunca veria a familia).
  select array_agg(distinct x.m[1] order by x.m[1]) into v_arr
    from pg_constraint k, regexp_matches(pg_get_constraintdef(k.oid), '''(\w+)''::text', 'g') as x(m)
   where k.conrelid = 'public.ob_li_post_screenings'::regclass and k.conname = 'ob_li_post_screenings_family_check';
  select array_agg(distinct x.m[1] order by x.m[1]) into v_arr2
    from regexp_matches(v_screen, 'family "(\w+)"', 'g') as x(m);
  insert into _t23_res values
    ('07 triagem: as familias do prompt sao as do CHECK do cache, e os tres verdicts aparecem',
     v_arr = v_arr2 and array_length(v_arr, 1) = 3
     and position('"verdict": "ok" | "duro" | "leve"' in v_screen) > 0,
     format('check=%s prompt=%s', v_arr, v_arr2));

  insert into _t23_res values
    ('08 contrato de saida: as chaves que parseCommentScreening, parseWrittenComment e parseJudgement leem',
     position('{"verdict":' in v_screen) > 0 and position('"family":' in v_screen) > 0
     and position('"reason":' in v_screen) > 0 and position('"confidence":' in v_screen) > 0
     and position('"language":' in v_screen) > 0 and position('"summary":' in v_screen) > 0
     and position('{"comment":' in v_writer) > 0
     -- v5: o juiz lista o que o post nao sustenta ANTES dos booleanos (a edge v4 reprova lista com trecho)
     and position('{"afirmacoes_fora_da_publicacao":' in v_judge) > 0
     and position('"specific":' in v_judge) > 0 and position('"no_pitch":' in v_judge) > 0
     and position('"language_ok":' in v_judge) > 0 and position('"approved":' in v_judge) > 0
     and position('"reason":' in v_judge) > 0,
     null);

  select regexp_match(v_writer, 'entre (\d+) e (\d+) caracteres') into v_arr;
  insert into _t23_res values
    ('09 redator: a faixa de tamanho pedida cabe dentro do validador deterministico (30 a 300)',
     v_arr is not null and v_arr[1]::int >= 30 and v_arr[2]::int <= 300 and v_arr[1]::int < v_arr[2]::int,
     coalesce(array_to_string(v_arr, '..'), '(faixa nao encontrada)'));

  select md5(p.prompt) = c_v1_md5 and p.updated_at = c_v1_upd and c.updated_at = c_v1_cfg_upd
         and c.llm_model = 'openai/gpt-4o-mini' and c.temperature = 0 and c.active
    into v_b
    from public.prompts p join public.prompt_configs c on c.prompt_id = p.id
   where p.id = c_v1;
  insert into _t23_res values
    ('10 eng-screen-post-v1 intacto: texto, modelo, temperatura e os dois updated_at de antes da 4.0 (RF-34)',
     v_b, null);

  -- ########################## B) #30: o carimbo invalida ######################
  select count(*) into v_n
    from pg_trigger t
   where not t.tgisinternal
     and t.tgrelid in ('public.prompts'::regclass, 'public.prompt_configs'::regclass)
     and pg_get_triggerdef(t.oid) ilike '%BEFORE UPDATE%FOR EACH ROW EXECUTE FUNCTION moddatetime(''updated_at'')%';
  insert into _t23_res values
    ('11 os triggers moddatetime(updated_at) existem em prompts E em prompt_configs', v_n = 2, v_n::text);

  -- Veredito gravado ENTRE a ultima edicao e agora: o moddatetime carimba now(), que
  -- e o inicio desta transacao, entao screened_at = now() empataria com a edicao.
  select c.llm_model, greatest(p.updated_at, c.updated_at) into v_model, v_ts
    from public.prompts p join public.prompt_configs c on c.prompt_id = p.id where p.id = c_screen;
  v_ts := v_ts + (now() - v_ts) / 2;
  insert into public.ob_li_post_screenings
    (post_id, prompt_id, screen_model, screened_at, verdict, family, reason, confidence, language, summary, source)
  values (c_post, c_screen, v_model, v_ts, 'ok', null, 'b2b concreto', 0.95, 'pt', 'resumo neutro', 'llm');

  select c.llm_model, greatest(p.updated_at, c.updated_at) into v_model_v1, v_ts
    from public.prompts p join public.prompt_configs c on c.prompt_id = p.id where p.id = c_v1;
  v_ts := v_ts + (now() - v_ts) / 2;
  insert into public.ob_li_post_screenings
    (post_id, prompt_id, screen_model, screened_at, verdict, family, reason, confidence, language, summary, source)
  values (c_post, c_v1, v_model_v1, v_ts, 'ok', null, null, null, null, 'resumo neutro', 'llm');

  insert into _t23_res values
    ('12 veredito gravado depois da ultima edicao vale (sem falso negativo), nos dois prompts de triagem',
     pg_temp._t23_valido(c_post, c_screen) and pg_temp._t23_valido(c_post, c_v1), null);

  v_b := null; v_b2 := null;
  begin
    update public.prompts set prompt = prompt || ' ' where id = c_screen;
    v_b := pg_temp._t23_valido(c_post, c_screen);
    v_b2 := pg_temp._t23_valido(c_post, c_v1);
    raise exception using errcode = 'T2301', message = 'desfaz a edicao';
  exception when sqlstate 'T2301' then null;
  end;
  insert into _t23_res values
    ('13 editar o TEXTO do prompt invalida o veredito anterior (#30)', not v_b, format('valido=%s', v_b));
  insert into _t23_res values
    ('16 ... e so o dele: o veredito do eng-screen-post-v1 do mesmo post continua valendo', v_b2, format('v1_valido=%s', v_b2));

  v_b := null;
  begin
    update public.prompt_configs set notes = notes where prompt_id = c_screen;
    v_b := pg_temp._t23_valido(c_post, c_screen);
    raise exception using errcode = 'T2301', message = 'desfaz a edicao';
  exception when sqlstate 'T2301' then null;
  end;
  insert into _t23_res values
    ('14 editar SO a config (ate so as notes) tambem invalida: a regra e conservadora de proposito',
     not v_b, format('valido=%s', v_b));

  v_b := null; v_txt := null;
  begin
    update public.prompt_configs set llm_model = 'openai/gpt-4o' where prompt_id = c_screen;
    -- mesmo empurrando screened_at para depois da edicao, o modelo diferente invalida
    update public.ob_li_post_screenings set screened_at = now() + interval '1 second'
     where post_id = c_post and prompt_id = c_screen;
    v_b := pg_temp._t23_valido(c_post, c_screen);
    raise exception using errcode = 'T2301', message = 'desfaz a edicao';
  exception when sqlstate 'T2301' then null;
  end;
  insert into _t23_res values
    ('15 trocar o MODELO invalida, mesmo com o veredito posterior a edicao', not v_b, format('valido=%s', v_b));

  -- ########################## C) o cache como a edge grava ####################
  insert into public.ob_li_post_screenings
    (post_id, prompt_id, screen_model, screened_at, verdict, family, reason, confidence, language, summary, source)
  values (c_post, c_screen, v_model, now(), 'duro', 'tema_sensivel', 'layoff', 0.9, 'pt', 'resumo neutro', 'llm')
  on conflict (post_id, prompt_id) do update set
    screen_model = excluded.screen_model, screened_at = excluded.screened_at, verdict = excluded.verdict,
    family = excluded.family, reason = excluded.reason, confidence = excluded.confidence,
    language = excluded.language, summary = excluded.summary, source = excluded.source;
  select count(*), max(verdict) into v_n, v_txt
    from public.ob_li_post_screenings where post_id = c_post and prompt_id = c_screen;
  insert into _t23_res values
    ('17 o upsert da edge (onConflict post_id,prompt_id) sobrescreve o veredito, sem duplicar',
     v_n = 1 and v_txt = 'duro', format('linhas=%s verdict=%s', v_n, v_txt));

  select count(*) into v_n from public.ob_li_post_screenings where post_id = c_post;
  insert into _t23_res values
    ('18 o mesmo post tem uma linha por prompt: a triagem de comentario nao apaga a da curtida', v_n = 2, v_n::text);

  v_txt := pg_temp._t23_erro(format(
    'insert into public.ob_li_post_screenings (post_id, prompt_id, screen_model, verdict, family) values (%L, %L, %L, ''ok'', ''nao_avaliavel'')',
    c_post2, c_screen, v_model));
  v_txt2 := pg_temp._t23_erro(format(
    'insert into public.ob_li_post_screenings (post_id, prompt_id, screen_model, verdict, family) values (%L, %L, %L, ''duro'', null)',
    c_post2, c_screen, v_model));
  insert into _t23_res values
    ('19 CHECK do cache: ok COM familia e impedimento SEM familia sao recusados pelo family_verdict',
     v_txt like '23514/ob_li_post_screenings_family_verdict_check%'
     and v_txt2 like '23514/ob_li_post_screenings_family_verdict_check%',
     v_txt || ' | ' || v_txt2);

  -- O corpo que o PostgREST recebe da storeScreening, com as 11 chaves.
  v_n := 0; v_txt := null;
  begin
    insert into public.ob_li_post_screenings
    select * from jsonb_populate_recordset(null::public.ob_li_post_screenings, jsonb_build_array(
      jsonb_build_object('post_id', 'urn:li:activity:7923000000000000011', 'prompt_id', c_screen, 'screen_model', v_model,
        'screened_at', to_jsonb(now()), 'verdict', 'ok', 'family', null, 'reason', 'b2b', 'confidence', 0.93,
        'language', 'en', 'summary', 'resumo', 'source', 'llm'),
      jsonb_build_object('post_id', 'urn:li:activity:7923000000000000012', 'prompt_id', c_screen, 'screen_model', v_model,
        'screened_at', to_jsonb(now()), 'verdict', 'duro', 'family', 'tema_sensivel', 'reason', 'luto', 'confidence', 0.99,
        'language', 'pt', 'summary', 'resumo', 'source', 'llm'),
      jsonb_build_object('post_id', 'urn:li:activity:7923000000000000013', 'prompt_id', c_screen, 'screen_model', v_model,
        'screened_at', to_jsonb(now()), 'verdict', 'leve', 'family', 'nao_avaliavel', 'reason', 'curto', 'confidence', 0.7,
        'language', null, 'summary', null, 'source', 'llm'),
      jsonb_build_object('post_id', 'urn:li:activity:7923000000000000014', 'prompt_id', c_screen, 'screen_model', v_model,
        'screened_at', to_jsonb(now()), 'verdict', 'leve', 'family', 'contexto_post', 'reason', 'vaga', 'confidence', 0.85,
        'language', 'pt', 'summary', 'resumo', 'source', 'llm')));
    get diagnostics v_n = row_count;
  exception when others then
    v_txt := sqlstate || ' :: ' || sqlerrm;
  end;
  insert into _t23_res values
    ('20 as quatro formas de veredito que a edge grava (ok, duro, leve x2) entram no cache', v_n = 4,
     format('gravadas=%s %s', v_n, coalesce(v_txt, '')));

  select array_agg(column_name::text order by column_name) into v_arr
    from information_schema.columns
   where table_schema = 'public' and table_name = 'ob_li_post_screenings';
  insert into _t23_res values
    ('21 LGPD: o cache continua sem coluna para o texto do post (so veredito, motivo e resumo curto)',
     v_arr = array['confidence','family','language','post_id','prompt_id','reason','screen_model',
                   'screened_at','source','summary','verdict'],
     array_to_string(v_arr, ','));

  -- 025 (review da 4.0, M3): tema sensivel e sempre duro, e duro e sempre tema sensivel.
  v_txt := pg_temp._t23_erro(format(
    'insert into public.ob_li_post_screenings (post_id, prompt_id, screen_model, verdict, family) values (%L, %L, %L, ''leve'', ''tema_sensivel'')',
    c_post2, c_screen, v_model));
  v_txt2 := pg_temp._t23_erro(format(
    'insert into public.ob_li_post_screenings (post_id, prompt_id, screen_model, verdict, family) values (%L, %L, %L, ''duro'', ''contexto_post'')',
    c_post2, c_screen, v_model));
  insert into _t23_res values
    ('22 CHECK do cache (025): leve com tema_sensivel e duro com familia leve sao recusados pelo family_class',
     v_txt like '23514/ob_li_post_screenings_family_class_check%'
     and v_txt2 like '23514/ob_li_post_screenings_family_class_check%',
     v_txt || ' | ' || v_txt2);

  -- ===================== PLACAR, com guarda (#48) ===========================
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail from _t23_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t23_res where ok is not true;
  raise exception E'PLACAR 023 (prompts do comentario e cache de veredito #30): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
