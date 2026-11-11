-- ob_tick_trava_confere_selecao.test.sql — prova de nao-regressao do patch ob_tick_trava_confere_selecao.sql
-- NO MESMO SNAPSHOT (2026-10-21).
--
-- Roda o dry-run do ob_tick (email b200, linkedin b100, todos b300) com o corpo ANTIGO, troca para o NOVO dentro
-- da transacao, roda de novo e compara o JSON inteiro de cada canal. Depois troca para um MUTANTE (a comparacao
-- do status invertida, que descarta toda linha) para provar que a troca de corpo vale dentro da transacao (sem
-- plano velho) e que o ON novo e de fato avaliado. Termina SEMPRE em RAISE EXCEPTION 'PLACAR ...': nada fica
-- gravado (nem o corpo trocado, nem as travas do FOR UPDATE).
--
-- O que NAO prova: a corrida em si (precisa de duas sessoes e de um commit entre o snapshot e a trava). Isso
-- vem da semantica do EvalPlanQual e dos ~1.376 casos medidos; aqui se prova que, fora de corrida, o lote e
-- identico ao de antes.
--
-- COMO RODAR: num unico envio, com a primeira linha
--     SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;
--   (as 3 rodadas no mesmo snapshot), longe do segundo 0 do minuto (quando os ticks rodam). Um tick no meio so
--   pode causar FALHA (linha pulada pelo SKIP LOCKED ou erro de serializacao), nunca um falso OK.
--   Funciona antes ou depois da migracao (descobre pelo md5 qual corpo esta no ar).
DO $t$
DECLARE
  c_md5_antes  CONSTANT TEXT := 'ce2fcc71f8532e2dc090d67d9f45d0e6';
  c_md5_depois CONSTANT TEXT := '54b445fd24b8ab68ec638e48e5a7f94e';
  a_old TEXT := $a$SELECT en.id, en.campaign_id, en.next_run_at,
$a$;
  a_new TEXT := $A$SELECT en.id, en.campaign_id, en.next_run_at, en.status, en.next_step_id,
$A$;
  b_old TEXT := $b$) q ON q.id = e.id
$b$;
  b_new TEXT := $B$) q ON q.id = e.id
       -- Corrida de 21/10/2026: o FOR UPDATE abaixo reavalia ESTE ON na versao TRAVADA da linha (EvalPlanQual),
       -- mas NAO os filtros de dentro de q. Se outra transacao mudou a matricula entre a selecao e a trava (o outro
       -- tick processou a espera, um webhook parou, etc.), ela sai do lote aqui em vez de ser processada no estado
       -- novo; o proximo tick a reavalia do zero. Nao remover nem trocar por filtro de elegibilidade.
       AND e.status = q.status
       AND e.next_run_at = q.next_run_at
       AND e.next_step_id IS NOT DISTINCT FROM q.next_step_id
$B$;
  v_live  TEXT;
  v_old   TEXT;
  v_new   TEXT;
  v_mut   TEXT;
  v_corpo TEXT;
  v_res   JSONB := '{}'::jsonb;
  v_falhas TEXT[] := '{}';
  v_canal TEXT;
  c RECORD;
BEGIN
  IF current_setting('transaction_isolation') <> 'repeatable read' THEN
    v_falhas := v_falhas || ('isolamento ' || current_setting('transaction_isolation') || ' (esperado repeatable read)');
  END IF;

  v_live := pg_get_functiondef('public.ob_tick(boolean,integer,boolean,text[])'::regprocedure);
  IF md5(v_live) = c_md5_antes THEN
    v_old := v_live;
    v_new := replace(replace(v_live, a_old, a_new), b_old, b_new);
  ELSIF md5(v_live) = c_md5_depois THEN
    v_new := v_live;
    v_old := replace(replace(v_live, a_new, a_old), b_new, b_old);
  ELSE
    RAISE EXCEPTION 'corpo vivo desconhecido (md5 %) — nem o antigo nem o novo', md5(v_live);
  END IF;
  IF md5(v_old) <> c_md5_antes OR md5(v_new) <> c_md5_depois THEN
    RAISE EXCEPTION 'montagem errada (antigo %, novo %)', md5(v_old), md5(v_new);
  END IF;
  v_mut := replace(v_new, 'AND e.status = q.status', 'AND e.status <> q.status');
  IF v_mut = v_new THEN RAISE EXCEPTION 'mutante nao aplicou'; END IF;

  FOR c IN SELECT * FROM (VALUES (1,'antigo'),(2,'novo'),(3,'mutante')) v(ord, nome) ORDER BY ord LOOP
    v_corpo := CASE c.nome WHEN 'antigo' THEN v_old WHEN 'novo' THEN v_new ELSE v_mut END;
    EXECUTE v_corpo;
    IF md5(pg_get_functiondef('public.ob_tick(boolean,integer,boolean,text[])'::regprocedure)) <> md5(v_corpo) THEN
      v_falhas := v_falhas || ('corpo ' || c.nome || ' nao ficou no ar');
    END IF;
    v_res := v_res || jsonb_build_object(c.nome, jsonb_build_object(
      'email',    public.ob_tick(true, 200, false, ARRAY['email']),
      'linkedin', public.ob_tick(true, 100, false, ARRAY['linkedin']),
      'todos',    public.ob_tick(true, 300, false, NULL)));
  END LOOP;

  FOREACH v_canal IN ARRAY ARRAY['email','linkedin','todos'] LOOP
    IF v_res->'antigo'->v_canal IS DISTINCT FROM v_res->'novo'->v_canal THEN
      v_falhas := v_falhas || ('dry-run ' || v_canal || ': antigo <> novo');
    END IF;
    IF (v_res->'mutante'->v_canal->>'processed')::int <> 0 THEN
      v_falhas := v_falhas || ('mutante ' || v_canal || ' processou ' || (v_res->'mutante'->v_canal->>'processed'));
    END IF;
    IF (v_res->'antigo'->v_canal->>'dispatched')::int <> 0 OR (v_res->'novo'->v_canal->>'dispatched')::int <> 0 THEN
      v_falhas := v_falhas || ('dry-run ' || v_canal || ' com dispatched <> 0');
    END IF;
  END LOOP;
  IF (v_res->'antigo'->'todos'->>'processed')::int = 0 THEN
    v_falhas := v_falhas || 'nada vencido no snapshot: a comparacao antigo x novo ficou sem dentes';
  END IF;

  RAISE EXCEPTION 'PLACAR %', jsonb_build_object(
    'ok', cardinality(v_falhas) = 0,
    'falhas', to_jsonb(v_falhas),
    'isolamento', current_setting('transaction_isolation'),
    'md5_no_ar', md5(v_live),
    'processed', jsonb_build_object(
       'antigo',  jsonb_build_object('email', v_res#>'{antigo,email,processed}',  'linkedin', v_res#>'{antigo,linkedin,processed}',  'todos', v_res#>'{antigo,todos,processed}'),
       'novo',    jsonb_build_object('email', v_res#>'{novo,email,processed}',    'linkedin', v_res#>'{novo,linkedin,processed}',    'todos', v_res#>'{novo,todos,processed}'),
       'mutante', jsonb_build_object('email', v_res#>'{mutante,email,processed}', 'linkedin', v_res#>'{mutante,linkedin,processed}', 'todos', v_res#>'{mutante,todos,processed}')),
    'novo', v_res->'novo',
    'relogio', clock_timestamp());
END
$t$;
