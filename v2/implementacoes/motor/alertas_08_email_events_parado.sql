-- =============================================================================
-- alertas_08_email_events_parado  |  tarefa 8.0 de prd-alertas-acionaveis (decisão K3 da Karime, 09/11/2026)
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). Parte do estado da 06b (20261106215732):
--   ob_email_health_alerts 83fc5bdf…, ob_alert_motivo d7e585e9… (a guarda confere os dois e as peças intocadas).
--
-- POR QUÊ
--   O email_events é gravado por um sistema EXTERNO da Karime (cliente axios, rpc ingest_email_event_v1). O nosso
--   resend-webhook grava o outbound_events (provider 'resend', canal 'email'). Os dois recebem os mesmos eventos do
--   Resend no mesmo segundo (atraso medido de 7 dias: p50 0,5 s, p99,9 4,9 s, máximo 9 s). A fonte email lê o
--   email_events: os avisos de bounce (resend_conta_bounce, bounce_invalido:*, bounce_bloqueio:*) e a higiene
--   (ob_email_higiene_eventos_v2: supressão de domínio morto e aviso de reclamação de spam). Se o alimentador para,
--   tudo isso fica cego sem aviso nenhum — em 08/10 ele ficou parado de 03:36 a 19:36 UTC.
--
-- O QUE MUDA
--   ob_email_events_parado_limites()   nova, immutable: o ÚNICO lugar dos limites (60 min, 10 eventos).
--   ob_email_events_parado(p_agora, p_aberta)   nova, stable: a chave email_events_parado, 🟡 warn com notify.
--     Abre quando, em [p_agora − 60 min, p_agora), o outbound_events (resend/email) recebeu ≥ 10 eventos e o
--     email_events nenhum — em qualquer dia e hora. Retenção (p_aberta): fica emitida enquanto o email_events não
--     receber nada na última hora, com qualquer volume. O último evento do email_events vem de uma varredura solta
--     pelo índice idx_email_events_type_time (um tipo de evento por vez): a tabela não tem índice só em created_at.
--   ob_email_health_alerts   patch âncora-aborta: acrescenta a chave depois da sonda de respostas, com
--     p_aberta = v_abertos ? 'email_events_parado' (o mesmo estado da histerese).
--   ob_alert_motivo   patch âncora-aborta: 🟢 "O alimentador voltou a gravar os eventos de e-mail (o primeiro em
--     DD/MM às HH:MI UTC)…" com evento no email_events depois de opened_at; senão ⚪ sem prova de solução.
-- NÃO MUDA: ob_engine_alerts, ob_tick, crons, campanhas, matrículas, remetentes, a edge ob-engine-alert.
-- ROLLBACK: motor/alertas_08_rollback.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: o estado de partida é o da 06b e a chave ainda não existe
-- -----------------------------------------------------------------------------
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '83fc5bdffe3994e22f2315292b1a38b4'),
      ('public.ob_alert_motivo(text, text, timestamptz)', 'd7e585e96624d038f5efa6e23bf0b688'),
      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c'),
      ('public.ob_email_respostas_mudas(timestamptz, boolean)', '7a8132360b23f8e0cebaf62869083cb1'),
      ('public.ob_email_respostas_limites()', '449fc410b7815087a04f43027cb4fa55')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_08: % mudou (esperado %): migração abortada', r.f, r.m;
    end if;
  end loop;
  if exists (select 1 from pg_proc p
              where p.pronamespace = 'public'::regnamespace
                and p.proname in ('ob_email_events_parado', 'ob_email_events_parado_limites')) then
    raise exception 'alertas_08: as funções novas já existem: migração abortada';
  end if;
  if exists (select 1 from ob_alert_state s where s.alert_key = 'email_events_parado') then
    raise exception 'alertas_08: já há estado para email_events_parado: migração abortada';
  end if;
end;
$guarda$;

-- -----------------------------------------------------------------------------
-- 1) Funções novas
-- -----------------------------------------------------------------------------
create function public.ob_email_events_parado_limites()
returns table (minutos_sem_evento integer, eventos_minimos integer)
language sql
immutable
parallel safe
set search_path = ''
as $$
  -- Aviso "email_events parado" (tarefa 8.0, decisão K3 da Karime de 09/11): ÚNICO lugar dos limites.
  --   minutos_sem_evento 60 · eventos_minimos 10 no outbound_events (resend/email) nesses mesmos 60 minutos.
  -- Calibração (reprodução de 09/09 a 09/11 a cada 15 min; ver 8_task.md): com 10, 1 abertura em 60 dias, a de
  -- 08/10 (11:15 → 19:45 UTC). As outras janelas com o email_events vazio desde 03/06 (24/07 e 19/08) tinham 1 a 3
  -- eventos e eram atraso de um cano em relação ao outro, não parada: com menos de 4 eventos elas abririam.
  -- Mudar um limite é trocar este corpo (decisão da Karime).
  select 60, 10
