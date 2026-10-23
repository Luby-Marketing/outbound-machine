-- =============================================================================
-- ob_stop_on_reply  |  v3 — resposta depois do FIM da cadência também marca `replied`
--   APLICADO PELA DONA (Karime) NO SQL EDITOR em 22/10/2026 00:25:07 UTC (21/10, 21:25 BRT).
--   NÃO está em supabase_migrations.schema_migrations: a última migração que define a função
--   continua sendo `f2a_a4_ob_stop_on_reply_v2` (04/09, espelho `fase2/ob_stop_on_reply.sql`, que
--   este arquivo SUPERA). O log do Postgres guarda o CREATE com `-- source: dashboard`; a linha
--   da função em pg_proc nasceu na transação 6245407.
--   Este arquivo é o espelho do que está no banco. O banco é a fonte da verdade.
--
-- O QUE MUDOU (contra a v2): uma palavra e um comentário.
--   - `'completed'` saiu da lista de status protegidos do UPDATE em ob_enrollments:
--       antes: status NOT IN ('replied','bounced','completed','unsubscribed','do_not_contact','error')
--       agora: status NOT IN ('replied','bounced','unsubscribed','do_not_contact','error')
--   - a linha de comentário "-- 21/10/2026: 'completed' saiu da lista..." logo acima desse UPDATE.
--   Nada mais. Bloco step-aware do LinkedIn, flag da campanha, carimbo do email_outbox, eventos,
--   assinatura, SECURITY DEFINER, `search_path=public` e grants (EXECUTE só para postgres e
--   service_role) iguais aos da v2.
--
-- POR QUÊ (diagnóstico de 20/10/2026): quem respondia DEPOIS do último toque (matrícula
--   `completed`) ficava só com email_outbox.replied_at; ob_enrollments.status seguia `completed` e
--   ob_enrollments.replied_at ficava nulo. Das 64 matrículas de e-mail com resposta, o status
--   pegava 58. Quem lê a matrícula enxergava errado:
--     - /campanha-status (conta por ob_enrollments.status) mostrava menos respostas;
--     - ob_cold_call_queue (filtra e.replied_at IS NULL) punha quem já respondeu na lista de ligação;
--     - ob_eng_lead_suppression / ob_eng_load_targets (filtram status='replied') não suprimiam;
--     - ob_offer_reconcile_cycles fecha o ciclo com reacted = (status='replied').
--
-- O QUE CONTINUA PROTEGIDO: bounced, unsubscribed, do_not_contact, error (e replied, que é a
--   idempotência). `expired`, `paused_sender`, `waiting`, `active` e `enrolled` nunca estiveram na
--   lista (sem mudança). `completed_at` NÃO é apagado: a matrícula guarda quando a cadência acabou
--   e quando a pessoa respondeu.
--
-- COMPORTAMENTO NOVO A SABER (efeito da correção, não defeito):
--   1) A função é a mesma para o LinkedIn (unipile-webhook): resposta no LinkedIn depois do fim da
--      cadência também passa a marcar `replied`.
--   2) Nesse caso novo ela devolve TRUE, e a edge `email-inbound` (v31 no ar, conferida em 22/10)
--      só posta no Discord quando `stopped` é TRUE ⇒ resposta de e-mail depois do fim da cadência
--      PASSA A NOTIFICAR no Discord (antes ficava muda). Replay do webhook continua idempotente: a
--      2ª chamada acha `replied` e devolve FALSE.
--   3) Campanha com ob_campaigns.stop_on_reply=false continua só registrando
--      `reply_received_no_stop`, inclusive para matrícula `completed` (a flag é lida antes do UPDATE).
--
-- PROVA (file = DB), conferida em 22/10/2026 pelo MCP, só leitura:
--   O corpo foi colado no SQL Editor com fim de linha CRLF: o prosrc vivo tem 43 `\r`. É a única
--   função `ob_*` com `\r` (as outras 27 com CR no schema public são legadas). Este repo guarda LF
--   (.gitattributes), então o md5 se compara sem os `\r`:
--     md5(prosrc)                         = db8577304e453a105a219274922b0f55   (bruto, CRLF, 2.355 bytes)
--     md5(replace(prosrc, chr(13), ''))   = b67ffe799046712c857bc3028881fb63   (LF, 2.312 bytes)
--     md5(corpo deste arquivo, entre os marcadores dollar-function, sem `\r`)
--                                         = b67ffe799046712c857bc3028881fb63
--   O CREATE inteiro também bate (assinatura, defaults e atributos): do `CREATE` até o
--   dollar-function final, mais um `\n`, dá d06af2ce78c0409435e7c40fc7f360c4 =
--   md5(replace(pg_get_functiondef('public.ob_stop_on_reply(uuid,text,text)'::regprocedure), chr(13), '')).
--   E o corpo da migração f2a_a4 (md5 f9ab15646626e691e5e436fc9629b2d1) com SÓ as duas trocas
--   acima dá exatamente b67ffe79…: não entrou mais nada.
--   Conferir de novo:
--     no banco:  select md5(prosrc), md5(replace(prosrc, chr(13), ''))
--                  from pg_proc where oid = 'public.ob_stop_on_reply(uuid,text,text)'::regprocedure;
--     no disco:  python -I -c "import hashlib,sys;s=open(sys.argv[1],'rb').read().replace(b'\r',b'');d=b'$'+b'function'+b'$';print(hashlib.md5(s.split(b'AS '+d,1)[1].split(d+b';',1)[0]).hexdigest())" v2/implementacoes/motor/ob_stop_on_reply_resposta_apos_fim.sql
--   ⚠️ Reaplicar este arquivo troca o prosrc para LF: o md5 bruto passa de db857730… a b67ffe79…,
--   sem mudança de comportamento.
--
-- DESFAZER: reaplicar `fase2/ob_stop_on_reply.sql` (a v2) devolve `'completed'` à lista. As 6
--   matrículas corrigidas (abaixo) NÃO voltam sozinhas, e não deveriam: a resposta existiu.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.ob_stop_on_reply(p_enrollment_id uuid, p_reply_snippet text DEFAULT NULL::text, p_detection_method text DEFAULT 'imap'::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_enr public.ob_enrollments; v_no_stop boolean; v_campaign_stop boolean;
BEGIN
  -- step-aware LinkedIn (INALTERADO): ultimo toque de MENSAGEM enviado com content.stop_on_reply=false
  SELECT (st.content->>'stop_on_reply') = 'false' INTO v_no_stop
  FROM public.li_outbox lo
  JOIN public.li_outbox_steps los ON los.outbox_id=lo.id
   AND los.action IN ('message','inmail') AND los.status='sent'
  JOIN public.ob_enrollments e ON e.id=lo.ob_enrollment_id
  JOIN public.ob_steps st ON st.sequence_id=e.sequence_id AND st.sort_order=los.step_no
  WHERE lo.ob_enrollment_id=p_enrollment_id
  ORDER BY los.step_no DESC LIMIT 1;

  -- NOVO: flag da campanha
  SELECT c.stop_on_reply INTO v_campaign_stop
  FROM public.ob_enrollments e JOIN public.ob_campaigns c ON c.id=e.campaign_id
  WHERE e.id=p_enrollment_id;

  -- NOVO: carimba replied_at no outbox (visibilidade; UPDATE de 0 linhas para enrollment LinkedIn)
  UPDATE public.email_outbox SET replied_at=now()
   WHERE ob_enrollment_id=p_enrollment_id AND replied_at IS NULL;

  IF COALESCE(v_no_stop, FALSE) OR COALESCE(v_campaign_stop, TRUE) = FALSE THEN
    INSERT INTO public.ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
    SELECT p_enrollment_id, e.lead_id, e.campaign_id, e.current_step_id, 'system', 'reply_received_no_stop',
           jsonb_build_object('detection_method', p_detection_method, 'reply_snippet', LEFT(p_reply_snippet,500))
      FROM public.ob_enrollments e WHERE e.id=p_enrollment_id;
    RETURN FALSE;
  END IF;

  -- 21/10/2026: 'completed' saiu da lista. Resposta depois do fim da cadencia tambem marca 'replied'.
  UPDATE public.ob_enrollments SET status='replied', replied_at=NOW(), next_run_at=NULL, next_step_id=NULL
  WHERE id=p_enrollment_id
    AND status NOT IN ('replied','bounced','unsubscribed','do_not_contact','error')
  RETURNING * INTO v_enr;
  IF NOT FOUND THEN RETURN FALSE; END IF;

  INSERT INTO public.ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
  VALUES (p_enrollment_id, v_enr.lead_id, v_enr.campaign_id, v_enr.current_step_id, 'system',
          'enrollment_stopped_reply',
          jsonb_build_object('detection_method', p_detection_method, 'reply_snippet', LEFT(p_reply_snippet,500)));
  RETURN TRUE;
END;
$function$;


-- =============================================================================
-- O QUE FOI FEITO NOS DADOS — Karime, SQL Editor, 22/10/2026 00:25:18 UTC (21/10, 21:25 BRT)
--   REGISTRO. Comentado de propósito: não é para rodar de novo (as 6 já estão `replied`).
--
--   O texto literal NÃO ficou no log do Postgres (log_statement = ddl só guarda DDL). O SQL abaixo
--   é reconstituído pelo EFEITO, conferido linha a linha no banco em 22/10:
--   - transação 6245408, logo depois da 6245407 (a do CREATE OR REPLACE acima): 6 linhas em
--     ob_enrollments e 6 em ob_activities; 0 em email_outbox, ob_campaigns e ob_leads. Nenhuma
--     outra transação entre 6245390 e 6245430 tocou essas tabelas nem pg_proc.
--   - as 6 matrículas: `completed` -> `replied`, replied_at = min(email_outbox.replied_at) da
--     matrícula, completed_at preservado (5 com data; a da Talent Pool US (email) já não tinha),
--     next_run_at e next_step_id nulos.
--   - 6 eventos `enrollment_stopped_reply`, channel 'system', step_id = current_step_id (nulo na da
--     Talent Pool), payload {"detection_method":"backfill_20261021","nota":"resposta depois do fim da cadencia"},
--     todos com created_at 2026-10-22 00:25:18.737928+00.
--   Quais (id encurtado da matrícula):
--     Money20/20 Advisory Partners - US - Out/26 ... 689239a3, b723b799, 37bbf118, 4c10dc76
--     Talent Pool US (email) ........................ 4608d3f8
--     CTOs em Transição — US — Indicação ............ 9626ff33
--
-- with alvo as (
--   select e.id, min(o.replied_at) as rep
--     from public.ob_enrollments e
--     join public.email_outbox o on o.ob_enrollment_id = e.id and o.replied_at is not null
--    where e.status = 'completed'
--    group by e.id
-- ), upd as (
--   update public.ob_enrollments e
--      set status = 'replied', replied_at = a.rep, next_run_at = null, next_step_id = null
--     from alvo a
--    where e.id = a.id
--   returning e.id, e.lead_id, e.campaign_id, e.current_step_id
-- )
-- insert into public.ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
-- select id, lead_id, campaign_id, current_step_id, 'system', 'enrollment_stopped_reply',
--        jsonb_build_object('detection_method', 'backfill_20261021', 'nota', 'resposta depois do fim da cadencia')
--   from upd;
--
-- ESTADO DEPOIS (22/10, só leitura):
--   - 64 matrículas com e-mail têm resposta (status `replied` OU email_outbox.replied_at): as 64 com
--     status `replied` e replied_at preenchido; 0 só no outbox. 13 delas têm replied_at no outbox,
--     e nas 13 ob_enrollments.replied_at = min(email_outbox.replied_at).
--   - ob_cold_call_queue: 262 pessoas, 0 com resposta em qualquer matrícula. Nenhuma das 6 está na
--     fila, e nenhuma tinha entrega registrada em ob_cold_call_deliveries.
--   - ob_offer_email_cycles: nenhuma das 6 tem ciclo (a da Talent Pool US (email) também não), então
--     ob_offer_reconcile_cycles não tem o que reabrir.
--   - Nenhuma resposta real passou pela função nova até 22/10 13:34 UTC (os únicos
--     `enrollment_stopped_reply` desde 21/10 são os 6 acima).
-- =============================================================================
