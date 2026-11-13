-- =============================================================================
-- alertas_11_lado_c_fechamento · SUÍTE (tarefa 11.0 de prd-alertas-acionaveis: lado (C) e fechamento N de M)
--
-- Um `do $suite$` só, que termina SEMPRE em raise exception 'PLACAR …' → a transação volta inteira, com zero
-- resíduo. Sem a palavra de apagar linha (o execute_sql do MCP recusa). Antes de publicar, roda depois do texto da
-- migração na MESMA transação; depois, sozinha. Fora de :00/:15/:30/:45 (o reconcile pega a trava da fonte email).
--
-- Fixtures de maio a julho de 2032, cenários a 3–7 dias de distância (a janela é 24 h): envios do motor em email_outbox
-- (resend_email_id 'zzt11-…', na matrícula, passo e caixa de uma linha que já existe; endereço @example.invalid),
-- eventos nossos em outbound_events e do alimentador em email_events (tipo 'email.zzt11', que o gatilho ignora).
-- O motivo da 11.0 conta o que faltou até o FECHAMENTO, que é now() — com fixtures no futuro, o motivo vivo vê a
-- janela vazia. A lógica do fechamento é testada numa cópia do corpo VIVO em pg_temp em que now() vira um instante
-- escolhido (pg_temp._agora(), lido de teste11.agora); o md5 do corpo copiado é o do vivo (asserção 32) e a ligação do
-- motivo vivo com o reconcile é a asserção 18.
-- Cenários (UTC): S1 qua 05/05 15:00 (C abre, texto) · S2 sáb 08/05 03:00 (bordas de C) · S3 qua 12/05 (o que não
--   conta) · S4 qua 19/05 (A e C juntos) · S5 qua 26/05 (fonte e reconcile) · S6 qua 02/06 (fechamento pelo A) · S7 qua
--   09/06 (pelo B) · S8 qua 16/06 (pelo C, bounce e reclamação) · S9 qua 23/06 (o que faltou depois da abertura; 7 dias).
-- =============================================================================
do $suite$
declare
  v_r      record;
  v_l      record;
  v_x      text;
  v_n      int;
  v_txt    text;
  v_lin    text[];
  v_j      jsonb;
  v_falhas text[] := '{}';
  v_total  int := 0;
  c_esperado constant int := 37;
  t1 constant timestamptz := '2032-05-05 15:00:00+00';
  t2 constant timestamptz := '2032-05-08 03:00:00+00';
  t3 constant timestamptz := '2032-05-12 15:00:00+00';
  t4 constant timestamptz := '2032-05-19 15:00:00+00';
  t5 constant timestamptz := '2032-05-26 15:00:00+00';
  t6 constant timestamptz := '2032-06-02 15:00:00+00';
  t7 constant timestamptz := '2032-06-09 15:00:00+00';
  t8 constant timestamptz := '2032-06-16 15:00:00+00';
  t9 constant timestamptz := '2032-06-23 15:00:00+00';
  c_tit_c  constant text := 'O nosso webhook do Resend registrou eventos de e-mail sem aplicá-los às campanhas';
  c_tit_ab constant text := 'O nosso webhook do Resend parou de registrar os eventos de e-mail';
  c_l3ab constant text := 'Enquanto isso, o motor pode deixar de saber de entrega, abertura, clique, bounce e reclamação de spam: o andamento das campanhas pode parar de se atualizar, e quem der bounce definitivo ou reclamar pode continuar recebendo os próximos toques da cadência. O aviso de que o sistema externo parou também pode ficar mudo.';
  c_l3c  constant text := 'Nos eventos registrados que não chegaram ao e-mail, o andamento da campanha não se atualizou e, se for bounce definitivo ou reclamação, a pessoa pode não ter saído da cadência.';
  c_l3x  constant text := 'Os envios continuam saindo e as respostas continuam chegando (vêm por outro caminho).';
  c_l4   constant text := 'O que fazer: no painel do Resend, em Webhooks, ver as entregas ao endpoint do nosso webhook (resend-webhook). Se estão falhando (erro ou sem resposta), é a função que está fora: o Resend tenta reenviar sozinho por algumas horas, e o que voltar se atualiza. Se aparecem como entregues, nada volta sozinho: nos registros da função resend-webhook no Supabase, procurar as linhas "resend-webhook passo=" com o erro do banco, corrigir a causa e reenviar pelo painel do Resend as mensagens do período, a começar por bounce e reclamação (a consulta por tipo está no runbook dos alertas).';
  c_l5   constant text := 'O aviso fecha quando não restar, das últimas 24 h, evento do email_events sem o par no nosso webhook, e-mail do motor sem evento nosso nem evento nosso sem chegar ao e-mail do motor. Fecha como resolvido só se chegar tudo o que faltou enquanto ele esteve aberto; senão, como encerrado, dizendo quanto chegou.';
  c_acao constant text := ' O que fazer: rodar a consulta por tipo do runbook dos alertas e reenviar pelo painel do Resend as mensagens do período, a começar por bounce e reclamação, antes do próximo toque.';
  c_ok   constant text := 'resolvido | O nosso webhook voltou a registrar tudo o que faltava: ';
  c_par  constant text := 'encerrado | Encerrado sem prova de solução: ';
  c_vazio constant text := 'encerrado | Encerrado sem prova de solução: o que faltava quando o aviso abriu não foi encontrado.';
