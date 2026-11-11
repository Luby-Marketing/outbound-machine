-- =============================================================================
-- alertas_08_rollback  |  desfaz a tarefa 8.0 (alertas_08_email_events_parado)
--
-- Volta ob_email_health_alerts a 83fc5bdf… e ob_alert_motivo a d7e585e9… (o estado da 06b) pela troca inversa,
-- âncora-aborta, com o md5 de partida da 8.0 conferido. As duas funções novas NÃO são apagadas (o apply_migration
-- recusa DROP): são renomeadas com o sufixo _rb08_<AAMMDDHHMMSSμs do relógio> e fechadas (sem EXECUTE para ninguém
-- além do dono), o que deixa a migração da 8.0 reaplicável e este rollback repetível (aplicar → desfazer → aplicar →
-- desfazer não colide no nome; review MI4 da 8.0, 09/11). A prova reversa confere que cada trecho aparece 1 vez.
-- Se a chave email_events_parado estiver aberta no estado, a rodada seguinte do cron 38 a fecha ⚪ ("A condição
-- deixou de aparecer, sem prova de solução.") e posta esse fechamento.
-- Rodar fora de :00/:15/:30/:45 ±2 min. Testar antes num do-bloco que termina em raise.
-- =============================================================================

do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '561c28239bde84ace02390aacea854d9'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '87067e8b48407d3a179c6b0c13827d6a'),
      ('public.ob_email_events_parado(timestamptz, boolean)', '5fa3d882c669012e9aef0ce1b3852ca7'),
      ('public.ob_email_events_parado_limites()', 'eab72f0c25305ec45c09711b9a66da55')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_08_rollback: % mudou (esperado %): rollback abortado', r.f, r.m;
    end if;
  end loop;
end;
$guarda$;

create or replace function pg_temp._r08_patch(p_sig regprocedure, p_md5_antes text, p_trocas text[])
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
      raise exception '%: trecho % não aparece exatamente 1 vez: rollback abortado', p_sig, v_i;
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
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = p_sig) <> v_attr then
    raise exception '%: atributos ou grants mudaram', p_sig;
  end if;
  return md5(v_novo);
end;
$p$;

-- a fonte email sem a chave nova
select pg_temp._r08_patch('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)'::regprocedure,
  '561c28239bde84ace02390aacea854d9',
  array[
$b1$    from public.ob_email_respostas_mudas(p_agora, v_abertos ? 'email_respostas_mudas') m;

  -- tarefa 8.0 (K3): o alimentador externo do email_events parou enquanto o resend-webhook segue recebendo;
  -- retenção pela chave já aberta (v_abertos). Avaliável em qualquer p_agora (reprodução histórica).
  return query
  select z.alert_key, z.severity, z.title, z.detail, z.notify
    from public.ob_email_events_parado(p_agora, v_abertos ? 'email_events_parado') z;
$b1$,
$a1$    from public.ob_email_respostas_mudas(p_agora, v_abertos ? 'email_respostas_mudas') m;
$a1$
  ]);

-- o motivo sem o ramo novo
select pg_temp._r08_patch('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure,
  '87067e8b48407d3a179c6b0c13827d6a',
  array[
$d1$        motivo := 'Encerrado sem prova de solução: nenhuma resposta de e-mail chegou desde o aviso.';
      end if;

    -- tarefa 8.0 (K3): o alimentador externo do email_events; 🟢 com o primeiro evento gravado depois da abertura
    -- (varredura solta pelo índice de tipo e hora, como no detector)
    elsif p_alert_key = 'email_events_parado' then
      with recursive tipos (t) as (
        select min(e.event_type) from email_events e
        union all
        select (select min(e.event_type) from email_events e where e.event_type > tipos.t)
          from tipos
         where tipos.t is not null
      )
      select min(u.primeiro) into v_quando
        from tipos
        cross join lateral (
          select min(e.created_at) as primeiro
            from email_events e
           where e.event_type = tipos.t
             and e.created_at > p_opened_at
        ) u
       where tipos.t is not null;
      if v_quando is not null then
        classe := 'resolvido';
        motivo := 'O alimentador voltou a gravar os eventos de e-mail (o primeiro em '
                  || to_char(v_quando at time zone 'UTC', 'DD/MM "às" HH24:MI')
                  || ' UTC). Os eventos atrasados entram e os avisos de bounce se atualizam sozinhos.';
      else
        classe := 'encerrado';
        motivo := 'Encerrado sem prova de solução: nenhum evento de e-mail foi gravado no email_events desde o aviso.';
      end if;
$d1$,
$c1$        motivo := 'Encerrado sem prova de solução: nenhuma resposta de e-mail chegou desde o aviso.';
      end if;
$c1$
  ]);

-- as funções novas ficam, renomeadas (sufixo do relógio: não colide num 2º rollback) e fechadas
revoke all on function public.ob_email_events_parado(timestamptz, boolean) from service_role;
revoke all on function public.ob_email_events_parado_limites() from service_role;
do $renomeia$
declare
  v_suf constant text := '_rb08_' || to_char(clock_timestamp() at time zone 'UTC', 'YYMMDDHH24MISSUS');
begin
  execute format('alter function public.ob_email_events_parado(timestamptz, boolean) rename to %I',
                 'ob_email_events_parado' || v_suf);
  execute format('alter function public.ob_email_events_parado_limites() rename to %I',
                 'ob_email_events_parado_limites' || v_suf);
end;
$renomeia$;

do $confere$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_email_health_alerts(timestamptz, jsonb, jsonb)'::regprocedure)
       <> '83fc5bdffe3994e22f2315292b1a38b4'
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure)
       <> 'd7e585e96624d038f5efa6e23bf0b688' then
    raise exception 'alertas_08_rollback: as funções não voltaram ao md5 da 06b';
  end if;
  if exists (select 1 from pg_proc where pronamespace = 'public'::regnamespace
                                     and proname in ('ob_email_events_parado', 'ob_email_events_parado_limites')) then
    raise exception 'alertas_08_rollback: as funções novas continuam com o nome de produção';
  end if;
end;
$confere$;
