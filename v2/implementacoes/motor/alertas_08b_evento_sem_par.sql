-- =============================================================================
-- alertas_08b_evento_sem_par  |  tarefa 8.0b de prd-alertas-acionaveis (decisão K8.1 da Karime, 09/11/2026)
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). Parte do estado da 8.0 (20261109135041): ob_email_events_parado
--   5fa3d882…, ob_email_events_parado_limites eab72f0c…, ob_alert_motivo 87067e8b…, ob_email_health_alerts 561c2823….
--
-- POR QUÊ (review ME1 da 8.0)
--   A 8.0 olhava o silêncio total do email_events ("60 min sem nada com ≥ 10 eventos no nosso cano"). Os dois canos
--   recebem o mesmo evento do Resend com a mesma chave (email_events.dedupe_key = 'resend:' || provider_event_id):
--   comparar evento a evento pega o que a regra velha deixava passar — 16/10 (46 min vazio) e 29/10 (atrasos de até
--   45 min com o resto fluindo) —, avisa o 08/10 mais cedo e não acusa o alimentador quando o atrasado é o NOSSO
--   webhook (24/07: o par do alimentador já existia). Medida de 60 dias (10/09 → 09/11, 126.119 pares, nenhum sem
--   par): p50 0,6 s quando o email_events chega depois e 0,07 s quando o nosso chega depois; o nosso atrasou no máximo
--   1 min 56 s; o email_events atrasou mais de 30 min em 2.943 eventos, todos em 08/10 (até 20 h 06 min), 16/10 (até
--   3 h 01 min) e 29/10 (até 45 min). Em 24/07 o nosso atrasou até 8 h 27 min. (A medida de "7 dias, máximo 9 s" do
--   cabeçalho da 8.0 valia só para 02–09/11.)
--
-- O QUE MUDA
--   ob_email_events_parado_limites()   a de 8.0 (60 min, 10 eventos) é RENOMEADA para
--     ob_email_events_parado_limites_v08 e fechada (o tipo de retorno muda; o apply_migration recusa DROP). A nova,
--     immutable, é o único lugar dos limites: 3 eventos, 30 min sem par, 24 h de janela de busca.
--   ob_email_events_parado(p_agora, p_aberta)   patch âncora-aborta do corpo inteiro: abre com ≥ 3 eventos do nosso
--     cano, recebidos nas últimas 24 h e há mais de 30 min, sem o par no email_events; retém enquanto restar 1; o texto
--     diz quantos, desde quando e se a parada é total ou parcial, com os números lidos dos limites (MI2) e sem o
--     "normal fora do horário de envio" (MI3).
--   ob_alert_motivo   patch âncora-aborta: 🟢 com a hora do primeiro par que voltou para um evento que estava sem par
--     na abertura; ⚪ se os eventos sem par saírem da janela sem o par.
-- NÃO MUDA: ob_email_health_alerts (561c2823, chama a mesma assinatura), ob_engine_alerts, ob_tick, crons,
--   campanhas, matrículas, remetentes, a edge ob-engine-alert.
-- ROLLBACK: motor/alertas_08b_rollback.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: o estado de partida é o da 8.0
-- -----------------------------------------------------------------------------
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_events_parado(timestamptz, boolean)', '5fa3d882c669012e9aef0ce1b3852ca7'),
      ('public.ob_email_events_parado_limites()', 'eab72f0c25305ec45c09711b9a66da55'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '87067e8b48407d3a179c6b0c13827d6a'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '561c28239bde84ace02390aacea854d9'),
      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_08b: % mudou (esperado %): migração abortada', r.f, r.m;
    end if;
  end loop;
  if exists (select 1 from pg_proc p
              where p.pronamespace = 'public'::regnamespace and p.proname = 'ob_email_events_parado_limites_v08') then
    raise exception 'alertas_08b: ob_email_events_parado_limites_v08 já existe: migração abortada';
  end if;
end;
$guarda$;

-- -----------------------------------------------------------------------------
-- 1) Limites: a de 8.0 sai do nome de produção (fica para o rollback), a nova entra
-- -----------------------------------------------------------------------------
revoke all on function public.ob_email_events_parado_limites() from service_role;
alter function public.ob_email_events_parado_limites() rename to ob_email_events_parado_limites_v08;
comment on function public.ob_email_events_parado_limites_v08() is
  'Tarefa 8.0 (aposentada pela 8.0b em 09/11): limites da regra antiga do email_events_parado (60 min sem evento, 10 eventos). Sem uso; alertas_08b_rollback.sql a devolve.';

