-- ob_tick — a trava confere a selecao: corrida entre ticks que pulava a espera (incidente de 21/10/2026)
-- (aplicado 2026-10-21 · Supabase nearsmart pbvjsixlqnuzcnqahbxu)
--
-- ESPELHO do que foi publicado via MCP apply_migration('ob_tick_trava_confere_selecao').
-- O banco e a fonte da verdade; este arquivo e o snapshot honesto do patch aplicado. O bloco DO abaixo e
-- byte a byte o que rodou (md5 conferido contra supabase_migrations.schema_migrations.statements, com LF).
--
-- DEFEITO: a consulta do laco e `SELECT e.* FROM ob_enrollments e JOIN (<filtros sobre en>) q ON q.id = e.id
--   ORDER BY q.rn ... LIMIT ... FOR UPDATE OF e SKIP LOCKED`. Em READ COMMITTED, se outra transacao fez commit
--   na linha entre o snapshot e a trava, o Postgres trava a versao NOVA e reavalia so os predicados do nivel
--   externo (EvalPlanQual) — q e uma subquery com window (nao e achatada), entao entra com a linha COPIADA do
--   snapshot e os filtros de dentro dela (status, next_run_at <= NOW(), tipo do passo) nao sao reavaliados.
--   O unico predicado externo era `q.id = e.id`. O laco recebia a versao nova e processava
--   r_enr.next_step_id sem olhar status, horario nem canal.
--   Sintoma (Credit OS, 21/10): o tick do LinkedIn processou o `wait` (status='waiting', next_step=e-mail 2,
--   next_run_at=30/10) e fez commit; o tick do e-mail, que ja tinha a matricula no snapshot, chegou na linha
--   depois e enviou o e-mail 2 na hora. Corria nos dois sentidos (o tick do LinkedIn tambem enviava e-mail) e
--   tambem quando o tick que corria ADIAVA o envio (token bucket/janela/cap): ele sobrescrevia o next_run_at
--   da espera com um horario de horas. Desde a mudanca de ob_tick_linkedin para */2 (18/09 20:32 UTC):
--   ~1.376 e-mails antes do fim da espera (1.330 leads, 3 dias antes em media); zero casos de 04/08 a 18/09.
--   Mitigacao do mesmo dia: ob_tick_linkedin em 1-59/2 (17:33 UTC) + 342 matriculas pendentes devolvidas para
--   o resumes_at (18:24 UTC). Esta correcao fecha o caso para qualquer escritor concorrente: execucao manual,
--   terceiro tick e os webhooks que mudam status (ob_stop_on_reply/bounce/complaint, ob_register_inbound,
--   ob_unsubscribe_by_enrollment, ob_block_*, ob_li_reconcile_accepts) — os ramos `wait` (status='waiting') e de
--   LinkedIn (status='active') gravam status sem condicao e desfariam uma parada que caisse nessa janela.
--
-- CORRECAO (2 trocas, so na consulta do laco; o corpo do laco NAO muda):
--   A) q passa a expor en.status e en.next_step_id;
--   B) o ON externo compara a linha travada com a selecionada:
--        AND e.status = q.status AND e.next_run_at = q.next_run_at
--        AND e.next_step_id IS NOT DISTINCT FROM q.next_step_id
--      Fora de corrida e e en sao a mesma versao (mesmo snapshot) => sempre verdadeiro => mesmo lote de antes.
--      Na corrida, o EvalPlanQual compara a versao nova com a copia de q => a linha sai do lote (LockRows fica
--      abaixo do LIMIT, entao o lote se completa com a proxima). A matricula volta no proximo tick, reavaliada.
--   Por que comparar em vez de repetir os filtros (status IN ..., next_run_at <= NOW()): nao duplica as regras de
--   elegibilidade (se o filtro de q mudar, nada fica selecionado-e-pulado para sempre) e pega tambem troca de
--   passo com horario ja vencido (condition), que o filtro deixaria passar.
--
-- PROVAS (2026-10-21, todas no banco vivo):
--   * Antes, 18:42:48 UTC, corpo vivo ce2fcc71: ob_tick_trava_confere_selecao.test.sql (md5 do arquivo 734245a2…,
--     LF, conferido pelo envelope que roda os bytes salvos) em REPEATABLE READ — o dry-run com o corpo antigo e com
--     o novo NO MESMO SNAPSHOT deu o JSON inteiro identico nos 3 canais (processed: email b200 = 136, linkedin
--     b100 = 15, todos b300 = 147); mutante (comparacao do status invertida) = 0/0/0; dispatched = 0.
--     (136 + 15 > 147: 4 matriculas num passo neutro, que os dois ticks selecionam — a sobreposicao da corrida.)
--   * Aplicado 18:43:21 UTC (schema_migrations 20261021184321): statements[1] tem md5 2c867c94… (3.338 chars), o
--     mesmo do bloco DO deste arquivo (da linha que abre o bloco ate o fim do arquivo, LF).
--   * Depois: md5 do corpo vivo 54b445fd… (54.269 chars); desfazer as 2 trocas no corpo vivo devolve ce2fcc71…
--     (nada mais mudou); dono postgres, ACL {postgres=X/postgres,service_role=X/postgres}, SECURITY DEFINER e
--     search_path=public iguais. O teste de novo com o corpo novo no ar (18:44:45 UTC): ok, 61/5/65 iguais, mutante 0.
--   * EXPLAIN antigo x novo no MESMO instante (18:44:04 UTC; a consulta extraida do corpo vivo, custos off):
--     LinkedIn identico + o Filter das 3 comparacoes na busca por PK de e (a Sort Key passa a citar e.next_run_at,
--     igual a q.next_run_at por igualdade). E-mail: o antigo fazia Hash Join com Seq Scan em ob_enrollments; o
--     novo faz Nested Loop + busca por PK (o formato que o antigo usa no LinkedIn e usava as 18:35). A estimativa
--     de saida do join cai para 1 linha (as 3 igualdades multiplicam a seletividade) e so afeta Sort/LockRows/
--     Limit acima. O plano oscila com as estimativas do momento: compare antigo x novo sempre no mesmo instante.
--   * Ticks reais depois: job 34 as 18:44 e 18:46, job 33 as 18:45 — ok, maximo 0,67 s, 44 atividades e 12
--     e-mails gerados, nenhuma matricula com erro e nenhum WARNING do ob_tick nos logs.
--   * NAO provado aqui: a corrida em si (duas sessoes + commit entre snapshot e trava). Vem da semantica do
--     EvalPlanQual e dos casos medidos; com o desencontro dos crons ela nao deve mais ocorrer entre os dois ticks.
--
-- METODO (ancora-aborta, mesmo padrao de ob_tick_cold_start_prioridade_envio.sql), mais forte: aborta sem mudar
--   nada se o corpo vivo nao for EXATAMENTE o revisado (md5), se ja estiver aplicado, se uma ancora nao bater 1x,
--   se o corpo montado nao tiver o md5 esperado, se desfazer as 2 trocas nao devolver o md5 antigo, ou se o que
--   ficar publicado nao for o corpo montado. md5 com LF (o checkout pode reconverter para CRLF: tr -d '\r').
DO $mig$
DECLARE
  c_md5_antes  CONSTANT TEXT := 'ce2fcc71f8532e2dc090d67d9f45d0e6';  -- pg_get_functiondef revisado em 21/10 (53.658 chars)
  c_md5_depois CONSTANT TEXT := '54b445fd24b8ab68ec638e48e5a7f94e';  -- antes + as 2 trocas abaixo e nada mais (54.269 chars)
  v_src  TEXT;
  v_new  TEXT;
  v_live TEXT;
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
BEGIN
  SELECT pg_get_functiondef('public.ob_tick(boolean,integer,boolean,text[])'::regprocedure) INTO v_src;
  IF v_src IS NULL THEN RAISE EXCEPTION 'ob_tick(boolean,integer,boolean,text[]) nao encontrada — ABORTADO'; END IF;

  -- idempotencia
  IF position('AND e.next_step_id IS NOT DISTINCT FROM q.next_step_id' IN v_src) <> 0 THEN
    RAISE EXCEPTION 'trava-confere-selecao ja aplicada — ABORTADO';
  END IF;

  -- o corpo vivo tem de ser EXATAMENTE o revisado
  IF md5(v_src) <> c_md5_antes THEN
    RAISE EXCEPTION 'corpo vivo do ob_tick mudou desde a revisao (md5 %, esperado %) — ABORTADO', md5(v_src), c_md5_antes;
  END IF;

  -- ancora-aborta: cada bloco-alvo tem de existir EXATAMENTE 1x
  IF (length(v_src)-length(replace(v_src,a_old,'')))/length(a_old) <> 1 THEN
    RAISE EXCEPTION 'ancora A (SELECT en.id, en.campaign_id, en.next_run_at,) nao unica/ausente — ABORTADO';
  END IF;
  IF (length(v_src)-length(replace(v_src,b_old,'')))/length(b_old) <> 1 THEN
    RAISE EXCEPTION 'ancora B () q ON q.id = e.id) nao unica/ausente — ABORTADO';
  END IF;

  v_new := replace(replace(v_src, a_old, a_new), b_old, b_new);

  -- pos-condicoes: o corpo novo e o esperado, e e o antigo + as 2 trocas, nada mais
  IF md5(v_new) <> c_md5_depois THEN
    RAISE EXCEPTION 'corpo montado com md5 % (esperado %) — ABORTADO', md5(v_new), c_md5_depois;
  END IF;
  IF md5(replace(replace(v_new, a_new, a_old), b_new, b_old)) <> c_md5_antes THEN
    RAISE EXCEPTION 'desfazer as 2 trocas nao devolve o corpo antigo — ABORTADO';
  END IF;
  IF position('FOR UPDATE OF e SKIP LOCKED' IN v_new) = 0 OR position('ORDER BY q.rn, q.next_run_at' IN v_new) = 0 THEN
    RAISE EXCEPTION 'pos-cond: FOR UPDATE OF e / ORDER BY q.rn sumiu — ABORTADO';
  END IF;

  EXECUTE v_new;  -- CREATE OR REPLACE valida o plpgsql e preserva dono, grants e atributos; se falhar, rollback total

  -- o que ficou publicado e exatamente o corpo montado
  SELECT pg_get_functiondef('public.ob_tick(boolean,integer,boolean,text[])'::regprocedure) INTO v_live;
  IF md5(v_live) <> c_md5_depois THEN
    RAISE EXCEPTION 'corpo publicado com md5 % (esperado %) — ABORTADO', md5(v_live), c_md5_depois;
  END IF;
END
$mig$;
