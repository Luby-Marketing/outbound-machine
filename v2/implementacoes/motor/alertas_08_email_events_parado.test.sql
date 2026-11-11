-- =============================================================================
-- alertas_08_email_events_parado · SUÍTE (tarefa 8.0 de prd-alertas-acionaveis, decisão K3 de 09/11/2026)
--
-- Um `do $suite$` só, que termina SEMPRE em raise exception 'PLACAR …' → a transação volta inteira, com zero
-- resíduo. Sem a palavra de apagar linha (o execute_sql do MCP recusa). Antes de publicar, roda depois do texto da
-- migração na MESMA transação; depois, sozinha. Fora de :00/:15/:30/:45 (o reconcile pega a trava da fonte email).
--
-- Fixtures em março de 2032, cenários separados por dias: eventos do alimentador externo em email_events (tipos
-- 'email.zzt8…', que o gatilho de email_events ignora) e do nosso webhook em outbound_events (provider 'resend',
-- canal 'email'; 'zzt8-…' em provider_event_id). Nada real cai nessas janelas: o último evento real do email_events é
-- de 2026, então em 2032 o detector só vê a fixture.
-- Cenários (UTC): S1 qua 03/03 15:00 · S2 dom 07/03 03:00 · S3 qua 10/03 15:00 · S4 qua 17/03 15:00 (reconcile)
--                 · S5 qua 24/03 15:00 (motivo 🟢) · motivo ⚪ depois de todas as fixtures (01/04).
-- =============================================================================
do $suite$
declare
  v_r      record;
  v_x      text;
  v_n      int;
  v_txt    text;
  v_j      jsonb;
  v_def    text;
  v_falhas text[] := '{}';
  v_total  int := 0;
  c_esperado constant int := 38;
  t1 constant timestamptz := '2032-03-03 15:00:00+00';
  t2 constant timestamptz := '2032-03-07 03:00:00+00';
  t3 constant timestamptz := '2032-03-10 15:00:00+00';
  t4 constant timestamptz := '2032-03-17 15:00:00+00';
  t5 constant timestamptz := '2032-03-24 15:00:00+00';
  -- os trechos da migração, para a prova reversa
  c_a1 constant text := $a1$    from public.ob_email_respostas_mudas(p_agora, v_abertos ? 'email_respostas_mudas') m;
$a1$;
  c_b1 constant text := $b1$    from public.ob_email_respostas_mudas(p_agora, v_abertos ? 'email_respostas_mudas') m;

  -- tarefa 8.0 (K3): o alimentador externo do email_events parou enquanto o resend-webhook segue recebendo;
  -- retenção pela chave já aberta (v_abertos). Avaliável em qualquer p_agora (reprodução histórica).
  return query
  select z.alert_key, z.severity, z.title, z.detail, z.notify
    from public.ob_email_events_parado(p_agora, v_abertos ? 'email_events_parado') z;
$b1$;
  c_c1 constant text := $c1$        motivo := 'Encerrado sem prova de solução: nenhuma resposta de e-mail chegou desde o aviso.';
      end if;
$c1$;
  c_d1 constant text := $d1$        motivo := 'Encerrado sem prova de solução: nenhuma resposta de e-mail chegou desde o aviso.';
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
$d1$;
  c_ok4 constant text := 'O alimentador voltou a gravar os eventos de e-mail (o primeiro em 17/03 às 17:20 UTC). Os eventos atrasados entram e os avisos de bounce se atualizam sozinhos.';
  c_ok5 constant text := 'O alimentador voltou a gravar os eventos de e-mail (o primeiro em 24/03 às 15:20 UTC). Os eventos atrasados entram e os avisos de bounce se atualizam sozinhos.';
  c_sem constant text := 'Encerrado sem prova de solução: nenhum evento de e-mail foi gravado no email_events desde o aviso.';