create function public.ob_email_events_parado_limites()
returns table (eventos_minimos integer, minutos_sem_par integer, horas_busca integer)
language sql
immutable
parallel safe
set search_path = ''
as $$
  -- Aviso "email_events parado" (tarefa 8.0b, decisão K8.1 da Karime de 09/11: regra "evento sem par"). ÚNICO lugar
  -- dos limites; o texto do aviso e o motivo do fechamento leem daqui.
  --   eventos_minimos 3 · minutos_sem_par 30 · horas_busca 24 (a janela em que se procuram os eventos sem par).
  -- horas_busca 24: desde 10/08 todo intervalo de 24 h teve ≥ 4 eventos no nosso cano e o maior buraco entre dois
  -- eventos foi de 16,3 h (domingo → segunda), então uma parada que começa no fim de semana abre e fica retida; 48 h
  -- dobraria o custo (até ~12.500 candidatos por rodada). Reprodução de 03/06 a 09/11 a cada 15 min: 3 aberturas, as
  -- três falhas do alimentador (08/10, 16/10, 29/10); ver 8_task.md (8.0b).
  -- Mudar um limite é trocar este corpo (decisão da Karime).
  select 3, 30, 24
$$;

comment on function public.ob_email_events_parado_limites() is
  'Tarefa 8.0b (prd-alertas-acionaveis, K8.1): único lugar dos limites do aviso email_events_parado (3 eventos do nosso cano sem par no email_events há mais de 30 min, nas últimas 24 h).';
revoke all on function public.ob_email_events_parado_limites() from public, anon, authenticated;
grant execute on function public.ob_email_events_parado_limites() to service_role;

-- -----------------------------------------------------------------------------
-- 2) Patches âncora-aborta: cada par (de, para) aparece 1 vez antes e depois; prova reversa = md5 de antes
-- -----------------------------------------------------------------------------
create or replace function pg_temp._a08b_patch(p_sig regprocedure, p_md5_antes text, p_trocas text[])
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

-- 2a) ob_email_events_parado: o corpo inteiro (a âncora é o corpo da 8.0)
select pg_temp._a08b_patch('public.ob_email_events_parado(timestamptz, boolean)'::regprocedure,
  '5fa3d882c669012e9aef0ce1b3852ca7',
  array[$o8$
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
$o8$,
        $n8$
declare
  l        record;
  v_n      integer;
  v_desde  timestamptz;
  v_ultima timestamptz;
begin
  -- Chave email_events_parado da fonte email (tarefa 8.0, K3; regra "evento sem par" desde a 8.0b, K8.1 de 09/11).
  -- O email_events é gravado por um sistema externo (rpc ingest_email_event_v1); o outbound_events (provider
  -- 'resend', canal 'email') pelo nosso resend-webhook. Os dois recebem o mesmo evento do Resend com a mesma chave:
  -- email_events.dedupe_key = 'resend:' || outbound_events.provider_event_id (índice único uq_email_events_dedupe_key).
  -- Abre: ≥ N eventos do nosso cano recebidos em [p_agora − H, p_agora − M) sem o par no email_events gravado antes
  -- de p_agora, em qualquer dia e hora (ob_email_events_parado_limites: N, M, H). Retenção (p_aberta): continua
  -- emitida enquanto restar 1 evento sem par na janela. O nosso webhook atrasado não conta: o par do alimentador já
  -- existe (24/07). created_at é a hora de gravação no banco (default now()), então vale para qualquer p_agora.
  -- LGPD: só contagens e horários; nenhum endereço.
  if p_agora is null then
    raise exception 'ob_email_events_parado: p_agora é obrigatório' using errcode = 'invalid_parameter_value';
  end if;
  select * into l from public.ob_email_events_parado_limites();

  select count(*)::integer, min(o.created_at) into v_n, v_desde
    from outbound_events o
   where o.provider = 'resend'
     and o.channel = 'email'
     and o.created_at >= p_agora - make_interval(hours => l.horas_busca)
     and o.created_at <  p_agora - make_interval(mins => l.minutos_sem_par)
     and not exists (select 1
                       from email_events e
                      where e.dedupe_key = 'resend:' || o.provider_event_id
                        and e.created_at < p_agora);

  if v_n < (case when coalesce(p_aberta, false) then 1 else l.eventos_minimos end) then
    return;
  end if;

  -- o último evento gravado no email_events antes de p_agora (parada total × parcial): varredura solta pelo índice
  -- (event_type, created_at desc), um tipo por vez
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

  return query
  select 'email_events_parado'::text,
         'warn'::text,
         'Eventos de e-mail pararam de chegar aos avisos de bounce'::text,
         format('%s evento(s) do Resend que o nosso webhook recebeu nas últimas %s h não foram gravados na tabela email_events pelo sistema externo depois de %s min (o mais antigo é de %s UTC).',
                public.ob_alert_num_texto(v_n), l.horas_busca, l.minutos_sem_par,
                to_char(v_desde at time zone 'UTC', 'DD/MM "às" HH24:MI'))
         || case when v_ultima is null then ' Ele não tem nenhum evento gravado: a parada é total.'
                 when v_ultima < v_desde
                 then format(' Ele não grava nada desde %s UTC: a parada é total.',
                             to_char(v_ultima at time zone 'UTC', 'DD/MM "às" HH24:MI'))
                 else format(' Ele segue gravando outros eventos (o último em %s UTC): a falha é parcial, com eventos perdidos ou atrasados.',
                             to_char(v_ultima at time zone 'UTC', 'DD/MM "às" HH24:MI'))
            end
         || E'\n' || 'Enquanto isso, ficam sem dados os avisos de bounce (da conta e por campanha), a supressão automática de domínio morto e o aviso de reclamação de spam — e nenhum deles avisa sozinho. Os envios e o registro das respostas não dependem dele.'
         || E'\n' || 'O que fazer: conferir se o sistema externo que grava o email_events está no ar e se o webhook do Resend para ele está ativo. Quando ele voltar, os eventos atrasados entram e os avisos de bounce se atualizam sozinhos.'
         || E'\n' || format('O aviso fecha quando não restar evento das últimas %s h sem o par no email_events.', l.horas_busca),
         true;
end;
$n8$]);

