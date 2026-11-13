-- =============================================================================
-- alertas_08b_evento_sem_par · SUÍTE (tarefa 8.0b de prd-alertas-acionaveis, regra "evento sem par", K8.1 de 09/11)
--
-- Um `do $suite$` só, que termina SEMPRE em raise exception 'PLACAR …' → a transação volta inteira, com zero
-- resíduo. Sem a palavra de apagar linha (o execute_sql do MCP recusa). Antes de publicar, roda depois do texto da
-- migração na MESMA transação; depois, sozinha. Fora de :00/:15/:30/:45 (o reconcile pega a trava da fonte email).
-- Substitui a suíte da 8.0 (alertas_08_email_events_parado.test.sql), que testava a regra antiga.
--
-- Fixtures em março de 2032, cenários com ≥ 2 dias de distância (a janela de busca é 24 h): eventos do nosso cano em
-- outbound_events (provider_event_id 'zzt8b-…') e os pares do alimentador em email_events (dedupe_key
-- 'resend:zzt8b-…', tipo 'email.zzt8', que o gatilho de email_events ignora). Nada real cai nessas janelas.
-- Cenários (UTC): S1 qua 03/03 15:00 · S2 sáb 06/03 03:00 (bordas) · S3 qua 10/03 15:00 (o que conta)
--                 · S4 qua 17/03 15:00 (fonte e reconcile) · S5 qua 24/03 15:00 (motivo ⚪).
-- =============================================================================
do $suite$
declare
  v_r      record;
  v_l      record;
  v_x      text;
  v_n      int;
  v_txt    text;
  v_j      jsonb;
  v_falhas text[] := '{}';
  v_total  int := 0;
  c_esperado constant int := 36;
  t1 constant timestamptz := '2032-03-03 15:00:00+00';
  t2 constant timestamptz := '2032-03-06 03:00:00+00';
  t3 constant timestamptz := '2032-03-10 15:00:00+00';
  t4 constant timestamptz := '2032-03-17 15:00:00+00';
  t5 constant timestamptz := '2032-03-24 15:00:00+00';
  -- os trechos da migração, para a prova reversa
  c_o8 constant text := $o8$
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
$o8$;
  c_n8 constant text := $n8$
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
$n8$;
  c_e1 constant text := $e1$  v_quando       timestamptz;
$e1$;
  c_f1 constant text := $f1$  v_quando       timestamptz;
  v_horas        integer;
  v_minutos      integer;
$f1$;
  c_e2 constant text := $e2$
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
$e2$;
  c_f2 constant text := $f2$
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
$f2$;
  c_ok4 constant text := 'Os eventos que faltavam voltaram a ser gravados no email_events (o primeiro par chegou em 17/03 às 15:20 UTC). Os avisos de bounce se atualizam sozinhos.';
  c_sem constant text := 'Encerrado sem prova de solução: os eventos sem par saíram da janela de 24 h sem o par chegar ao email_events.';