begin
  create temp table _t80 (n text, ok boolean, msg text) on commit drop;
  create function pg_temp._ok(p_n text, p_ok boolean, p_msg text) returns void language sql as
    $f$ insert into pg_temp._t80 values (p_n, coalesce(p_ok, false), p_msg) $f$;
  -- evento gravado pelo alimentador externo (email_events)
  create function pg_temp._ee(p_tipo text, p_ts timestamptz) returns void language sql as $f$
    insert into email_events (provider, event_type, provider_message_id, provider_event_id, payload, created_at)
    values ('resend', p_tipo, 'zzt8-' || gen_random_uuid(), 'zzt8-' || gen_random_uuid(), '{}'::jsonb, p_ts)
  $f$;
  -- n eventos recebidos por um cano (outbound_events), um por minuto a partir de p_ts
  create function pg_temp._oe(p_ts timestamptz, p_n int, p_provider text, p_canal text) returns void language sql as $f$
    insert into outbound_events (provider, channel, event_type, provider_event_id, payload, created_at)
    select p_provider, p_canal, 'delivered', 'zzt8-' || gen_random_uuid(), '{}'::jsonb, p_ts + (i - 1) * interval '1 minute'
      from generate_series(1, p_n) i
  $f$;
  -- quantas linhas a chave dá num instante
  create function pg_temp._s(p_t timestamptz, p_aberta boolean) returns int language sql as $f$
    select count(*)::int from public.ob_email_events_parado(p_t, p_aberta)
  $f$;
  -- o estado da fonte email agora (as outras chaves ficam iguais na rodada simulada)
  create function pg_temp._estado_email() returns jsonb language sql as $f$
    select coalesce(jsonb_agg(jsonb_build_object('alert_key', s.alert_key, 'severity', s.severity, 'title', s.title,
                                                 'detail', s.detail, 'notify', s.notify)), '[]'::jsonb)
      from ob_alert_state s
     where s.source = 'email' and s.alert_key <> 'email_events_parado'
  $f$;
  -- a nossa chave como o detector da fonte email a dá num instante
  create function pg_temp._fonte_chave(p_t timestamptz) returns jsonb language sql as $f$
    select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb)
      from public.ob_email_health_alerts(p_t) a
     where a.alert_key = 'email_events_parado'
  $f$;

  -- ---------------------------------------------------------------- limites
  select * into v_r from public.ob_email_events_parado_limites();
  perform pg_temp._ok('01', v_r.minutos_sem_evento = 60 and v_r.eventos_minimos = 10,
                      format('limites: 60 min sem evento e 10 eventos no outbound_events (%s, %s)',
                             v_r.minutos_sem_evento, v_r.eventos_minimos));
  perform pg_temp._ok('02', (select p.provolatile = 'i' and p.proconfig = array['search_path=""']
                               from pg_proc p where p.oid = 'public.ob_email_events_parado_limites()'::regprocedure),
                      'os limites são immutable com search_path vazio');

  -- ---------------------------------------------------------------- S1: bordas (qua 03/03)
  -- último evento do alimentador às 13:59:00; 10 eventos nossos de 14:00:00 a 14:09:00
  perform pg_temp._ee('email.zzt8', t1 - interval '61 minutes');
  perform pg_temp._oe(t1 - interval '60 minutes', 10, 'resend', 'email');
  select * into v_r from public.ob_email_events_parado(t1, false);
  perform pg_temp._ok('03', found and v_r.alert_key = 'email_events_parado' and v_r.severity = 'warn' and v_r.notify
                            and v_r.title = 'Eventos de e-mail pararam de chegar aos avisos de bounce',
                      'abre 🟡 com notify às 15:00: 10 eventos nossos (o 1º em 14:00:00, borda inclusiva) e o email_events vazio');
  v_txt := v_r.detail;
  perform pg_temp._ok('04', v_txt like 'O sistema externo que grava os eventos do Resend na tabela email_events não grava nada desde 03/03 às 13:59 UTC (há 1 h 01 min), enquanto o nosso webhook do Resend segue recebendo: 10 evento(s) na última hora.%',
                      'detalhe: o que parou, desde quando e o volume do nosso cano: ' || left(coalesce(v_txt, '∅'), 260));
  perform pg_temp._ok('05', v_txt like '%ficam sem dados os avisos de bounce (da conta e por campanha), a supressão automática de domínio morto e o aviso de reclamação de spam%'
                            and v_txt like '%O que fazer: conferir se o sistema externo que grava o email_events está no ar%'
                            and v_txt like '%O aviso fecha quando o email_events voltar a receber eventos.'
                            and (length(v_txt) - length(replace(v_txt, E'\n', ''))) = 3,
                      'detalhe: o que fica cego, o que fazer e quando fecha, em 4 linhas');
  perform pg_temp._ok('06', position('@' in v_txt) = 0 and v_txt !~* 'zzt8',
                      'LGPD: o detalhe não traz endereço nem identificador de evento');
  perform pg_temp._ok('07', pg_temp._s(t1 + interval '1 minute', false) = 0,
                      '15:01: 9 eventos nossos na janela (o de 14:00 saiu): não abre');
  perform pg_temp._oe(t1 + interval '59 seconds', 1, 'resend', 'email');
  perform pg_temp._ok('08', pg_temp._s(t1 + interval '1 minute', false) = 1,
                      '15:01 com mais 1 evento nosso às 15:00:59: 10 na janela, abre');
  perform pg_temp._ok('09', pg_temp._s(t1 + interval '59 seconds', false) = 0,
                      '15:00:59: o evento em exatamente p_agora não entra na janela [p_agora − 60 min, p_agora)');
  perform pg_temp._ok('10', pg_temp._s(t1 - interval '1 minute', false) = 0
                            and pg_temp._s(t1 - interval '59 seconds', false) = 1,
                      'email_events às 13:59:00: às 14:59:00 está na janela (borda inclusiva, não abre); às 14:59:01 saiu (abre)');

  -- ---------------------------------------------------------------- S3: o que conta (qua 10/03)
  perform pg_temp._oe(t3 - interval '50 minutes', 20, 'unipile', 'linkedin');
  perform pg_temp._oe(t3 - interval '50 minutes', 20, 'lemlist', 'email');
  perform pg_temp._ok('11', pg_temp._s(t3, false) = 0,
                      'eventos do LinkedIn (unipile) e do lemlist não contam como o nosso cano do Resend');
  perform pg_temp._oe(t3 - interval '50 minutes', 10, 'resend', 'linkedin');
  perform pg_temp._ok('12', pg_temp._s(t3, false) = 0, 'provider resend fora do canal e-mail não conta');
  perform pg_temp._oe(t3 - interval '50 minutes', 10, 'resend', 'email');
  perform pg_temp._ok('13', pg_temp._s(t3, false) = 1, 'com 10 eventos do Resend no nosso cano: abre');
  perform pg_temp._ee('email.zzt8_tipo_novo', t3 - interval '5 minutes');
  perform pg_temp._ok('14', pg_temp._s(t3, false) = 0,
                      'um evento de um tipo que o email_events nunca recebeu (varredura solta por tipo) já basta: não abre');

  -- ---------------------------------------------------------------- S2: qualquer dia e hora; retenção (dom 07/03)
  perform pg_temp._oe(t2 - interval '45 minutes', 10, 'resend', 'email');
  perform pg_temp._ok('15', pg_temp._s(t2, false) = 1,
                      'domingo às 03:00 UTC com 10 eventos nossos e o email_events vazio: abre (qualquer dia e hora)');
  perform pg_temp._ok('16', pg_temp._s(t2 + interval '2 hours', false) = 0 and pg_temp._s(t2 + interval '2 hours', true) = 1,
                      '05:00 sem evento nenhum na hora: fechada não abre; aberta continua (retenção com qualquer volume)');
  select detail into v_txt from public.ob_email_events_parado(t2 + interval '2 hours', true);
  perform pg_temp._ok('17', v_txt like '%desde 03/03 às 13:59 UTC (há 87 h 01 min). O nosso webhook do Resend também não recebeu nada na última hora (normal fora do horário de envio).%',
                      'detalhe da retenção sem volume: ' || left(coalesce(v_txt, '∅'), 260));
  perform pg_temp._ee('email.zzt8', t2 + interval '2 hours 10 minutes');
  perform pg_temp._ok('18', pg_temp._s(t2 + interval '2 hours 15 minutes', true) = 0
                            and pg_temp._s(t2 + interval '3 hours 11 minutes', true) = 1,
                      'a retenção acaba quando o email_events recebe (05:10); 1 h sem nada depois, aberta volta a valer');
  begin
    perform pg_temp._s(null::timestamptz, false);
    perform pg_temp._ok('19', false, 'p_agora nulo devia ser recusado');
  exception when invalid_parameter_value then
    perform pg_temp._ok('19', sqlerrm = 'ob_email_events_parado: p_agora é obrigatório', 'p_agora nulo recusado: ' || sqlerrm);
  end;

  -- ---------------------------------------------------------------- S4: a fonte email e o reconcile (qua 17/03)
  perform pg_temp._oe(t4 - interval '60 minutes', 10, 'resend', 'email');
  select count(*), min(a.detail) into v_n, v_txt
    from public.ob_email_health_alerts(t4, '{}'::jsonb) a where a.alert_key = 'email_events_parado';
  perform pg_temp._ok('20', v_n = 1 and v_txt = (select z.detail from public.ob_email_events_parado(t4, false) z),
                      'a fonte email emite a chave 1 vez, com o mesmo texto da função');
  perform pg_temp._ok('21', exists (select 1 from public.ob_email_health_alerts(t4 + interval '2 hours', '{"email_events_parado":"warn"}'::jsonb) a
                                     where a.alert_key = 'email_events_parado')
                            and not exists (select 1 from public.ob_email_health_alerts(t4 + interval '2 hours', '{}'::jsonb) a
                                             where a.alert_key = 'email_events_parado'),
                      'retenção pela fonte: aberta (p_abertos) continua às 17:00 sem volume; fechada não abre');
  -- rodada 1 (15:00): abre
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t4)) x;
  perform pg_temp._ok('22', jsonb_array_length(v_j) = 1
                            and v_j -> 0 ->> 'transition' = 'open' and v_j -> 0 ->> 'alert_key' = 'email_events_parado'
                            and v_j -> 0 ->> 'severity' = 'warn' and (v_j -> 0 ->> 'notify')::boolean,
                      'rodada 1: uma transição só, a abertura 🟡 com notify (as outras chaves da fonte não mexem): ' || left(v_j::text, 200));
  perform pg_temp._ok('23', (select s.source = 'email' and s.severity = 'warn' and s.notify
                               from ob_alert_state s where s.alert_key = 'email_events_parado'),
                      'estado aberto na fonte email');
  -- rodada 2 (17:00, sem volume): o detector lê o estado e retém
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t4 + interval '2 hours')) x;
  perform pg_temp._ok('24', jsonb_array_length(pg_temp._fonte_chave(t4 + interval '2 hours')) = 1 and jsonb_array_length(v_j) = 0,
                      'rodada 2: retida pelo estado, sem transição: ' || left(v_j::text, 200));
  -- rodada 3 (17:30): o alimentador gravou às 17:20 → fecha 🟢 com a hora do primeiro evento depois da abertura
  update ob_alert_state set opened_at = t4 where alert_key = 'email_events_parado';
  perform pg_temp._ee('email.zzt8', t4 + interval '2 hours 20 minutes');
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t4 + interval '2 hours 30 minutes')) x;
  perform pg_temp._ok('25', jsonb_array_length(v_j) = 1
                            and v_j -> 0 ->> 'transition' = 'recover' and v_j -> 0 ->> 'alert_key' = 'email_events_parado'
                            and v_j -> 0 ->> 'motivo_classe' = 'resolvido' and v_j -> 0 ->> 'motivo' = c_ok4
                            and (v_j -> 0 ->> 'notify')::boolean,
                      'rodada 3: fecha 🟢 com o motivo e a hora do 1º evento: ' || left(v_j::text, 300));
  perform pg_temp._ok('26', not exists (select 1 from ob_alert_state where alert_key = 'email_events_parado'),
                      'estado limpo depois do fechamento');

  -- ---------------------------------------------------------------- S5: o motivo direto
  perform pg_temp._ee('email.zzt8', t5 + interval '20 minutes');
  select * into v_r from public.ob_alert_motivo('email_events_parado', 'email', t5);
  perform pg_temp._ok('27', v_r.classe = 'resolvido' and v_r.motivo = c_ok5,
                      'motivo 🟢 com o 1º evento depois da abertura (24/03 15:20): ' || coalesce(v_r.motivo, '∅'));
  select * into v_r from public.ob_alert_motivo('email_events_parado', 'email', '2032-04-01 00:00+00');
  perform pg_temp._ok('28', v_r.classe = 'encerrado' and v_r.motivo = c_sem,
                      'motivo ⚪ sem evento depois da abertura: ' || coalesce(v_r.motivo, '∅'));
  select * into v_r from public.ob_alert_motivo('email_respostas_mudas', 'email', '2032-04-01 00:00+00');
  perform pg_temp._ok('29', v_r.classe = 'encerrado'
                            and v_r.motivo = 'Encerrado sem prova de solução: nenhuma resposta de e-mail chegou desde o aviso.',
                      'o ramo vizinho (sonda de respostas) segue igual: ' || coalesce(v_r.motivo, '∅'));

  -- ---------------------------------------------------------------- a fonte email não mudou no resto
  v_def := pg_get_functiondef('public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure);
  v_x := (select prosrc from pg_proc where oid = 'public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure);
  perform pg_temp._ok('30', (length(v_x) - length(replace(v_x, c_b1, ''))) / length(c_b1) = 1
                            and md5(replace(v_x, c_b1, c_a1)) = '83fc5bdffe3994e22f2315292b1a38b4',
                      'prova reversa da fonte email: desfazer a troca dá 83fc5bdf');
  v_txt := (select prosrc from pg_proc where oid = 'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure);
  perform pg_temp._ok('31', (length(v_txt) - length(replace(v_txt, c_d1, ''))) / length(c_d1) = 1
                            and md5(replace(v_txt, c_d1, c_c1)) = 'd7e585e96624d038f5efa6e23bf0b688',
                      'prova reversa do motivo: desfazer a troca dá d7e585e9');
  -- a fonte de antes (corpo desfeito) numa cópia temporária: mesmas linhas fora da chave nova, agora e em 2032
  execute replace(replace(v_def, v_x, replace(v_x, c_b1, c_a1)),
                  'FUNCTION public.ob_email_health_alerts(', 'FUNCTION pg_temp._a08_fonte_antes(');
  select count(*) into v_n from (
    (select a.alert_key, a.severity, a.title, a.detail, a.notify from public.ob_email_health_alerts(now()) a
      where a.alert_key <> 'email_events_parado'
     except all
     select b.alert_key, b.severity, b.title, b.detail, b.notify from pg_temp._a08_fonte_antes(now()) b)
    union all
    (select b.alert_key, b.severity, b.title, b.detail, b.notify from pg_temp._a08_fonte_antes(now()) b
     except all
     select a.alert_key, a.severity, a.title, a.detail, a.notify from public.ob_email_health_alerts(now()) a
      where a.alert_key <> 'email_events_parado')) d;
  select count(*) into v_x from (
    (select a.alert_key, a.detail from public.ob_email_health_alerts(t4, '{}'::jsonb) a where a.alert_key <> 'email_events_parado'
     except all select b.alert_key, b.detail from pg_temp._a08_fonte_antes(t4, '{}'::jsonb) b)
    union all
    (select b.alert_key, b.detail from pg_temp._a08_fonte_antes(t4, '{}'::jsonb) b
     except all select a.alert_key, a.detail from public.ob_email_health_alerts(t4, '{}'::jsonb) a where a.alert_key <> 'email_events_parado')) d;
  perform pg_temp._ok('32', v_n = 0 and v_x = '0',
                      format('fonte email nova × de antes, fora da chave nova: %s diferença(s) agora, %s em 17/03/2032', v_n, v_x));
  perform pg_temp._ok('33', not exists (select a.alert_key from public.ob_email_health_alerts(t4, '{}'::jsonb) a
                                         group by a.alert_key having count(*) > 1),
                      'a fonte email dá uma linha por chave');

  -- ---------------------------------------------------------------- corpos, atributos, agendamentos
  select string_agg(p.oid::regprocedure::text || '=' || left(md5(p.prosrc), 8), ',' order by p.oid::regprocedure::text collate "C") into v_x
    from pg_proc p
   where p.oid in ('public.ob_email_events_parado(timestamptz,boolean)'::regprocedure,
                   'public.ob_email_events_parado_limites()'::regprocedure,
                   'public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure,
                   'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure,
                   'public.ob_engine_alerts()'::regprocedure,
                   'public.ob_tick(boolean,integer,boolean,text[])'::regprocedure,
                   'public.ob_email_respostas_mudas(timestamptz,boolean)'::regprocedure,
                   'public.ob_email_respostas_limites()'::regprocedure,
                   'public.ob_alert_reconcile_v2_aplicar(text,jsonb)'::regprocedure,
                   'public.ob_alert_reconcile_email()'::regprocedure,
                   'public.ob_email_higiene_eventos_v2(timestamptz,uuid,timestamptz,integer)'::regprocedure,
                   'public.ob_alert_digest(integer)'::regprocedure);
  perform pg_temp._ok('34', v_x = 'ob_alert_digest(integer)=d4773d05,ob_alert_motivo(text,text,timestamp with time zone)=87067e8b,ob_alert_reconcile_email()=7730e9fe,ob_alert_reconcile_v2_aplicar(text,jsonb)=f6338b6f,ob_email_events_parado(timestamp with time zone,boolean)=5fa3d882,ob_email_events_parado_limites()=eab72f0c,ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)=561c2823,ob_email_higiene_eventos_v2(timestamp with time zone,uuid,timestamp with time zone,integer)=8da6fbf1,ob_email_respostas_limites()=449fc410,ob_email_respostas_mudas(timestamp with time zone,boolean)=7a813236,ob_engine_alerts()=85efb7fe,ob_tick(boolean,integer,boolean,text[])=066a986c',
                      'md5 dos corpos (detector do motor, ob_tick e sonda de respostas intocados): ' || v_x);
  perform pg_temp._ok('35', (select bool_and(not has_function_privilege('anon', p.oid, 'execute')
                                         and not has_function_privilege('authenticated', p.oid, 'execute')
                                         and has_function_privilege('service_role', p.oid, 'execute')
                                         and not p.prosecdef
                                         and p.proconfig = case p.proname when 'ob_email_events_parado_limites'
                                                                then array['search_path=""']
                                                                else array['search_path=public'] end
                                         and p.provolatile = case p.proname when 'ob_email_events_parado_limites'
                                                                  then 'i' else 's' end)
                               from pg_proc p where p.proname in ('ob_email_events_parado', 'ob_email_events_parado_limites'))
                        and (select count(*) from pg_proc p where p.proname in ('ob_email_events_parado', 'ob_email_events_parado_limites')) = 2,
                      'as 2 funções novas: só service_role, sem security definer, search_path fixo, volatilidade certa');
  perform pg_temp._ok('36', (select bool_and(p.prosecdef and p.proconfig = '{search_path=public}' and p.provolatile = 's'
                                         and not has_function_privilege('anon', p.oid, 'execute')
                                         and not has_function_privilege('authenticated', p.oid, 'execute'))
                               from pg_proc p where p.oid in ('public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure,
                                                              'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure)),
                      'fonte email e motivo seguem security definer, stable, search_path=public, fechados para anon');
  perform pg_temp._ok('37', (select count(*) from cron.job where active and jobname in
                               ('ob_engine_alert', 'ob_alert_digest', 'ob_email_higiene', 'ob_tick_email', 'ob_tick_linkedin')) = 5
                        and not exists (select 1 from cron.job where command like '%email_events_parado%'),
                      'crons 38, 80, higiene e os 2 ticks ativos; nenhum cron próprio da chave nova');
  perform pg_temp._ok('38', (select count(*) from _t80 where n <> '38') = c_esperado - 1, 'contagem de asserções');

  -- ---------------------------------------------------------------- placar
  select count(*), coalesce(array_agg(n || ' ' || msg order by n) filter (where not ok), '{}')
    into v_total, v_falhas from _t80;
  raise exception 'PLACAR alertas_08: %/% ok (esperado %)%', v_total - cardinality(v_falhas), v_total, c_esperado,
    case when cardinality(v_falhas) > 0 then E' · FALHAS:\n' || array_to_string(v_falhas, E'\n') else '' end;
end;
$suite$;