-- 2b) ob_alert_motivo: duas variáveis e o ramo da chave
select pg_temp._a08b_patch('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure,
  '87067e8b48407d3a179c6b0c13827d6a',
  array[$e1$  v_quando       timestamptz;
$e1$,
        $f1$  v_quando       timestamptz;
  v_horas        integer;
  v_minutos      integer;
$f1$,
        $e2$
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
$e2$,
        $f2$
    -- tarefa 8.0b (K8.1): 🟢 quando os pares voltaram — o primeiro par gravado no email_events depois da abertura para
    -- um evento do nosso cano que já estava sem par nela (recebido na janela de busca até M min antes da abertura)
    elsif p_alert_key = 'email_events_parado' then
      select l.horas_busca, l.minutos_sem_par into v_horas, v_minutos from public.ob_email_events_parado_limites() l;
      select min(e.created_at) into v_quando
        from outbound_events o
        join email_events e on e.dedupe_key = 'resend:' || o.provider_event_id
       where o.provider = 'resend'
         and o.channel = 'email'
         and o.created_at >= p_opened_at - make_interval(hours => v_horas)
         and o.created_at <  p_opened_at - make_interval(mins => v_minutos)
         and e.created_at > p_opened_at;
      if v_quando is not null then
        classe := 'resolvido';
        motivo := 'Os eventos que faltavam voltaram a ser gravados no email_events (o primeiro par chegou em '
                  || to_char(v_quando at time zone 'UTC', 'DD/MM "às" HH24:MI')
                  || ' UTC). Os avisos de bounce se atualizam sozinhos.';
      else
        classe := 'encerrado';
        motivo := format('Encerrado sem prova de solução: os eventos sem par saíram da janela de %s h sem o par chegar ao email_events.', v_horas);
      end if;
$f2$]);

comment on function public.ob_email_events_parado(timestamptz, boolean) is
  'Tarefa 8.0b (prd-alertas-acionaveis, K8.1): chave email_events_parado da fonte email — eventos do resend-webhook (outbound_events) sem o par no email_events do alimentador externo; p_aberta = retenção enquanto restar evento sem par.';

-- -----------------------------------------------------------------------------
-- 3) Conferência: corpos gravados, a limites antiga fechada e as peças intocadas
-- -----------------------------------------------------------------------------
do $confere$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_events_parado(timestamptz, boolean)', '252f5a92d85d73dbb2e41be766fd5ae2'),
      ('public.ob_email_events_parado_limites()', '1df3d105e00683703d5b08a2bcc41f18'),
      ('public.ob_email_events_parado_limites_v08()', 'eab72f0c25305ec45c09711b9a66da55'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '2fd40e72c50afa2d8a3a50eb718d4724'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '561c28239bde84ace02390aacea854d9'),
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
      raise exception 'alertas_08b: % com md5 % (esperado %)', r.f,
        (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure), r.m;
    end if;
  end loop;
  if (select p.proacl::text from pg_proc p where p.oid = 'public.ob_email_events_parado_limites()'::regprocedure)
       is distinct from '{postgres=X/postgres,service_role=X/postgres}'
     or (select p.proacl::text from pg_proc p where p.oid = 'public.ob_email_events_parado(timestamptz, boolean)'::regprocedure)
       is distinct from '{postgres=X/postgres,service_role=X/postgres}'
     or (select p.proacl::text from pg_proc p where p.oid = 'public.ob_email_events_parado_limites_v08()'::regprocedure)
       is distinct from '{postgres=X/postgres}' then
    raise exception 'alertas_08b: grants diferentes do esperado';
  end if;
end;
$confere$;