begin
  create temp table _t11 (n text, ok boolean, msg text) on commit drop;
  create function pg_temp._ok(p_n text, p_ok boolean, p_msg text) returns void language sql as
    $f$ insert into pg_temp._t11 values (p_n, coalesce(p_ok, false), p_msg) $f$;
  create temp table _fx11 on commit drop as
    select x.ob_enrollment_id as enr, x.ob_step_id as step, x.sender_id as snd
      from email_outbox x
     order by (x.lead_email like '%@example.invalid') desc, x.created_at
     limit 1;
  -- um evento do alimentador (email_events), chave 'resend:' || p_k
  create function pg_temp._ee(p_k text, p_ts timestamptz, p_payload jsonb default '{}') returns void language sql as $f$
    insert into email_events (provider, event_type, provider_event_id, dedupe_key, provider_message_id, payload, created_at)
    values ('resend', 'email.zzt11', p_k, 'resend:' || p_k, null, p_payload, p_ts)
  $f$;
  -- um evento do nosso cano (outbound_events), chave 'resend:' || p_k; tipo normalizado como o ingest grava
  create function pg_temp._oe(p_k text, p_ts timestamptz, p_pm text default null, p_tipo text default 'opened',
                              p_provider text default 'resend', p_canal text default 'email')
    returns void language sql as $f$
    insert into outbound_events (provider, channel, event_type, provider_event_id, provider_message_id, dedupe_key,
                                 payload, created_at)
    values (p_provider, p_canal, p_tipo, p_k, p_pm, 'resend:' || p_k, '{}'::jsonb, p_ts)
  $f$;
  -- um e-mail que o motor enviou (email_outbox), resend_email_id = p_m
  create function pg_temp._env(p_m text, p_ts timestamptz, p_status text default 'sent',
                               p_ent timestamptz default null, p_bnc timestamptz default null)
    returns void language sql as $f$
    insert into email_outbox (ob_enrollment_id, ob_step_id, sender_id, lead_email, status, resend_email_id, sent_at,
                              delivered_at, bounced_at, created_at)
    select f.enr, f.step, f.snd, p_m || '@example.invalid', p_status, p_m, p_ts, p_ent, p_bnc, p_ts from pg_temp._fx11 f
  $f$;
  create function pg_temp._s(p_t timestamptz, p_aberta boolean) returns int language sql as $f$
    select count(*)::int from public.ob_resend_webhook_parado(p_t, p_aberta)
  $f$;
  create function pg_temp._d(p_t timestamptz, p_aberta boolean) returns text language sql as $f$
    select min(z.detail) from public.ob_resend_webhook_parado(p_t, p_aberta) z
  $f$;
  create function pg_temp._estado_email() returns jsonb language sql as $f$
    select coalesce(jsonb_agg(jsonb_build_object('alert_key', s.alert_key, 'severity', s.severity, 'title', s.title,
                                                 'detail', s.detail, 'notify', s.notify)), '[]'::jsonb)
      from ob_alert_state s
     where s.source = 'email' and s.alert_key <> 'resend_webhook_parado'
  $f$;
  create function pg_temp._fonte_chave(p_t timestamptz) returns jsonb language sql as $f$
    select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb)
      from public.ob_email_health_alerts(p_t) a
     where a.alert_key = 'resend_webhook_parado'
  $f$;
  -- a cópia do motivo vivo com now() = teste11.agora
  create function pg_temp._agora() returns timestamptz language sql stable as $f$
    select current_setting('teste11.agora')::timestamptz
  $f$;
  select prosrc into v_x from pg_proc where oid = 'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure;
  execute format('create function pg_temp._motivo11(p_alert_key text, p_source text, p_opened_at timestamptz) returns table (classe text, motivo text) language plpgsql stable set search_path = public as %L',
                 replace(v_x, 'now()', 'pg_temp._agora()'));
  create function pg_temp._mv(p_o timestamptz, p_agora timestamptz) returns text language plpgsql as $f$
  begin
    perform set_config('teste11.agora', p_agora::text, true);
    return (select m.classe || ' | ' || m.motivo from pg_temp._motivo11('resend_webhook_parado', 'email', p_o) m);
  end
  $f$;

  -- ---------------------------------------------------------------- limites e fixture
  select * into v_l from public.ob_resend_webhook_parado_limites();
  perform pg_temp._ok('01', v_l.eventos_minimos = 3 and v_l.minutos_sem_par = 30 and v_l.horas_busca = 24
                            and (select count(*) from pg_temp._fx11) = 1,
                      'limites 3, 30 min, 24 h (os mesmos para o lado C); fixture de envio pronta');

  -- ---------------------------------------------------------------- S1: (C) abre sozinho, texto (qua 05/05)
  perform pg_temp._env('zzt11-a1', t1 - interval '70 minutes');
  perform pg_temp._env('zzt11-a2', t1 - interval '70 minutes');
  perform pg_temp._env('zzt11-a3', t1 - interval '70 minutes');
  perform pg_temp._oe('zzt11-ea1', t1 - interval '60 minutes', 'zzt11-a1', 'delivered');
  perform pg_temp._oe('zzt11-ea2', t1 - interval '59 minutes', 'zzt11-a2', 'delivered');
  perform pg_temp._oe('zzt11-ea3', t1 - interval '58 minutes', 'zzt11-a3', 'bounced');
  select * into v_r from public.ob_resend_webhook_parado(t1, false);
  perform pg_temp._ok('02', found and v_r.alert_key = 'resend_webhook_parado' and v_r.severity = 'warn' and v_r.notify
                            and v_r.title = c_tit_c,
                      'só (C): abre 🟡 com notify e o título do lado C: ' || coalesce(v_r.title, '∅'));
  v_txt := v_r.detail;
  v_lin := string_to_array(v_txt, E'\n');
  perform pg_temp._ok('03', v_lin[1] = '3 evento(s) de entrega, bounce ou reclamação que o nosso webhook registrou nas últimas 24 h não chegaram ao e-mail correspondente do motor depois de 30 min (o mais antigo é de 05/05 às 14:00 UTC; 1 de bounce ou reclamação).'
                            and v_lin[2] like 'O último evento que o nosso webhook registrou é de 05/05 às 14:02 UTC (%).'
                            and position('próprio Resend' in v_txt) = 0,
                      'linhas 1 e 2 do (C): ' || left(coalesce(v_txt, '∅'), 360));
  perform pg_temp._ok('04', cardinality(v_lin) = 5 and v_lin[3] = c_l3c || ' ' || c_l3x and v_lin[4] = c_l4 and v_lin[5] = c_l5,
                      'linhas 3 (só a frase do C, no condicional), 4 (os dois casos do painel) e 5 (o fechamento): ' || coalesce(v_lin[3], '∅'));
  perform pg_temp._ok('05', position('@' in v_txt) = 0 and v_txt !~* 'zzt11'
                            and position('reenviar sozinho os eventos que falharam' in v_txt) = 0,
                      'LGPD (sem endereço nem identificador) e sem a promessa antiga de reenvio');
  update email_outbox set delivered_at = t1 - interval '5 minutes' where resend_email_id = 'zzt11-a1';
  perform pg_temp._ok('06', pg_temp._s(t1, false) = 0 and pg_temp._s(t1, true) = 1,
                      'com o reflexo de 1 dos 3 antes de p_agora: 2 não abrem; aberta retém');
  update email_outbox set delivered_at = t1 where resend_email_id = 'zzt11-a2';
  perform pg_temp._ok('07', pg_temp._d(t1, true) like '2 evento(s) de entrega%'
                            and pg_temp._d(t1 + interval '1 second', true) like '1 evento(s) de entrega%; 1 de bounce ou reclamação).' || E'\n%',
                      'o reflexo gravado em exatamente p_agora ainda não vale; 1 s depois vale');
  update email_outbox set bounced_at = t1 + interval '1 hour' where resend_email_id = 'zzt11-a3';
  perform pg_temp._ok('08', pg_temp._s(t1 + interval '1 hour', true) = 1 and pg_temp._s(t1 + interval '1 hour 1 second', true) = 0,
                      'o bounced_at fecha o bounce só a partir dele (sem nada faltando, nem a aberta emite)');

  -- ---------------------------------------------------------------- S2: bordas de (C), sábado de madrugada (08/05)
  perform pg_temp._env('zzt11-b1', t2 - interval '70 minutes');
  perform pg_temp._env('zzt11-b2', t2 - interval '70 minutes');
  perform pg_temp._env('zzt11-b3', t2 - interval '70 minutes');
  perform pg_temp._oe('zzt11-eb1', t2 - interval '60 minutes', 'zzt11-b1', 'delivered');
  perform pg_temp._oe('zzt11-eb2', t2 - interval '59 minutes', 'zzt11-b2', 'delivered');
  perform pg_temp._oe('zzt11-eb3', t2 - interval '30 minutes', 'zzt11-b3', 'delivered');   -- 02:30:00
  perform pg_temp._ok('09', pg_temp._s(t2, false) = 0 and pg_temp._s(t2 + interval '1 second', false) = 1,
                      '(C): o evento de exatamente p_agora − 30 min ainda não conta; 1 s depois conta e abre (sábado 03:00)');
  perform pg_temp._ok('10', pg_temp._s('2032-05-09 02:30:00+00', true) = 1 and pg_temp._s('2032-05-09 02:30:01+00', true) = 0,
                      '(C): janela de 24 h, o evento de 02:30:00 conta até 02:30:00 do dia seguinte');

  -- ---------------------------------------------------------------- S3: o que não conta no (C) (qua 12/05)
  for v_n in 1 .. 3 loop
    perform pg_temp._oe('zzt11-n' || v_n, t3 - interval '60 minutes', 'zzt11-semenvio-' || v_n, 'delivered');   -- sem e-mail do motor
    perform pg_temp._env('zzt11-c' || v_n, t3 - interval '70 minutes');
    perform pg_temp._oe('zzt11-ec' || v_n, t3 - interval '60 minutes', 'zzt11-c' || v_n,
                        (array['opened', 'clicked', 'delayed'])[v_n]);                                     -- outros tipos
    perform pg_temp._env('zzt11-d' || v_n, t3 - interval '70 minutes');
    perform pg_temp._oe('zzt11-ed' || v_n, t3 - interval '60 minutes', 'zzt11-d' || v_n, 'delivered',
                        (array['lemlist', 'resend', 'unipile'])[v_n], (array['email', 'linkedin', 'linkedin'])[v_n]);
    perform pg_temp._oe('zzt11-fd' || v_n, t3 - interval '65 minutes', 'zzt11-d' || v_n);              -- (o B não conta)
  end loop;
  perform pg_temp._env('zzt11-r1', t3 - interval '3 hours', 'delivered', t3 - interval '2 hours');       -- reflexo de antes
  perform pg_temp._oe('zzt11-er1', t3 - interval '60 minutes', 'zzt11-r1', 'delivered');
  perform pg_temp._env('zzt11-r2', t3 - interval '70 minutes', 'bounced_hard', null, t3 - interval '59 minutes');
  perform pg_temp._oe('zzt11-er2', t3 - interval '60 minutes', 'zzt11-r2', 'bounced');
  perform pg_temp._env('zzt11-r3', t3 - interval '70 minutes', 'complained');
  perform pg_temp._oe('zzt11-er3', t3 - interval '60 minutes', 'zzt11-r3', 'complained');
  perform pg_temp._env('zzt11-r4', t3 - interval '70 minutes', 'replied');
  perform pg_temp._oe('zzt11-er4', t3 - interval '60 minutes', 'zzt11-r4', 'complained');
  perform pg_temp._ok('11', pg_temp._s(t3, false) = 0 and pg_temp._s(t3, true) = 0,
                      'não conta (nem para reter): evento sem e-mail do motor, opened/clicked/delayed, de outro provider ou canal, reflexo já gravado, reclamação com status complained ou replied');
  for v_n in 1 .. 3 loop
    perform pg_temp._env('zzt11-q' || v_n, t3 - interval '70 minutes', 'opened');
    perform pg_temp._oe('zzt11-eq' || v_n, t3 - interval '60 minutes', 'zzt11-q' || v_n, 'complained');
  end loop;
  perform pg_temp._ok('12', pg_temp._s(t3, false) = 1
                            and pg_temp._d(t3, false) like '3 evento(s) de entrega, bounce ou reclamação%(o mais antigo é de 12/05 às 14:00 UTC; 3 de bounce ou reclamação).' || E'\n%',
                      'reclamação com o e-mail ainda em opened conta e entra na conta de bounce/reclamação: ' || left(coalesce(pg_temp._d(t3, false), '∅'), 260));

  -- ---------------------------------------------------------------- S4: (A) e (C) juntos (qua 19/05)
  for v_n in 1 .. 3 loop
    perform pg_temp._ee('zzt11-x' || v_n, t4 - interval '60 minutes');
    perform pg_temp._env('zzt11-y' || v_n, t4 - interval '70 minutes');
    perform pg_temp._oe('zzt11-ey' || v_n, t4 - interval '60 minutes', 'zzt11-y' || v_n, 'delivered');
  end loop;
  select * into v_r from public.ob_resend_webhook_parado(t4, false);
  v_lin := string_to_array(v_r.detail, E'\n');
  perform pg_temp._ok('13', v_r.title = c_tit_ab
                            and v_lin[1] like '3 evento(s) do Resend que o sistema externo gravou%(o mais antigo é de 19/05 às 14:00 UTC). 3 evento(s) de entrega, bounce ou reclamação%(o mais antigo é de 19/05 às 14:00 UTC).'
                            and v_lin[3] = c_l3ab || ' ' || c_l3c || ' ' || c_l3x and cardinality(v_lin) = 5,
                      '(A) e (C) juntos: título do A/B, as duas frases na linha 1 e na linha 3: ' || left(coalesce(v_r.detail, '∅'), 400));

  -- ---------------------------------------------------------------- S5: fonte email e reconcile (qua 26/05)
  for v_n in 1 .. 3 loop
    perform pg_temp._env('zzt11-z' || v_n, t5 - interval '70 minutes');
    perform pg_temp._oe('zzt11-ez' || v_n, t5 - interval '61 minutes' + v_n * interval '1 minute', 'zzt11-z' || v_n, 'delivered');
  end loop;
  select count(*), min(a.detail) into v_n, v_txt
    from public.ob_email_health_alerts(t5, '{}'::jsonb) a where a.alert_key = 'resend_webhook_parado';
  perform pg_temp._ok('14', v_n = 1 and v_txt = pg_temp._d(t5, false),
                      'a fonte email emite a chave 1 vez, com o mesmo texto da função');
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t5)) x;
  perform pg_temp._ok('15', jsonb_array_length(v_j) = 1 and v_j -> 0 ->> 'transition' = 'open'
                            and v_j -> 0 ->> 'title' = c_tit_c and (v_j -> 0 ->> 'notify')::boolean,
                      'rodada 1 (15:00): abre 🟡 pelo (C): ' || left(v_j::text, 200));
  update email_outbox set delivered_at = t5 + interval '10 minutes' where resend_email_id in ('zzt11-z1', 'zzt11-z2');
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t5 + interval '30 minutes')) x;
  perform pg_temp._ok('16', jsonb_array_length(pg_temp._fonte_chave(t5 + interval '30 minutes')) = 1 and jsonb_array_length(v_j) = 0,
                      'rodada 2 (15:30, 1 sem reflexo): retida, sem transição: ' || left(v_j::text, 200));
  update email_outbox set delivered_at = t5 + interval '40 minutes' where resend_email_id = 'zzt11-z3';
  update ob_alert_state set opened_at = t5 where alert_key = 'resend_webhook_parado';
  select * into v_r from public.ob_alert_motivo('resend_webhook_parado', 'email', t5);
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t5 + interval '60 minutes')) x;
  perform pg_temp._ok('17', jsonb_array_length(v_j) = 1 and v_j -> 0 ->> 'transition' = 'recover'
                            and (v_j -> 0 ->> 'notify')::boolean
                            and v_j -> 0 ->> 'motivo_classe' = v_r.classe and v_j -> 0 ->> 'motivo' = v_r.motivo,
                      'rodada 3 (16:00, todos com reflexo): fecha, com o motivo vivo: ' || left(v_j::text, 300));
  perform pg_temp._ok('18', v_r.classe || ' | ' || v_r.motivo = c_vazio
                            and pg_temp._mv(t5, t5 + interval '60 minutes') = c_ok || '3 de 3 chegaram (o último em 26/05 às 15:40 UTC). O andamento das campanhas está atualizado com eles.'
                            and not exists (select 1 from ob_alert_state where alert_key = 'resend_webhook_parado'),
                      'o motivo vivo com o fechamento (now()) antes da abertura vê a janela vazia; a cópia com o fechamento às 16:00 dá 🟢 3 de 3; estado limpo: '
                      || coalesce(v_r.motivo, '∅') || ' / ' || coalesce(pg_temp._mv(t5, t5 + interval '60 minutes'), '∅'));

  -- ---------------------------------------------------------------- S6: fechamento pelo (A) (qua 02/06)
  for v_n in 1 .. 3 loop
    perform pg_temp._ee('zzt11-f' || v_n, t6 - interval '60 minutes');
    perform pg_temp._oe('zzt11-f' || v_n, t6 + v_n * interval '10 minutes');      -- o par: 15:10, 15:20, 15:30
  end loop;
  perform pg_temp._ee('zzt11-f4', t6 - interval '5 hours');
  perform pg_temp._oe('zzt11-f4', t6 - interval '2 hours');                          -- par atrasado, mas antes da abertura
  perform pg_temp._ee('zzt11-f5', t6 - interval '50 minutes', '{"data":{"tags":[{"name":"type","value":"warmup"}]}}');
  perform pg_temp._ee('zzt11-f6', t6 - interval '50 minutes', '{"data":{"tags":{"kind":"ops-alert"}}}');
  perform pg_temp._ok('19', pg_temp._mv(t6, t6 + interval '25 minutes') like c_par || '2 de 3 registro(s) que faltaram enquanto o aviso esteve aberto chegaram ao nosso webhook; os outros saíram da janela de 24 h sem chegar.' || c_acao,
                      'o par que chega depois do fechamento não conta (15:25: 2 de 3): ' || coalesce(pg_temp._mv(t6, t6 + interval '25 minutes'), '∅'));
  perform pg_temp._ok('20', pg_temp._mv(t6, t6 + interval '1 hour') = c_ok || '3 de 3 chegaram (o último em 02/06 às 15:30 UTC). O andamento das campanhas está atualizado com eles.',
                      '🟢 só com todos; o par de antes da abertura e o warm-up/ops-alert sem par não entram no M: ' || coalesce(pg_temp._mv(t6, t6 + interval '1 hour'), '∅'));

  -- ---------------------------------------------------------------- S7: fechamento pelo (B) (qua 09/06)
  for v_n in 1 .. 3 loop
    perform pg_temp._env('zzt11-g' || v_n, t7 - interval '60 minutes');
  end loop;
  perform pg_temp._env('zzt11-g4', t7 - interval '60 minutes');
  perform pg_temp._oe('zzt11-g4a', t7 - interval '50 minutes', 'zzt11-g4');          -- este TINHA evento na abertura
  perform pg_temp._ok('21', pg_temp._mv(t7, t7 + interval '1 day') = c_par || '0 de 3 registro(s) que faltaram enquanto o aviso esteve aberto chegaram ao nosso webhook; os outros saíram da janela de 24 h sem chegar.' || c_acao,
                      '⚪ 0 de 3 (o e-mail que já tinha evento não entra): ' || coalesce(pg_temp._mv(t7, t7 + interval '1 day'), '∅'));
  perform pg_temp._oe('zzt11-g4b', t7 + interval '30 minutes', 'zzt11-g4');
  perform pg_temp._oe('zzt11-g2a', t7 + interval '2 hours', 'zzt11-g2');
  perform pg_temp._ok('22', pg_temp._mv(t7, t7 + interval '1 day') like c_par || '1 de 3 registro(s)%',
                      '⚪ com parte de volta: 1 de 3 (o evento novo de um e-mail que já tinha registro não conta): ' || coalesce(pg_temp._mv(t7, t7 + interval '1 day'), '∅'));
  perform pg_temp._oe('zzt11-g1a', t7 + interval '3 hours', 'zzt11-g1');
  perform pg_temp._oe('zzt11-g3a', t7 + interval '4 hours', 'zzt11-g3');
  perform pg_temp._ok('23', pg_temp._mv(t7, t7 + interval '1 day') = c_ok || '3 de 3 chegaram (o último em 09/06 às 19:00 UTC). O andamento das campanhas está atualizado com eles.',
                      '🟢 pelo (B) com os 3: ' || coalesce(pg_temp._mv(t7, t7 + interval '1 day'), '∅'));

  -- ---------------------------------------------------------------- S8: fechamento pelo (C), bounce e reclamação (qua 16/06)
  perform pg_temp._env('zzt11-h1', t8 - interval '70 minutes');
  perform pg_temp._env('zzt11-h2', t8 - interval '70 minutes');
  perform pg_temp._env('zzt11-h3', t8 - interval '70 minutes');
  perform pg_temp._env('zzt11-h4', t8 - interval '70 minutes', 'opened');
  perform pg_temp._oe('zzt11-eh1', t8 - interval '60 minutes', 'zzt11-h1', 'delivered');
  perform pg_temp._oe('zzt11-eh2', t8 - interval '59 minutes', 'zzt11-h2', 'delivered');
  perform pg_temp._oe('zzt11-eh3', t8 - interval '58 minutes', 'zzt11-h3', 'bounced');
  perform pg_temp._oe('zzt11-eh4', t8 - interval '57 minutes', 'zzt11-h4', 'complained');
  update email_outbox set delivered_at = t8 + interval '10 minutes' where resend_email_id = 'zzt11-h1';
  update email_outbox set delivered_at = t8 + interval '20 minutes' where resend_email_id = 'zzt11-h2';
  perform pg_temp._ok('24', pg_temp._mv(t8, t8 + interval '1 day') = c_par || '2 de 4 registro(s) que faltaram enquanto o aviso esteve aberto chegaram ao nosso webhook; os outros saíram da janela de 24 h sem chegar (2 de bounce ou reclamação sem chegar).' || c_acao,
                      '⚪ 2 de 4, com o bounce e a reclamação que não chegaram: ' || coalesce(pg_temp._mv(t8, t8 + interval '1 day'), '∅'));
  update email_outbox set bounced_at = t8 + interval '30 minutes' where resend_email_id = 'zzt11-h3';
  update email_outbox set status = 'complained' where resend_email_id = 'zzt11-h4';
  perform pg_temp._ok('25', pg_temp._mv(t8, t8 + interval '1 day') = c_ok || '3 de 3 chegaram (o último em 16/06 às 15:30 UTC). O andamento das campanhas está atualizado com eles.',
                      '🟢 pelo (C): a reclamação refletida (sem hora no email_outbox) sai do M: ' || coalesce(pg_temp._mv(t8, t8 + interval '1 day'), '∅'));

  -- ---------------------------------------------------------------- S9: o que faltou DEPOIS da abertura; 7 dias (qua 23/06)
  for v_n in 1 .. 3 loop
    perform pg_temp._ee('zzt11-k' || v_n, t9 - interval '60 minutes');
    perform pg_temp._oe('zzt11-k' || v_n, t9 + interval '10 minutes');
  end loop;
  perform pg_temp._ee('zzt11-k4', t9 + interval '2 hours');                          -- falta depois da abertura
  perform pg_temp._ok('26', pg_temp._mv(t9, t9 + interval '1 hour') = c_ok || '3 de 3 chegaram (o último em 23/06 às 15:10 UTC). O andamento das campanhas está atualizado com eles.'
                            and pg_temp._mv(t9, t9 + interval '26 hours 15 minutes') = c_par || '3 de 4 registro(s) que faltaram enquanto o aviso esteve aberto chegaram ao nosso webhook; os outros saíram da janela de 24 h sem chegar.' || c_acao,
                      'o conjunto da abertura chegou inteiro, mas o que faltou depois se perdeu: ⚪ 3 de 4, não 🟢: ' || coalesce(pg_temp._mv(t9, t9 + interval '26 hours 15 minutes'), '∅'));
  perform pg_temp._oe('zzt11-k4', t9 + interval '3 hours');
  perform pg_temp._ok('27', pg_temp._mv(t9, t9 + interval '2 days') like c_ok || '4 de 4 chegaram%'
                            and pg_temp._mv(t9, t9 + interval '8 days') = c_par || '4 de 4 registro(s) que faltaram enquanto o aviso esteve aberto chegaram ao nosso webhook; o aviso ficou aberto mais de 7 dias, e a conta cobre só os 7 primeiros (o que faltou depois não foi conferido).' || c_acao,
                      'aberto mais de 7 dias: nunca 🟢, e o texto diz que o resto não foi conferido: ' || coalesce(pg_temp._mv(t9, t9 + interval '8 days'), '∅'));
  perform pg_temp._ok('28', pg_temp._mv('2032-07-20 15:00+00', '2032-07-21 15:00+00') = c_vazio,
                      'sem nada que faltava (M = 0): ⚪ "não foi encontrado"');
  select * into v_r from public.ob_alert_motivo('email_events_parado', 'email', '2032-08-20 00:00+00');
  perform pg_temp._ok('29', v_r.classe = 'encerrado'
                            and v_r.motivo = 'Encerrado sem prova de solução: os eventos sem par saíram da janela de 24 h sem o par chegar ao email_events.',
                      'o ramo vizinho (email_events_parado) segue igual: ' || coalesce(v_r.motivo, '∅'));
  begin
    perform pg_temp._s(null::timestamptz, false);
    perform pg_temp._ok('30', false, 'p_agora nulo devia ser recusado');
  exception when invalid_parameter_value then
    perform pg_temp._ok('30', sqlerrm = 'ob_resend_webhook_parado: p_agora é obrigatório', 'p_agora nulo recusado: ' || sqlerrm);
  end;

  -- ---------------------------------------------------------------- corpos, atributos, números
  select string_agg(p.oid::regprocedure::text || '=' || left(md5(p.prosrc), 8), ',' order by p.oid::regprocedure::text collate "C") into v_x
    from pg_proc p
   where p.oid in ('public.ob_resend_webhook_parado(timestamptz,boolean)'::regprocedure,
                   'public.ob_resend_webhook_parado_limites()'::regprocedure,
                   'public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure,
                   'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure,
                   'public.ob_email_events_parado(timestamptz,boolean)'::regprocedure,
                   'public.ob_engine_alerts()'::regprocedure,
                   'public.ob_tick(boolean,integer,boolean,text[])'::regprocedure,
                   'public.ingest_outbound_event(jsonb)'::regprocedure,
                   'public.ob_stop_on_bounce(uuid,text,text)'::regprocedure,
                   'public.ob_stop_on_complaint(uuid,text)'::regprocedure,
                   'public.ob_alert_reconcile_v2_aplicar(text,jsonb)'::regprocedure,
                   'public.ob_alert_reconcile_email()'::regprocedure);
  perform pg_temp._ok('31', v_x = 'ingest_outbound_event(jsonb)=5db1047a,ob_alert_motivo(text,text,timestamp with time zone)=87741e39,ob_alert_reconcile_email()=7730e9fe,ob_alert_reconcile_v2_aplicar(text,jsonb)=f6338b6f,ob_email_events_parado(timestamp with time zone,boolean)=252f5a92,ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)=0ad45f1c,ob_engine_alerts()=85efb7fe,ob_resend_webhook_parado(timestamp with time zone,boolean)=0df5d69d,ob_resend_webhook_parado_limites()=38601f19,ob_stop_on_bounce(uuid,text,text)=6b00e70f,ob_stop_on_complaint(uuid,text)=8c582b34,ob_tick(boolean,integer,boolean,text[])=066a986c',
                      'md5 dos corpos (chave e motivo novos; fonte, limites, 8.0b, detector, ob_tick, ingest, ob_stop_* e reconcile intocados): ' || v_x);
  perform pg_temp._ok('32', (select md5(replace(p.prosrc, 'now()', 'pg_temp._agora()')) from pg_proc p
                              where p.oid = 'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure)
                            = (select md5(p.prosrc) from pg_proc p where p.proname = '_motivo11' and p.pronamespace = pg_my_temp_schema()),
                      'a cópia do motivo usada em 18–28 é o corpo vivo com now() trocado e nada mais');
  perform pg_temp._ok('33', (select p.provolatile = 's' and p.proconfig = array['search_path=public'] and not p.prosecdef
                                    and has_function_privilege('service_role', p.oid, 'execute')
                                    and not has_function_privilege('anon', p.oid, 'execute')
                                    and not has_function_privilege('authenticated', p.oid, 'execute')
                               from pg_proc p where p.oid = 'public.ob_resend_webhook_parado(timestamptz,boolean)'::regprocedure)
                        and (select p.prosecdef and p.proconfig = '{search_path=public}' and p.provolatile = 's'
                                    and not has_function_privilege('anon', p.oid, 'execute')
                               from pg_proc p where p.oid = 'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure),
                      'a chave segue stable, invoker, só service_role; o motivo segue security definer, stable, fechado para anon');
  v_x := (select prosrc from pg_proc where oid = 'public.ob_resend_webhook_parado(timestamptz,boolean)'::regprocedure);
  v_txt := (select substr(p.prosrc, strpos(p.prosrc, 'tarefa 11.0 (K10.3)'),
                          strpos(p.prosrc, E'\n    else\n      classe := ''encerrado'';\n      motivo := ''A condição deixou de aparecer') - strpos(p.prosrc, 'tarefa 11.0 (K10.3)'))
              from pg_proc p where p.oid = 'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure);
  perform pg_temp._ok('34', (length(v_x) - length(replace(v_x, 'l.horas_busca, l.minutos_sem_par,', ''))) / length('l.horas_busca, l.minutos_sem_par,') = 3
                            and v_x !~ 'últimas 24|depois de 30|últimas \d+ h|depois de \d+ min|mais de \d+ min|, 24, 30,'
                            and length(v_txt) > 5000
                            and v_txt !~ 'janela de \d+ h|24 h|interval ''(24 hours|30 min)'
                            and (length(v_txt) - length(replace(v_txt, 'interval ''7 days''', ''))) / length('interval ''7 days''') = 1,
                      'os números do (C) e do fechamento vêm dos limites; o teto de 7 dias é o único fixo (custo, não regra)');
  perform pg_temp._ok('35', (select count(*) from cron.job where active and jobname in
                               ('ob_engine_alert', 'ob_alert_digest', 'ob_email_higiene', 'ob_tick_email', 'ob_tick_linkedin')) = 5
                        and not exists (select 1 from cron.job where command like '%resend_webhook_parado%'),
                      'crons 38, 80, 127 e os 2 ticks ativos; nenhum cron próprio da chave');
  perform pg_temp._ok('36', (select count(*) from email_outbox where resend_email_id like 'zzt11-%') = 33
                            and (select count(*) from email_outbox x where x.resend_email_id like 'zzt11-%'
                                    and x.lead_email not like '%@example.invalid') = 0,
                      'sanidade das fixtures de envio: 33, todas @example.invalid');
  perform pg_temp._ok('37', (select count(*) from _t11 where n <> '37') = c_esperado - 1, 'contagem de asserções');

  select count(*), coalesce(array_agg(n || ' ' || msg order by n) filter (where not ok), '{}')
    into v_total, v_falhas from _t11;
  raise exception 'PLACAR alertas_11: %/% ok (esperado %)%', v_total - cardinality(v_falhas), v_total, c_esperado,
    case when cardinality(v_falhas) > 0 then E' · FALHAS:\n' || array_to_string(v_falhas, E'\n') else '' end;
end;
$suite$;
