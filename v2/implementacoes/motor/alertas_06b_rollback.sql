-- =============================================================================
-- alertas_06b_rollback  |  desfaz a alertas_06b_sonda_cano_proprio (ajustes do review da 6.0, 06/11)
--
-- Mesma função de patch âncora-aborta da migração, com os pares (de, para) trocados: âncora no md5 publicado pela 06b
-- e prova reversa no md5 dela. Volta:
--   ob_email_respostas_mudas   7a813236… → e322ef28…  (respostas e envios voltam a ser lidos do email_events)
--   ob_email_respostas_limites 449fc410… → 9da026db…  (só comentário)
--   ob_alert_motivo            d7e585e9… → c0489bf4…
-- Testado numa transação desfeita em 06/11 (ver 6_task.md). Depois dele, alertas_06_rollback.sql desfaz a 6.0.
-- =============================================================================
create function pg_temp._a06b_rb(p_sig regprocedure, p_md5_antes text, p_trocas text[])
returns text
language plpgsql
as $p$
declare
  v_src  text;
  v_novo text;
  v_rev  text;
  v_def  text;
  v_attr text;
  v_i    int;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p where p.oid = p_sig;
  if md5(v_src) is distinct from p_md5_antes then
    raise exception '%: mudou (md5 % <> %): patch abortado', p_sig, md5(v_src), p_md5_antes;
  end if;
  v_novo := v_src;
  for v_i in 1 .. array_length(p_trocas, 1) / 2 loop
    if (length(v_novo) - length(replace(v_novo, p_trocas[2 * v_i - 1], ''))) / length(p_trocas[2 * v_i - 1]) <> 1 then
      raise exception '%: âncora % não aparece exatamente 1 vez: patch abortado', p_sig, v_i;
    end if;
    v_novo := replace(v_novo, p_trocas[2 * v_i - 1], p_trocas[2 * v_i]);
  end loop;
  v_rev := v_novo;
  for v_i in reverse array_length(p_trocas, 1) / 2 .. 1 loop
    if (length(v_rev) - length(replace(v_rev, p_trocas[2 * v_i], ''))) / length(p_trocas[2 * v_i]) <> 1 then
      raise exception '%: trecho novo % não aparece exatamente 1 vez: patch abortado', p_sig, v_i;
    end if;
    v_rev := replace(v_rev, p_trocas[2 * v_i], p_trocas[2 * v_i - 1]);
  end loop;
  if md5(v_rev) <> p_md5_antes then
    raise exception '%: prova reversa falhou: patch abortado', p_sig;
  end if;
  v_def := pg_get_functiondef(p_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception '%: corpo não encontrado 1 vez na definição: patch abortado', p_sig;
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = p_sig) <> md5(v_novo) then
    raise exception '%: o corpo gravado não é o corpo novo', p_sig;
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = p_sig) <> v_attr then
    raise exception '%: atributos ou grants mudaram', p_sig;
  end if;
  return md5(v_novo);
end;
$p$;
select pg_temp._a06b_rb('public.ob_email_respostas_mudas(timestamptz, boolean)'::regprocedure,
  '7a8132360b23f8e0cebaf62869083cb1',
  array[
$b1$  -- Resposta = linha de messages_received do canal e-mail, gravada pelo email-inbound (ob_register_inbound, que
  -- também tira a pessoa da cadência) com reply_at = now() na inserção: é a hora de CHEGADA ao motor. Envio = linha
  -- de email_outbox com sent_at (o próprio motor). Nenhuma das duas depende do alimentador externo do email_events
  -- (review A1/A2 da 6.0, 06/11).
$b1$,
$a1$  -- Resposta = email_events 'email.received' pela hora em que CHEGOU (created_at): um atraso do Resend na entrega
  -- das respostas conta como silêncio, que é o que se quer ver (07–08/10: até 28 h de atraso).
$a1$,
$b2$  select max(m.reply_at) into v_ultima
    from messages_received m
   where m.channel = 'email'
     and m.reply_at < p_agora;
$b2$,
$a2$  select max(e.created_at) into v_ultima
    from email_events e
   where e.event_type = 'email.received'
     and e.created_at < p_agora;
$a2$,
$b3$  select count(*)::integer into v_env
    from email_outbox o
   where o.sent_at >= p_agora - make_interval(hours => l.horas_sem_resposta + l.horas_envios)
     and o.sent_at <  p_agora - make_interval(hours => l.horas_sem_resposta);
$b3$,
$a3$  select count(*)::integer into v_env
    from email_events e
   where e.event_type = 'email.sent'
     and e.created_at >= p_agora - make_interval(hours => l.horas_sem_resposta + l.horas_envios)
     and e.created_at <  p_agora - make_interval(hours => l.horas_sem_resposta);
$a3$,
$b4$'O que fazer: conferir no Resend o recebimento de e-mails dos domínios de resposta e se o motor está registrando as respostas que chegam. É esse registro que tira da cadência quem respondeu: enquanto ele estiver parado, quem responde pode receber o próximo e-mail.'$b4$,
$a4$'O que fazer: conferir se o recebimento de respostas está funcionando (o recebimento de e-mails no Resend e os domínios de resposta). Enquanto ele estiver parado, quem responde não sai da cadência e pode receber o próximo e-mail.'$a4$
  ]);

select pg_temp._a06b_rb('public.ob_email_respostas_limites()'::regprocedure,
  '449fc410b7815087a04f43027cb4fa55',
  array[
$d1$  -- mantidos pela reprodução de 60 dias de 06/11 com as fontes próprias (messages_received e email_outbox):
  -- 0 aberturas; ver 6_task.md, que traz também os números de 1.000/1.200 envios e de 12/16 h (decisão da Karime):
$d1$,
$c1$  -- mantidos pela reprodução de 60 dias de 06/11 (1 abertura, verdadeira; ver 6_task.md):
$c1$
  ]);

select pg_temp._a06b_rb('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure,
  'd7e585e96624d038f5efa6e23bf0b688',
  array[
$f1$      select min(m.reply_at) into v_quando
        from messages_received m
       where m.channel = 'email'
         and m.reply_at > p_opened_at;
$f1$,
$e1$      select min(ev.created_at) into v_quando
        from email_events ev
       where ev.event_type = 'email.received'
         and ev.created_at > p_opened_at;
$e1$
  ]);

comment on function public.ob_email_respostas_mudas(timestamptz, boolean) is
  'Tarefa 6.0 (prd-alertas-acionaveis): chave email_respostas_mudas da fonte email; p_aberta = retenção até chegar resposta.';

do $confere$
begin
  if (select string_agg(left(md5(prosrc), 8), ',' order by proname) from pg_proc
       where pronamespace = 'public'::regnamespace
         and proname in ('ob_email_respostas_mudas', 'ob_email_respostas_limites', 'ob_alert_motivo'))
     <> 'c0489bf4,9da026db,e322ef28' then
    raise exception 'rollback 06b: os corpos não voltaram a c0489bf4 / 9da026db / e322ef28';
  end if;
end;
$confere$;