$$;

create function public.ob_email_events_parado(p_agora timestamptz, p_aberta boolean default false)
returns table (alert_key text, severity text, title text, detail text, notify boolean)
language plpgsql
stable
set search_path = public
as $$
declare
  l        record;
  v_ultima timestamptz;
  v_oe     integer;
  v_min    integer;
begin
  -- Chave email_events_parado da fonte email (tarefa 8.0, K3). O email_events é gravado por um sistema externo
  -- (rpc ingest_email_event_v1); o outbound_events (provider 'resend', canal 'email') pelo nosso resend-webhook, com
  -- os mesmos eventos do Resend. Abre: nenhum evento no email_events em [p_agora − M, p_agora) e ≥ N no
  -- outbound_events na mesma janela, em qualquer dia e hora (ob_email_events_parado_limites). Retenção (p_aberta):
  -- continua emitida enquanto o email_events não receber nada na janela, com qualquer volume. created_at é a hora
  -- de gravação no banco (default now()), então a avaliação vale para qualquer p_agora (reprodução histórica).
  -- LGPD: só contagens e horários; nenhum endereço.
  if p_agora is null then
    raise exception 'ob_email_events_parado: p_agora é obrigatório' using errcode = 'invalid_parameter_value';
  end if;
  select * into l from public.ob_email_events_parado_limites();

  -- o último evento gravado antes de p_agora: varredura solta pelo índice (event_type, created_at desc), um tipo
  -- por vez (a tabela não tem índice só em created_at; ~10 leituras de índice no lugar de varrer 600 MB)
  with recursive tipos (t) as (
    select min(e.event_type) from email_events e
    union all
    select (select min(e.event_type) from email_events e where e.event_type > tipos.t)
      from tipos
     where tipos.t is not null
  )
  select max(u.ultima) into v_ultima
    from tipos
    cross join lateral (
      select max(e.created_at) as ultima
        from email_events e
       where e.event_type = tipos.t
         and e.created_at < p_agora
    ) u
   where tipos.t is not null;

  if v_ultima >= p_agora - make_interval(mins => l.minutos_sem_evento) then
    return;
  end if;

  select count(*)::integer into v_oe
    from outbound_events o
   where o.provider = 'resend'
     and o.channel = 'email'
     and o.created_at >= p_agora - make_interval(mins => l.minutos_sem_evento)
     and o.created_at <  p_agora;

  if not coalesce(p_aberta, false) and v_oe < l.eventos_minimos then
    return;
  end if;

  v_min := floor(extract(epoch from p_agora - v_ultima) / 60)::integer;

  return query
  select 'email_events_parado'::text,
         'warn'::text,
         'Eventos de e-mail pararam de chegar aos avisos de bounce'::text,
         'O sistema externo que grava os eventos do Resend na tabela email_events não grava nada '
         || case when v_ultima is null then '(nenhum evento registrado)'
                 else format('desde %s UTC (há %s)',
                             to_char(v_ultima at time zone 'UTC', 'DD/MM "às" HH24:MI'),
                             case when v_min < 60 then v_min || ' min'
                                  else (v_min / 60) || ' h ' || lpad((v_min % 60)::text, 2, '0') || ' min' end)
            end
         || case when v_oe > 0
                 then format(', enquanto o nosso webhook do Resend segue recebendo: %s evento(s) na última hora.',
                             public.ob_alert_num_texto(v_oe))
                 else '. O nosso webhook do Resend também não recebeu nada na última hora (normal fora do horário de envio).'
            end
         || E'\n' || 'Enquanto ele estiver parado, ficam sem dados os avisos de bounce (da conta e por campanha), a supressão automática de domínio morto e o aviso de reclamação de spam — e nenhum deles avisa sozinho. Os envios e o registro das respostas não dependem dele.'
         || E'\n' || 'O que fazer: conferir se o sistema externo que grava o email_events está no ar e se o webhook do Resend para ele está ativo. Quando ele voltar, os eventos atrasados entram e os avisos de bounce se atualizam sozinhos.'
         || E'\n' || 'O aviso fecha quando o email_events voltar a receber eventos.',
         true;
end;
$$;

comment on function public.ob_email_events_parado_limites() is
  'Tarefa 8.0 (prd-alertas-acionaveis, K3): único lugar dos limites do aviso email_events_parado (60 min sem evento no email_events com 10+ eventos no outbound_events resend/email).';