begin
  create temp table _t8b (n text, ok boolean, msg text) on commit drop;
  create function pg_temp._ok(p_n text, p_ok boolean, p_msg text) returns void language sql as
    $f$ insert into pg_temp._t8b values (p_n, coalesce(p_ok, false), p_msg) $f$;
  -- n eventos de um cano (outbound_events), um por minuto a partir de p_ts, provider_event_id = p_pref || i
  create function pg_temp._oe(p_pref text, p_ts timestamptz, p_n int, p_provider text, p_canal text) returns void language sql as $f$
    insert into outbound_events (provider, channel, event_type, provider_event_id, payload, created_at)
    select p_provider, p_canal, 'delivered', p_pref || i, '{}'::jsonb, p_ts + (i - 1) * interval '1 minute'
      from generate_series(1, p_n) i
  $f$;
  -- o par do alimentador (email_events) para o evento p_pid, gravado em p_ts
  create function pg_temp._par(p_pid text, p_ts timestamptz) returns void language sql as $f$
    insert into email_events (provider, event_type, provider_event_id, dedupe_key, payload, created_at)
    values ('resend', 'email.zzt8', p_pid, 'resend:' || p_pid, '{}'::jsonb, p_ts)
  $f$;
  -- um evento qualquer gravado pelo alimentador (sem par no nosso cano)
  create function pg_temp._ee(p_ts timestamptz) returns void language sql as $f$
    insert into email_events (provider, event_type, provider_event_id, dedupe_key, payload, created_at)
    values ('resend', 'email.zzt8', 'zzt8b-solto-' || gen_random_uuid(), 'zzt8b-solto-' || gen_random_uuid(), '{}'::jsonb, p_ts)
  $f$;
  create function pg_temp._s(p_t timestamptz, p_aberta boolean) returns int language sql as $f$
    select count(*)::int from public.ob_email_events_parado(p_t, p_aberta)
  $f$;
  create function pg_temp._estado_email() returns jsonb language sql as $f$
    select coalesce(jsonb_agg(jsonb_build_object('alert_key', s.alert_key, 'severity', s.severity, 'title', s.title,
                                                 'detail', s.detail, 'notify', s.notify)), '[]'::jsonb)
      from ob_alert_state s
     where s.source = 'email' and s.alert_key <> 'email_events_parado'
  $f$;
  create function pg_temp._fonte_chave(p_t timestamptz) returns jsonb language sql as $f$
    select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb)
      from public.ob_email_health_alerts(p_t) a
     where a.alert_key = 'email_events_parado'
  $f$;

  -- ---------------------------------------------------------------- limites
  select * into v_l from public.ob_email_events_parado_limites();
  perform pg_temp._ok('01', v_l.eventos_minimos = 3 and v_l.minutos_sem_par = 30 and v_l.horas_busca = 24,
                      format('limites: 3 eventos, 30 min sem par, 24 h de busca (%s, %s, %s)',
                             v_l.eventos_minimos, v_l.minutos_sem_par, v_l.horas_busca));

  -- ---------------------------------------------------------------- S1: abre, texto (qua 03/03)
  perform pg_temp._ee(t1 - interval '3 hours');                          -- o último do alimentador: 12:00
  perform pg_temp._oe('zzt8b-a-', t1 - interval '60 minutes', 3, 'resend', 'email');   -- 14:00, 14:01, 14:02
  select * into v_r from public.ob_email_events_parado(t1, false);
  perform pg_temp._ok('02', found and v_r.alert_key = 'email_events_parado' and v_r.severity = 'warn' and v_r.notify
                            and v_r.title = 'Eventos de e-mail pararam de chegar aos avisos de bounce',
                      'abre 🟡 com notify: 3 eventos do nosso cano sem par há mais de 30 min');
  v_txt := v_r.detail;
  perform pg_temp._ok('03', v_txt like '3 evento(s) do Resend que o nosso webhook recebeu nas últimas 24 h não foram gravados na tabela email_events pelo sistema externo depois de 30 min (o mais antigo é de 03/03 às 14:00 UTC). Ele não grava nada desde 03/03 às 12:00 UTC: a parada é total.' || E'\n%',
                      'detalhe: quantos, desde quando, parada total: ' || left(coalesce(v_txt, '∅'), 300));
  perform pg_temp._ok('04', v_txt like '%ficam sem dados os avisos de bounce (da conta e por campanha), a supressão automática de domínio morto e o aviso de reclamação de spam%'
                            and v_txt like '%O que fazer: conferir se o sistema externo que grava o email_events está no ar%'
                            and v_txt like '%' || E'\n' || 'O aviso fecha quando não restar evento das últimas 24 h sem o par no email_events.'
                            and (length(v_txt) - length(replace(v_txt, E'\n', ''))) = 3,
                      'detalhe: o que fica cego, o que fazer e quando fecha, em 4 linhas');
  perform pg_temp._ok('05', position('@' in v_txt) = 0 and v_txt !~* 'zzt8' and position('normal fora' in v_txt) = 0,
                      'LGPD (sem endereço nem identificador) e sem o "normal fora do horário" (MI3)');
  perform pg_temp._par('zzt8b-a-3', t1 - interval '10 minutes');
  perform pg_temp._ok('06', pg_temp._s(t1, false) = 0 and pg_temp._s(t1, true) = 1,
                      'com o par de 1 dos 3: 2 sem par não abrem; aberta continua (retenção com 1 ou mais)');
  perform pg_temp._par('zzt8b-a-1', t1 - interval '9 minutes');
  perform pg_temp._par('zzt8b-a-2', t1 - interval '8 minutes');
  perform pg_temp._ok('07', pg_temp._s(t1, true) = 0, 'sem evento sem par, nem a aberta emite (fecha)');

  -- ---------------------------------------------------------------- S2: bordas, sábado de madrugada (06/03)
  perform pg_temp._oe('zzt8b-b-', t2 - interval '60 minutes', 2, 'resend', 'email');   -- 02:00, 02:01
  perform pg_temp._oe('zzt8b-b-3x', t2 - interval '30 minutes', 1, 'resend', 'email'); -- zzt8b-b-3x1 às 02:30:00
  perform pg_temp._ok('08', pg_temp._s(t2, false) = 0 and pg_temp._s(t2 + interval '1 second', false) = 1,
                      'o evento recebido em exatamente p_agora − 30 min ainda não conta; 1 s depois conta e abre (sábado 03:00)');
  perform pg_temp._par('zzt8b-b-1', t2 + interval '10 minutes');
  perform pg_temp._ok('09', pg_temp._s(t2 + interval '10 minutes', false) = 1
                            and pg_temp._s(t2 + interval '10 minutes 1 second', false) = 0
                            and pg_temp._s(t2 + interval '10 minutes 1 second', true) = 1,
                      'o par gravado em exatamente p_agora ainda não vale; 1 s depois vale (2 sem par: não abre, aberta retém)');
  perform pg_temp._ok('10', pg_temp._s('2032-03-07 02:30:00+00', true) = 1 and pg_temp._s('2032-03-07 02:30:01+00', true) = 0,
                      'janela de 24 h: o evento de 02:30:00 conta até 02:30:00 do dia seguinte; 1 s depois sai e a retenção acaba');
  select detail into v_txt from public.ob_email_events_parado(t2 + interval '1 second', false);
  perform pg_temp._ok('11', position('normal fora' in v_txt) = 0 and v_txt like '3 evento(s)%depois de 30 min (o mais antigo é de 06/03 às 02:00 UTC).%',
                      'sábado de madrugada: o texto não diz "normal" e conta os 3: ' || left(coalesce(v_txt, '∅'), 220));

  -- ---------------------------------------------------------------- S3: o que conta (qua 10/03)
  perform pg_temp._oe('zzt8b-c-', t3 - interval '60 minutes', 5, 'resend', 'email');
  for v_n in 1 .. 5 loop
    perform pg_temp._par('zzt8b-c-' || v_n, t3 - interval '6 hours');
  end loop;
  perform pg_temp._ok('12', pg_temp._s(t3, false) = 0,
                      'o NOSSO webhook atrasado (par do alimentador gravado 5 h antes, como em 24/07): não acusa o alimentador');
  perform pg_temp._oe('zzt8b-u-', t3 - interval '50 minutes', 5, 'unipile', 'linkedin');
  perform pg_temp._oe('zzt8b-l-', t3 - interval '50 minutes', 5, 'lemlist', 'email');
  perform pg_temp._oe('zzt8b-r-', t3 - interval '50 minutes', 5, 'resend', 'linkedin');
  perform pg_temp._ok('13', pg_temp._s(t3, false) = 0, 'outros canos (LinkedIn, lemlist, resend fora do e-mail) não contam');
  perform pg_temp._oe('zzt8b-d-', t3 - interval '50 minutes', 5, 'resend', 'email');
  for v_n in 1 .. 5 loop
    perform pg_temp._par('zzt8b-d-' || v_n, t3 - interval '50 minutes' + (v_n - 1) * interval '1 minute' + interval '20 minutes');
  end loop;
  perform pg_temp._ok('14', pg_temp._s(t3, false) = 0, 'par que chega em 20 min (antes dos 30): não conta');
  perform pg_temp._oe('zzt8b-e-', t3 - interval '45 minutes', 3, 'resend', 'email');
  perform pg_temp._ee(t3 - interval '5 minutes');
  select detail into v_txt from public.ob_email_events_parado(t3, false);
  perform pg_temp._ok('15', v_txt like '3 evento(s)%(o mais antigo é de 10/03 às 14:15 UTC). Ele segue gravando outros eventos (o último em 10/03 às 14:55 UTC): a falha é parcial, com eventos perdidos ou atrasados.' || E'\n%',
                      'falha parcial (o alimentador grava outros e perde estes): abre e diz que é parcial: ' || left(coalesce(v_txt, '∅'), 300));

  -- ---------------------------------------------------------------- S4: fonte email e reconcile (qua 17/03)
  perform pg_temp._oe('zzt8b-f-', t4 - interval '60 minutes', 3, 'resend', 'email');
  perform pg_temp._par('zzt8b-f-1', t4 + interval '20 minutes');
  perform pg_temp._par('zzt8b-f-2', t4 + interval '25 minutes');
  perform pg_temp._par('zzt8b-f-3', t4 + interval '50 minutes');
  select count(*), min(a.detail) into v_n, v_txt
    from public.ob_email_health_alerts(t4, '{}'::jsonb) a where a.alert_key = 'email_events_parado';
  perform pg_temp._ok('16', v_n = 1 and v_txt = (select z.detail from public.ob_email_events_parado(t4, false) z),
                      'a fonte email emite a chave 1 vez, com o mesmo texto da função (os pares de depois de p_agora não valem)');
  perform pg_temp._ok('17', exists (select 1 from public.ob_email_health_alerts(t4 + interval '30 minutes', '{"email_events_parado":"warn"}'::jsonb) a
                                     where a.alert_key = 'email_events_parado')
                            and not exists (select 1 from public.ob_email_health_alerts(t4 + interval '30 minutes', '{}'::jsonb) a
                                             where a.alert_key = 'email_events_parado'),
                      'retenção pela fonte: às 15:30 resta 1 sem par — aberta continua, fechada não abre');
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t4)) x;
  perform pg_temp._ok('18', jsonb_array_length(v_j) = 1
                            and v_j -> 0 ->> 'transition' = 'open' and v_j -> 0 ->> 'alert_key' = 'email_events_parado'
                            and v_j -> 0 ->> 'severity' = 'warn' and (v_j -> 0 ->> 'notify')::boolean,
                      'rodada 1 (15:00): só a abertura 🟡 com notify: ' || left(v_j::text, 200));
  perform pg_temp._ok('19', (select s.source = 'email' and s.severity = 'warn' from ob_alert_state s where s.alert_key = 'email_events_parado'),
                      'estado aberto na fonte email');
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t4 + interval '30 minutes')) x;
  perform pg_temp._ok('20', jsonb_array_length(pg_temp._fonte_chave(t4 + interval '30 minutes')) = 1 and jsonb_array_length(v_j) = 0,
                      'rodada 2 (15:30, 1 sem par): retida pelo estado, sem transição: ' || left(v_j::text, 200));
  update ob_alert_state set opened_at = t4 where alert_key = 'email_events_parado';
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t4 + interval '60 minutes')) x;
  perform pg_temp._ok('21', jsonb_array_length(v_j) = 1
                            and v_j -> 0 ->> 'transition' = 'recover' and v_j -> 0 ->> 'alert_key' = 'email_events_parado'
                            and v_j -> 0 ->> 'motivo_classe' = 'resolvido' and v_j -> 0 ->> 'motivo' = c_ok4
                            and (v_j -> 0 ->> 'notify')::boolean,
                      'rodada 3 (16:00, todos com par): fecha 🟢 com a hora do 1º par que voltou: ' || left(v_j::text, 300));
  perform pg_temp._ok('22', not exists (select 1 from ob_alert_state where alert_key = 'email_events_parado'),
                      'estado limpo depois do fechamento');
  perform pg_temp._ok('23', not exists (select a.alert_key from public.ob_email_health_alerts(t4, '{}'::jsonb) a
                                         group by a.alert_key having count(*) > 1),
                      'a fonte email dá uma linha por chave');

  -- ---------------------------------------------------------------- S5: motivo ⚪ e os vizinhos (qua 24/03)
  perform pg_temp._oe('zzt8b-g-', t5 - interval '60 minutes', 3, 'resend', 'email');
  perform pg_temp._oe('zzt8b-h-', t5 - interval '5 hours', 1, 'resend', 'email');   -- par atrasado, mas ANTES da abertura
  perform pg_temp._par('zzt8b-h-1', t5 - interval '2 hours');
  select * into v_r from public.ob_alert_motivo('email_events_parado', 'email', t5);
  perform pg_temp._ok('24', v_r.classe = 'encerrado' and v_r.motivo = c_sem,
                      'motivo ⚪ quando os pares não chegam depois da abertura (um par atrasado de ANTES dela não prova nada; o texto lê as 24 h dos limites): ' || coalesce(v_r.motivo, '∅'));
  perform pg_temp._par('zzt8b-g-2', t5 + interval '3 hours');
  select * into v_r from public.ob_alert_motivo('email_events_parado', 'email', t5);
  perform pg_temp._ok('25', v_r.classe = 'resolvido' and v_r.motivo like '%(o primeiro par chegou em 24/03 às 18:00 UTC)%',
                      'motivo 🟢 com o par que chegou 3 h depois da abertura: ' || coalesce(v_r.motivo, '∅'));
  select * into v_r from public.ob_alert_motivo('email_respostas_mudas', 'email', '2032-04-01 00:00+00');
  perform pg_temp._ok('26', v_r.classe = 'encerrado'
                            and v_r.motivo = 'Encerrado sem prova de solução: nenhuma resposta de e-mail chegou desde o aviso.',
                      'o ramo vizinho (sonda de respostas) segue igual: ' || coalesce(v_r.motivo, '∅'));
  begin
    perform pg_temp._s(null::timestamptz, false);
    perform pg_temp._ok('27', false, 'p_agora nulo devia ser recusado');
  exception when invalid_parameter_value then
    perform pg_temp._ok('27', sqlerrm = 'ob_email_events_parado: p_agora é obrigatório', 'p_agora nulo recusado: ' || sqlerrm);
  end;

  -- ---------------------------------------------------------------- prova reversa e corpos
  v_x := (select prosrc from pg_proc where oid = 'public.ob_email_events_parado(timestamptz,boolean)'::regprocedure);
  perform pg_temp._ok('28', v_x = c_n8 and md5(c_o8) = '5fa3d882c669012e9aef0ce1b3852ca7',
                      'prova reversa da função: o corpo vivo é o novo da migração e o de antes dá 5fa3d882');
  -- 11/11 (tarefa 10.0): fonte email 0ad45f1c e motivo 30d968d5 (chave resend_webhook_parado, 10 + 10b)
  -- 12/11 (tarefa 11.0): motivo 87741e39 (lado C e fechamento N de M; a fonte email não muda)
  v_txt := (select prosrc from pg_proc where oid = 'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure);
  perform pg_temp._ok('29', (length(v_txt) - length(replace(v_txt, c_f2, ''))) / length(c_f2) = 1
                            and (length(v_txt) - length(replace(v_txt, c_f1, ''))) / length(c_f1) = 1
                            and md5(replace(replace(v_txt, c_f2, c_e2), c_f1, c_e1)) = '4228cba96863c160f45ac5770d556680',
                      'prova reversa do motivo: desfazer as duas trocas dá a 8.0 + o ramo da chave resend_webhook_parado (11.0: 4228cba9)');
  select string_agg(p.oid::regprocedure::text || '=' || left(md5(p.prosrc), 8), ',' order by p.oid::regprocedure::text collate "C") into v_x
    from pg_proc p
   where p.oid in ('public.ob_email_events_parado(timestamptz,boolean)'::regprocedure,
                   'public.ob_email_events_parado_limites()'::regprocedure,
                   'public.ob_email_events_parado_limites_v08()'::regprocedure,
                   'public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure,
                   'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure,
                   'public.ob_engine_alerts()'::regprocedure,
                   'public.ob_tick(boolean,integer,boolean,text[])'::regprocedure,
                   'public.ob_email_respostas_mudas(timestamptz,boolean)'::regprocedure,
                   'public.ob_alert_reconcile_v2_aplicar(text,jsonb)'::regprocedure,
                   'public.ob_alert_reconcile_email()'::regprocedure,
                   'public.ob_alert_digest(integer)'::regprocedure);
  perform pg_temp._ok('30', v_x = 'ob_alert_digest(integer)=d4773d05,ob_alert_motivo(text,text,timestamp with time zone)=87741e39,ob_alert_reconcile_email()=7730e9fe,ob_alert_reconcile_v2_aplicar(text,jsonb)=f6338b6f,ob_email_events_parado(timestamp with time zone,boolean)=252f5a92,ob_email_events_parado_limites()=1df3d105,ob_email_events_parado_limites_v08()=eab72f0c,ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)=0ad45f1c,ob_email_respostas_mudas(timestamp with time zone,boolean)=7a813236,ob_engine_alerts()=85efb7fe,ob_tick(boolean,integer,boolean,text[])=066a986c',
                      'md5 dos corpos (fonte email, detector do motor e ob_tick intocados; a limites da 8.0 guardada): ' || v_x);
  perform pg_temp._ok('31', (select p.provolatile = 'i' and p.proconfig = array['search_path=""'] and not p.prosecdef
                                    and has_function_privilege('service_role', p.oid, 'execute')
                                    and not has_function_privilege('anon', p.oid, 'execute')
                                    and not has_function_privilege('authenticated', p.oid, 'execute')
                               from pg_proc p where p.oid = 'public.ob_email_events_parado_limites()'::regprocedure)
                        and (select p.provolatile = 's' and p.proconfig = array['search_path=public'] and not p.prosecdef
                                    and has_function_privilege('service_role', p.oid, 'execute')
                                    and not has_function_privilege('anon', p.oid, 'execute')
                               from pg_proc p where p.oid = 'public.ob_email_events_parado(timestamptz,boolean)'::regprocedure),
                      'limites immutable com search_path vazio; a chave stable, invoker; as duas só para service_role');
  perform pg_temp._ok('32', (select p.proacl::text = '{postgres=X/postgres}' from pg_proc p
                              where p.oid = 'public.ob_email_events_parado_limites_v08()'::regprocedure),
                      'a limites da 8.0 ficou guardada e fechada (só o dono)');
  perform pg_temp._ok('33', (select bool_and(p.prosecdef and p.proconfig = '{search_path=public}' and p.provolatile = 's'
                                         and not has_function_privilege('anon', p.oid, 'execute'))
                               from pg_proc p where p.oid in ('public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure,
                                                              'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure)),
                      'fonte email e motivo seguem security definer, stable, search_path=public, fechados para anon');
  perform pg_temp._ok('34', (select count(*) from cron.job where active and jobname in
                               ('ob_engine_alert', 'ob_alert_digest', 'ob_email_higiene', 'ob_tick_email', 'ob_tick_linkedin')) = 5
                        and not exists (select 1 from cron.job where command like '%email_events_parado%'),
                      'crons 38, 80, higiene e os 2 ticks ativos; nenhum cron próprio da chave');
  v_x := (select prosrc from pg_proc where oid = 'public.ob_email_events_parado(timestamptz,boolean)'::regprocedure);
  perform pg_temp._ok('35', position('make_interval(hours => l.horas_busca)' in v_x) > 0
                            and position('make_interval(mins => l.minutos_sem_par)' in v_x) > 0
                            and position('l.eventos_minimos' in v_x) > 0
                            and position('l.horas_busca, l.minutos_sem_par,' in v_x) > 0
                            and v_x !~ 'últimas 24|depois de 30|últimas \d+ h|depois de \d+ min',
                      'os números da regra e do texto vêm dos limites, nada fixo no corpo (MI2)');
  perform pg_temp._ok('36', (select count(*) from _t8b where n <> '36') = c_esperado - 1, 'contagem de asserções');

  select count(*), coalesce(array_agg(n || ' ' || msg order by n) filter (where not ok), '{}')
    into v_total, v_falhas from _t8b;
  raise exception 'PLACAR alertas_08b: %/% ok (esperado %)%', v_total - cardinality(v_falhas), v_total, c_esperado,
    case when cardinality(v_falhas) > 0 then E' · FALHAS:\n' || array_to_string(v_falhas, E'\n') else '' end;
end;
$suite$;
