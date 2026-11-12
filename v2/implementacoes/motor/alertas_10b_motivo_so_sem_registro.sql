-- =============================================================================
-- alertas_10b_motivo_so_sem_registro  |  tarefa 10.0 de prd-alertas-acionaveis, correção do 🟢 da chave nova
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). Parte do estado da 10.0 (20261111163113): ob_alert_motivo 8b143e3e….
--
-- POR QUÊ
--   Na reprodução de julho, depois de publicar a 10.0, o fechamento de 24/07 saiu 🟢 com "o primeiro chegou em 24/07
--   às 17:06" — um evento novo (abertura) de um e-mail que JÁ tinha evento nosso antes da abertura. O lado (B) do
--   motivo aceitava qualquer evento nosso, depois da abertura, de qualquer e-mail enviado na janela; a prova tem de
--   ser de um e-mail que estava SEM evento nosso na abertura (o que a chave contava). O lado (A) já era certo (o par
--   de um evento do email_events só pode chegar depois da abertura se faltava nela).
--
-- O QUE MUDA: ob_alert_motivo, patch âncora-aborta só no lado (B) do ramo resend_webhook_parado.
-- NÃO MUDA: a chave (d0bd532b), os limites (38601f19), a fonte email (0ad45f1c), o resto do motivo.
-- ROLLBACK: motor/alertas_10_rollback.sql (parte do estado da 10b e volta ao da 8.0b).
-- =============================================================================

do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_alert_motivo(text, text, timestamptz)', '8b143e3e55a61f0024f447ab941702ae'),
      ('public.ob_resend_webhook_parado(timestamptz, boolean)', 'd0bd532bf9002de39d300686eee377da'),
      ('public.ob_resend_webhook_parado_limites()', '38601f1995b029eeb5d84528db7c0025'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '0ad45f1cb9d9aec5e61c1c594a46f8ca')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_10b: % mudou (esperado %): migração abortada', r.f, r.m;
    end if;
  end loop;
end;
$guarda$;

create or replace function pg_temp._a10b_patch(p_sig regprocedure, p_md5_antes text, p_de text, p_para text)
returns text
language plpgsql
as $p$
declare
  v_src  text;
  v_novo text;
  v_def  text;
  v_attr text;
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
  if (length(v_src) - length(replace(v_src, p_de, ''))) / length(p_de) <> 1 then
    raise exception '%: âncora não aparece exatamente 1 vez: patch abortado', p_sig;
  end if;
  v_novo := replace(v_src, p_de, p_para);
  if (length(v_novo) - length(replace(v_novo, p_para, ''))) / length(p_para) <> 1
     or md5(replace(v_novo, p_para, p_de)) <> p_md5_antes then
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

select pg_temp._a10b_patch('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure,
  '8b143e3e55a61f0024f447ab941702ae',
  $b1$         and o.provider_message_id in (select v.resend_email_id from enviados v);
$b1$,
  $c1$         and o.provider_message_id in (
               -- só os e-mails que estavam SEM evento nosso na abertura (10b: um evento novo de um e-mail que já
               -- tinha registro não prova nada)
               select v.resend_email_id
                 from enviados v
                where not exists (select 1
                                    from outbound_events o2
                                   where o2.provider = 'resend'
                                     and o2.channel = 'email'
                                     and o2.created_at >= p_opened_at - make_interval(hours => v_horas + 1)
                                     and o2.created_at <= p_opened_at
                                     and o2.provider_message_id = v.resend_email_id));
$c1$);

do $confere$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_alert_motivo(text, text, timestamptz)', '30d968d5c1ddcc6307d31958f0b164cd'),
      ('public.ob_resend_webhook_parado(timestamptz, boolean)', 'd0bd532bf9002de39d300686eee377da'),
      ('public.ob_resend_webhook_parado_limites()', '38601f1995b029eeb5d84528db7c0025'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '0ad45f1cb9d9aec5e61c1c594a46f8ca'),
      ('public.ob_email_events_parado(timestamptz, boolean)', '252f5a92d85d73dbb2e41be766fd5ae2'),
      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_10b: % com md5 % (esperado %)', r.f,
        (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure), r.m;
    end if;
  end loop;
end;
$confere$;