comment on function public.ob_email_events_parado(timestamptz, boolean) is
  'Tarefa 8.0 (prd-alertas-acionaveis, K3): chave email_events_parado da fonte email — o alimentador externo do email_events parou enquanto o resend-webhook segue recebendo; p_aberta = retenção até o email_events voltar a receber.';

revoke all on function public.ob_email_events_parado_limites() from public, anon, authenticated;
revoke all on function public.ob_email_events_parado(timestamptz, boolean) from public, anon, authenticated;
grant execute on function public.ob_email_events_parado_limites() to service_role;
grant execute on function public.ob_email_events_parado(timestamptz, boolean) to service_role;

-- -----------------------------------------------------------------------------
-- 2) Patches âncora-aborta: cada par (de, para) aparece 1 vez antes e depois; prova reversa = md5 de antes
-- -----------------------------------------------------------------------------
create function pg_temp._a08_patch(p_sig regprocedure, p_md5_antes text, p_trocas text[])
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

-- 2a) ob_email_health_alerts: a chave nova depois da sonda de respostas
select pg_temp._a08_patch('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)'::regprocedure,
  '83fc5bdffe3994e22f2315292b1a38b4',
  array[
$a1$    from public.ob_email_respostas_mudas(p_agora, v_abertos ? 'email_respostas_mudas') m;
$a1$,
$b1$    from public.ob_email_respostas_mudas(p_agora, v_abertos ? 'email_respostas_mudas') m;

  -- tarefa 8.0 (K3): o alimentador externo do email_events parou enquanto o resend-webhook segue recebendo;
  -- retenção pela chave já aberta (v_abertos). Avaliável em qualquer p_agora (reprodução histórica).
  return query
  select z.alert_key, z.severity, z.title, z.detail, z.notify
    from public.ob_email_events_parado(p_agora, v_abertos ? 'email_events_parado') z;
$b1$
  ]);

-- 2b) ob_alert_motivo: 🟢 com o primeiro evento gravado no email_events depois da abertura
select pg_temp._a08_patch('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure,
  'd7e585e96624d038f5efa6e23bf0b688',
  array[
$c1$        motivo := 'Encerrado sem prova de solução: nenhuma resposta de e-mail chegou desde o aviso.';
      end if;
$c1$,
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
$d1$
  ]);

-- -----------------------------------------------------------------------------
-- 3) Conferência: corpos gravados e peças intocadas
-- -----------------------------------------------------------------------------
do $confere$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '561c28239bde84ace02390aacea854d9'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '87067e8b48407d3a179c6b0c13827d6a'),
      ('public.ob_email_events_parado(timestamptz, boolean)', '5fa3d882c669012e9aef0ce1b3852ca7'),
      ('public.ob_email_events_parado_limites()', 'eab72f0c25305ec45c09711b9a66da55'),
      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c'),
      ('public.ob_email_respostas_mudas(timestamptz, boolean)', '7a8132360b23f8e0cebaf62869083cb1'),
      ('public.ob_email_respostas_limites()', '449fc410b7815087a04f43027cb4fa55'),
      ('public.ob_motor_limite_sem_envio(numeric)', 'ee20aee4096e228bed32bdcdedfa7829'),
      ('public.ob_alert_reconcile_v2(text)', '10357d91ae8b5f1f643e004e30cdfbba'),
      ('public.ob_alert_reconcile_v2_aplicar(text, jsonb)', 'f6338b6f90ef4a38833a7875bbc07899'),
      ('public.ob_alert_reconcile_email()', '7730e9fe1b304b0ea3da7bdb024408f8'),
      ('public.ob_email_higiene_eventos_v2(timestamptz, uuid, timestamptz, integer)', '8da6fbf1823db37a688ace50bbb7252f'),
      ('public.ob_email_higiene_vigia(timestamptz)', 'c0c5cbecffaf41efcd1dd750d9a0b0e0'),
      ('public.ob_alert_digest(integer)', 'd4773d05d7f3ffcc0d825d4a0d4c3247')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_08: % com md5 % (esperado %)', r.f,
        (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure), r.m;
    end if;
  end loop;
  if (select p.proacl::text from pg_proc p where p.oid = 'public.ob_email_events_parado(timestamptz, boolean)'::regprocedure)
     is distinct from '{postgres=X/postgres,service_role=X/postgres}'
     or (select p.proacl::text from pg_proc p where p.oid = 'public.ob_email_events_parado_limites()'::regprocedure)
     is distinct from '{postgres=X/postgres,service_role=X/postgres}' then
    raise exception 'alertas_08: grants das funções novas diferentes do padrão';
  end if;
end;
$confere$;
