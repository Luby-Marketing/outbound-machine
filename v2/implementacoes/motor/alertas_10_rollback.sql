-- =============================================================================
-- alertas_10_rollback  |  desfaz a tarefa 10.0 (alertas_10_resend_webhook_parado + alertas_10b_motivo_so_sem_registro)
--
-- Parte do estado da 10b (motivo 30d968d5…, chave d0bd532b…, limites 38601f19…, fonte 0ad45f1c…).
--
-- Volta ob_email_health_alerts a 561c2823… e ob_alert_motivo a 2fd40e72… pela troca inversa, âncora-aborta, com o
-- md5 de partida da 10.0 conferido; as duas funções novas (ob_resend_webhook_parado e _limites) saem do nome de
-- produção, renomeadas com o sufixo _rb10_<AAMMDDHHMMSSμs do relógio> e fechadas (só o dono) — o apply_migration recusa
-- DROP, e o nome livre deixa a 10.0 reaplicável. Repetível: desfazer → reaplicar a 10.0 → desfazer não colide no nome.
-- Se a chave resend_webhook_parado estiver aberta, a rodada seguinte do cron 38 deixa de vê-la e a fecha ⚪ ("A
-- condição deixou de aparecer, sem prova de solução."), postando no Discord. Rodar fora de :00/:15/:30/:45 ±2 min.
-- Testar antes num do-bloco que termina em raise.
-- =============================================================================

do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_resend_webhook_parado(timestamptz, boolean)', 'd0bd532bf9002de39d300686eee377da'),
      ('public.ob_resend_webhook_parado_limites()', '38601f1995b029eeb5d84528db7c0025'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '0ad45f1cb9d9aec5e61c1c594a46f8ca'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '30d968d5c1ddcc6307d31958f0b164cd')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_10_rollback: % mudou (esperado %): rollback abortado', r.f, r.m;
    end if;
  end loop;
end;
$guarda$;

create or replace function pg_temp._r10_patch(p_sig regprocedure, p_md5_antes text, p_trocas text[])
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
    raise exception '%: mudou (md5 % <> %): rollback abortado', p_sig, md5(v_src), p_md5_antes;
  end if;
  v_novo := v_src;
  for v_i in 1 .. array_length(p_trocas, 1) / 2 loop
    if (length(v_novo) - length(replace(v_novo, p_trocas[2 * v_i - 1], ''))) / length(p_trocas[2 * v_i - 1]) <> 1 then
      raise exception '%: âncora % não aparece exatamente 1 vez: rollback abortado', p_sig, v_i;
    end if;
    v_novo := replace(v_novo, p_trocas[2 * v_i - 1], p_trocas[2 * v_i]);
  end loop;
  v_rev := v_novo;
  for v_i in reverse array_length(p_trocas, 1) / 2 .. 1 loop
    if (length(v_rev) - length(replace(v_rev, p_trocas[2 * v_i], ''))) / length(p_trocas[2 * v_i]) <> 1 then
      raise exception '%: trecho novo % não aparece exatamente 1 vez: rollback abortado', p_sig, v_i;
    end if;
    v_rev := replace(v_rev, p_trocas[2 * v_i], p_trocas[2 * v_i - 1]);
  end loop;
  if md5(v_rev) <> p_md5_antes then
    raise exception '%: prova reversa falhou: rollback abortado', p_sig;
  end if;
  v_def := pg_get_functiondef(p_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception '%: corpo não encontrado 1 vez na definição: rollback abortado', p_sig;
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

-- a fonte email sem a chave
select pg_temp._r10_patch('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)'::regprocedure,
  '0ad45f1cb9d9aec5e61c1c594a46f8ca',
  array[$k1$    from public.ob_email_events_parado(p_agora, v_abertos ? 'email_events_parado') z;

  -- tarefa 10.0: o NOSSO resend-webhook parou (eventos do email_events sem o par no outbound_events, ou e-mails do
  -- motor sem nenhum evento nosso); retenção pela chave já aberta (v_abertos). Avaliável em qualquer p_agora.
  return query
  select w.alert_key, w.severity, w.title, w.detail, w.notify
    from public.ob_resend_webhook_parado(p_agora, v_abertos ? 'resend_webhook_parado') w;
$k1$,
        $h1$    from public.ob_email_events_parado(p_agora, v_abertos ? 'email_events_parado') z;
$h1$]);

-- o motivo sem o ramo da chave
select pg_temp._r10_patch('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure,
  '30d968d5c1ddcc6307d31958f0b164cd',
  array[$n1$
    -- tarefa 10.0: 🟢 quando o que faltava chegou ao nosso webhook — o primeiro evento gravado no outbound_events
    -- depois da abertura que é o par de um evento do email_events ou o evento de um e-mail do motor que já estavam
    -- sem evento nosso nela (na janela de busca até M min antes da abertura)
    elsif p_alert_key = 'resend_webhook_parado' then
      select l.horas_busca, l.minutos_sem_par into v_horas, v_minutos from public.ob_resend_webhook_parado_limites() l;
      with recursive tipos (t) as (
        select min(e.event_type) from email_events e
        union all
        select (select min(e.event_type) from email_events e where e.event_type > tipos.t)
          from tipos
         where tipos.t is not null
      )
      select min(o.created_at) into v_quando
        from tipos
        cross join lateral (
          select e.dedupe_key
            from email_events e
           where e.event_type = tipos.t
             and e.created_at >= p_opened_at - make_interval(hours => v_horas)
             and e.created_at <  p_opened_at - make_interval(mins => v_minutos)
        ) e
        join outbound_events o on o.dedupe_key = e.dedupe_key
       where tipos.t like 'email.%'
         and o.created_at > p_opened_at;
      with enviados as materialized (
        select x.resend_email_id
          from email_senders c
          cross join lateral (
            select x.resend_email_id
              from email_outbox x
             where x.sender_id = c.id
               and x.sent_at is not null
               and x.sent_at >= p_opened_at - make_interval(hours => v_horas)
               and x.sent_at <  p_opened_at - make_interval(mins => v_minutos)
          ) x
         where x.resend_email_id is not null
      )
      select least(v_quando, min(o.created_at)) into v_quando
        from outbound_events o
       where o.provider = 'resend'
         and o.channel = 'email'
         and o.created_at > p_opened_at
         and o.provider_message_id in (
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
      if v_quando is not null then
        classe := 'resolvido';
        motivo := 'O nosso webhook voltou a registrar os eventos que faltavam (o primeiro chegou em '
                  || to_char(v_quando at time zone 'UTC', 'DD/MM "às" HH24:MI')
                  || ' UTC). O andamento das campanhas se atualiza com os eventos que o Resend reenviar.';
      else
        classe := 'encerrado';
        motivo := format('Encerrado sem prova de solução: os eventos e os e-mails sem registro saíram da janela de %s h sem chegar ao nosso webhook.', v_horas);
      end if;

    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then
$n1$,
        $m1$
    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then
$m1$]);

-- as duas funções novas saem do nome de produção (renomeadas e fechadas)
do $renomeia$
declare
  v_suf text := '_rb10_' || to_char(clock_timestamp() at time zone 'UTC', 'YYMMDDHH24MISSUS');
begin
  revoke all on function public.ob_resend_webhook_parado(timestamptz, boolean) from service_role;
  revoke all on function public.ob_resend_webhook_parado_limites() from service_role;
  execute format('alter function public.ob_resend_webhook_parado(timestamptz, boolean) rename to %I',
                 'ob_resend_webhook_parado' || v_suf);
  execute format('alter function public.ob_resend_webhook_parado_limites() rename to %I',
                 'ob_resend_webhook_parado_limites' || v_suf);
end;
$renomeia$;

-- conferência
do $confere$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_email_health_alerts(timestamptz, jsonb, jsonb)'::regprocedure)
       is distinct from '561c28239bde84ace02390aacea854d9'
     or (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure)
       is distinct from '2fd40e72c50afa2d8a3a50eb718d4724' then
    raise exception 'alertas_10_rollback: a fonte email ou o motivo não voltaram ao estado da 8.0b';
  end if;
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
                and p.proname in ('ob_resend_webhook_parado', 'ob_resend_webhook_parado_limites')) then
    raise exception 'alertas_10_rollback: as funções novas continuam no nome de produção';
  end if;
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
                and p.proname like 'ob\_resend\_webhook\_parado%\_rb10\_%'
                and p.proacl::text is distinct from '{postgres=X/postgres}') then
    raise exception 'alertas_10_rollback: uma função renomeada ficou aberta';
  end if;
end;
$confere$;
