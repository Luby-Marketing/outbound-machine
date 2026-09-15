-- =============================================================================
-- ob_engine_alerts  |  Tarefa 4.0 (prd-fila-justa-tick, motor)
--   Alerta de estagnacao: `campaign_starved:<campaign_id>`  (Feature 4 do PRD)
--
-- Fecha o buraco de "parada silenciosa": uma campanha ATIVA, com fila vencida,
-- caps disponiveis e DENTRO da janela, que mesmo assim nao envia NADA por >=3h.
-- E o complemento RAPIDO e EM-JANELA do `campaign_stale` (>26h, condicao 8) que
-- ja existia: aquele so acorda no dia seguinte; este pega no mesmo dia.
--
-- ██ NAO REAPLIQUE ARQUIVO ANTIGO POR CIMA DESTE. ██
--    O detector `ob_engine_alerts()` e UMA funcao sql de um `union all` so - nao
--    ha como acrescentar uma condicao sem REESCREVER o corpo inteiro. Este arquivo
--    e a definicao viva a partir da 4.0: as 13 condicoes anteriores (10 do motor +
--    3 do engajamento, tarefa 8.0 / `engajamento/012_ob_eng_alerts.sql`) sao
--    reproduzidas AQUI SEM ALTERACAO e a 14a (`campaign_starved`) foi acrescentada
--    no fim. Reaplicar `fase2/ob_engine_alerts.sql` (9 condicoes) ou o `012`
--    (13 condicoes) apaga em silencio o que veio depois. Confira a contagem de
--    ramos do `union all` (13 `union all` = 14 ramos) contra o banco antes de
--    confiar neste arquivo.
--
-- file = DB: o CORPO da funcao abaixo (entre os marcadores de corpo) e byte-a-byte
--    o `prosrc` vivo (extraido do `pg_get_functiondef` depois do deploy). So o
--    cabecalho deste comentario e extra - ele nao entra no `prosrc`.
--
-- COMO O ALERTA CHEGA AO DISCORD (nada novo - pega carona no que ja roda):
--    cron jobid 38 (`ob_engine_alert`, */15) -> edge `ob-engine-alert` ->
--    `ob_engine_alert_reconcile()` = `ob_alert_reconcile('engine')`, que faz o diff
--    "caiu->voltou" contra `ob_alert_state`/`ob_alert_log`. A condicao 14 herda esse
--    dedup DE GRACA: basta a linha `campaign_starved:<id>` aparecer (abre) e sumir
--    (recupera = "voltou"). SEM cron, edge ou segredo novos. A chave e UNICA por
--    campanha (PK de `ob_alert_state`; o insert do reconcile nao tem on conflict).
--    ⚠️ Qualquer varredura de `ob_alert_log` filtra por `alert_key`, NUNCA por
--    `transition` (a tabela e multi-subsistema: ob_bounce_watch/guard, ciclo de vida).
--
-- AS DECISOES DE PROJETO DA CONDICAO 14 (errar para MENOS - este canal e vermelho):
--   * ENVIO REAL, nao o contador do tick. A verdade de envio e
--     `ob_campaign_health.last_dispatch_at`, derivado de `ob_activities`
--     (`li_invite_sent`/`li_message_sent`/`email_sent`) - NUNCA o `dispatched` do
--     `ob_tick`, que conta LOOKUP e nao envio (contrato-motor / #5).
--   * JANELA POR CAMPANHA, nao a coarse UTC. `ob_in_window(timezone, active_days,
--     start_hour, end_hour)` - o MESMO predicado que o `ob_tick` usa para decidir se
--     a campanha pode enviar agora. Campanha BR e US tem janelas diferentes.
--   * LIMIAR 3h (decisao da usuaria) medido em DUAS ancoras, as duas obrigatorias:
--       - `last_dispatch_at < now()-3h` (ou nulo): 0 envio real ha >=3h;
--       - `next_run_soonest < now()-3h`: a fila vencida ja espera ha >=3h. Sem esta
--         segunda ancora, uma campanha recem-ativada (backlog de 20min) abriria
--         "PARADA ha 3h" - um susto, nao um alerta.
--   * CAPS DISPONIVEIS de verdade, no sender REALMENTE fixado. Percorre as matriculas
--     vencidas da campanha e exige que ALGUMA tenha o seu sender fixado
--     (`assigned_linkedin_account` / `assigned_email_sender_id`) com folga AGORA em
--     `ob_sender_health`. LinkedIn: flag='ok' (active + CONECTADO + cota diaria/
--     semanal - exclui `cap_reached` E `disconnected_recent`, senao co-dispararia com
--     a condicao 4). E-mail: o flag nao reflete cap, entao a folga e `left_today>0`.
--   * "TODA 1o GRAU" nao abre, e SEM guarda explicita. Quando o contato ja e 1o grau,
--     o `ob_tick` PULA o convite e AVANCA a matricula (linhas ~637-654 do ob_tick).
--     Audiencia toda 1o grau DRENA - nao acumula backlog vencido ha 3h. So abriria se
--     o tick estivesse REALMENTE parado - alerta legitimo; nomear a campanha deixa o
--     operador descartar (risco aceito no techspec).
--   * MENSAGEM pt-BR, autoexplicativa em texto puro ("PARADA ha 4h"), SEM PII alem
--     do nome da campanha + contagens.
--   * LIMITACAO CONHECIDA (M3 do review 4.0): uma campanha em "busy-loop" - matriculas
--     reagendadas a cada poucos minutos - mantem `next_run_soonest` no futuro e NAO e
--     pega pela 14; nesse caso so o `campaign_stale` (>26h) cobre. Limitacao honesta,
--     nao bug: a 14 vigia a fila PARADA, nao a que gira sem sair.
--
-- Aplicado em 2026-09-14. Migrations: ob_engine_alerts_campaign_starved_v1 (a 14a
--   condicao) + ob_engine_alerts_campaign_starved_v2_caps_ok (M2 do review: caps do
--   LinkedIn via flag='ok' em vez de left_today/weekly_left crus, p/ excluir conta
--   desconectada). Testes: ob_engine_alerts_campanha_parada.test.sql (14/14, banco,
--   transacao que aborta). Reusa sem alterar: ob_campaign_health, ob_sender_health,
--   ob_alert_reconcile, ob_alert_state, ob_alert_log, ob_in_window, cron jobid 38,
--   edge ob-engine-alert.
-- =============================================================================

create or replace function public.ob_engine_alerts()
 returns table(alert_key text, severity text, title text, detail text, notify boolean)
 language sql
 security definer
 set search_path to 'public'
as $function$
  -- 1-3) Falhas de envio (LinkedIn/e-mail/bounce) - REGISTRA, NAO notifica
  select 'send_error:linkedin', 'error', 'Falha de envio no LinkedIn',
         'falhas recentes: ' || count(*) || coalesce(' · ex: ' || max(error_reason), ''), false
  from ob_enrollments
  where status = 'error' and assigned_linkedin_account is not null and error_at > now() - interval '2 hours'
  having count(*) > 0
  union all
  select 'send_error:email', 'error', 'Falha de envio no e-mail',
         'falhas recentes: ' || count(*) || coalesce(' · ex: ' || max(error_reason), ''), false
  from ob_enrollments
  where status = 'error' and assigned_email_sender_id is not null and error_at > now() - interval '2 hours'
  having count(*) > 0
  union all
  select 'email_bounce', 'error', 'Bounce de e-mail', 'bounces recentes: ' || count(*), false
  from ob_enrollments
  where status = 'bounced' and error_at > now() - interval '2 hours'
  having count(*) > 0
  union all
  -- 4) Conta LinkedIn desconectada - NOTIFICA
  select 'li_account_down:' || coalesce(account,'?'), 'error', 'Conta LinkedIn desconectada',
         'sender ' || sender || ' (conta ' || coalesce(account,'?') || ')', true
  from ob_sender_health where channel = 'linkedin' and flag = 'disconnected_recent'
  union all
  -- 5) Sender inativo com fila - NOTIFICA
  select 'sender_stuck:' || channel || ':' || coalesce(account,'?'), 'warn', 'Sender inativo com fila',
         channel || ' · ' || sender || ' · ' || coalesce(assigned_live,0) || ' enrollments parados', true
  from ob_sender_health where flag = 'inactive_with_queue'
  union all
  -- 6) Webhook inbound e-mail mudo - NOTIFICA
  select 'webhook_silent:email_inbound', 'error', 'Webhook de inbound (e-mail) mudo',
         'warm-up enviando mas 0 respostas processadas há 2h (Resend Receiving/email-inbound?)', true
  from (select max(sent_at) filter (where direction='open' and status='sent')  as last_open,
               max(sent_at) filter (where direction='reply') as last_reply from warmup_log) w
  where extract(isodow from now()) between 1 and 5
    and extract(hour from now() at time zone 'UTC') between 13 and 23
    and w.last_open  > now() - interval '45 minutes'
    and (w.last_reply is null or w.last_reply < now() - interval '2 hours')
  union all
  -- 7) Webhook inbound LinkedIn mudo - NOTIFICA
  select 'webhook_silent:unipile', 'error', 'Webhook de inbound (LinkedIn) mudo',
         'último evento ' || coalesce(to_char(m.last at time zone 'UTC','YYYY-MM-DD HH24:MI'),'nunca') || ' UTC', true
  from (select max(received_at) as last from li_webhook_raw) m
  where extract(isodow from now()) between 1 and 5
    and extract(hour from now() at time zone 'UTC') between 13 and 23
    and coalesce(m.last, 'epoch'::timestamptz) < now() - interval '6 hours'
    and exists (select 1 from ob_enrollments
                where status in ('active','waiting') and assigned_linkedin_account is not null)
  union all
  -- 8) Campanha ativa sem dispatch ha >26h - NOTIFICA
  select 'campaign_stale:' || campaign_id, 'error', 'Campanha sem envio há >26h', campaign_name, true
  from ob_campaign_health where campaign_status = 'active' and flow_flag = 'stale_gt_26h'
  union all
  -- 9) Resend / envio de e-mail com falha - NOTIFICA
  select 'resend_down', 'error', 'Resend / envio de e-mail com falha',
         'falhas de envio de warm-up (Resend) em 30min: ' || count(*)
           || coalesce(' · ex: ' || left(max(error),120), ''), true
  from warmup_log
  where direction='open' and status='failed' and sent_at > now() - interval '30 minutes'
  having count(*) >= 2
  union all
  -- 10) Drainer de e-mail em lote parado - NOTIFICA
  select 'batch_stuck', 'error', 'Drainer de e-mail em lote parado',
         'linhas presas em batching: ' || count(*)
           || ' · mais antiga ha ' || round(extract(epoch from (now() - min(created_at)))/60) || 'min'
           || ' (cron ob_drain_email / edge email-push-batch)', true
  from email_outbox
  where status = 'batching'
    and created_at < now() - interval '45 minutes'
    and extract(isodow from now()) between 1 and 5
  having count(*) > 0

  -- 11) ENGAJAMENTO - conta da rotina fora de combate - NOTIFICA
  -- TRES motivos, e o terceiro entrou no review: BALDE DE LEITURA NAO SEMEADO.
  -- li_senders.read_tokens e read_tokens_refilled_at sao nullable e SEM DEFAULT, e o
  -- ob_li_reserve_read so faz UPDATE quando o saldo calculado ja e >= 1 - sendo ele o
  -- unico escritor de read_tokens_refilled_at. Com read_tokens < 1 e refilled_at NULL o
  -- saldo e 0 para SEMPRE: a conta nunca varre, nunca descobre post, nunca reage. Conta
  -- nova nasce nesse estado e NADA alertava - ela esta active e conectada (motivos 1 e 2
  -- nao pegam) e o eng_stale tambem nao pega, porque a fila dele exige candidato
  -- aprovado e candidato so existe se a varredura rodou.
  -- Exige alvo ATIVO na conta: conta caida sem ninguem esperando nao bloqueia nada.
  union all
  select 'eng_account_down:' || sh.account, 'error', 'Conta de engajamento indisponivel',
         sh.sender || ' (' || sh.account || ') '
         || case when not coalesce(sh.active, false)
                   then 'esta PAUSADA em li_senders'
                 when sh.flag = 'disconnected_recent'
                   then 'aparece DESCONECTADA nas ultimas 24h'
                 else 'NUNCA VARRE: balde de leitura nao semeado (read_tokens < 1 com '
                      || 'read_tokens_refilled_at nulo - o ob_li_reserve_read nunca reabastece)'
            end
         || ' · rotina(s): ' || x.rotinas
         || ' · ' || x.alvos || ' lead(s) ativo(s) sem ninguem para reagir', true
  from ob_sender_health sh
  join li_senders sn on sn.unipile_account_id = sh.account
  join lateral (
    select string_agg(q.name, ', ' order by q.name) as rotinas, sum(q.n)::int as alvos
      from (
        select r.name, count(*)::int as n
          from ob_eng_accounts ea
          join ob_eng_routines r on r.id = ea.routine_id
          join ob_eng_targets  t on t.routine_id = r.id
                                and t.assigned_account_id = ea.unipile_account_id
         where ea.unipile_account_id = sh.account
           and ea.is_active
           and r.status = 'active'
           and t.status = 'active'
         group by r.id, r.name
      ) q
  ) x on x.alvos > 0
  where sh.channel = 'linkedin'
    and (sh.flag = 'disconnected_recent'
         or not coalesce(sh.active, false)
         or (coalesce(sn.read_tokens, 0) < 1 and sn.read_tokens_refilled_at is null))

  -- 12) ENGAJAMENTO - TAXA de falha de reacao em 2h - NOTIFICA
  -- AGREGADO, nunca por acao (o PRD deixa notificacao por reacao fora do escopo).
  -- Fonte: ob_eng_events (append-only). NAO o ledger, que e reescrito no retry (#11).
  -- Dois limiares: >=5 tentativas mata o "1 de 1 = 100%", >=30% mata o transiente.
  -- O FILTRO `payload->>'noop' is null` E O RF-15, e sem ele a condicao mentia: a
  -- unipile-push trata account_unavailable e post_not_found como NO-OP (devolve 200 "para
  -- o tick nao contar falha") mas grava 'failed' no ledger, logo li_react_failed aqui. A
  -- regra estava aplicada no lado do tick e esquecida no lado do alerta - o quarto par
  -- simetrico deste subsistema. Conta desconectada dava 5/5=100% e abria eng_error EM
  -- CIMA do eng_account_down; lead que apagou os posts abria alerta sem defeito nenhum.
  -- Sucesso com noop ('already_reacted') CONTINUA contando: a curtida existe.
  union all
  select 'eng_error:' || e.routine_id::text, 'error', 'Rotina de engajamento com falhas',
         r.name || ' · ' || e.falhas || ' falha(s) em ' || e.tentativas
         || ' tentativa(s) nas ultimas 2h (' || round(100.0 * e.falhas / e.tentativas) || '%)'
         || coalesce(' · ex: ' || left(e.exemplo, 120), ''), true
  from (
    select ev.routine_id,
           count(*) filter (where ev.event_type = 'li_react_failed')::int as falhas,
           count(*)::int as tentativas,
           max(ev.payload->>'error_reason') filter (where ev.event_type = 'li_react_failed') as exemplo
      from ob_eng_events ev
     where ev.created_at > now() - interval '2 hours'
       and (ev.event_type = 'li_post_reacted'
            or (ev.event_type = 'li_react_failed' and ev.payload->>'noop' is null))
     group by ev.routine_id
  ) e
  join ob_eng_routines r on r.id = e.routine_id
  where e.tentativas >= 5
    and e.falhas::numeric / e.tentativas >= 0.30

  -- 13) ENGAJAMENTO - rotina ativa, com fila pronta, sem reagir - NOTIFICA
  -- Cinco portas, porque silencio legitimo e o caso COMUM (RF-15):
  --   a) rotina 'active' com starts_at ha mais de 4h;
  --   b) janela da CONTA aberta agora (#54) E aberta ha >=4h hoje, na MESMA conta;
  --   c) alguma conta com cota sobrando hoje (teto batido = adiamento, RF-07);
  --   d) publicacao APROVADA e NUNCA TENTADA esperando, de alvo ativo, com vaga no
  --      teto do lead e sem reacao hoje;
  --   e) nenhuma reacao nas ultimas 4h.
  union all
  select 'eng_stale:' || r.id::text, 'error', 'Rotina de engajamento parada',
         r.name || ' · '
         || case when h.last_reacted_at is null then 'nunca reagiu'
                 else 'ultima reacao ' || to_char(h.last_reacted_at at time zone 'UTC',
                                                  'YYYY-MM-DD HH24:MI') || ' UTC' end
         || ' · ' || q.fila || ' publicacao(oes) aprovada(s) esperando'
         || ' · janela aberta ha ' || w.horas_abertas || 'h'
         || case when w.sem_balde > 0
                 then ' · ATENCAO: ' || w.sem_balde
                      || ' conta(s) com balde de leitura morto (nunca varre - ver eng_account_down)'
                 else '' end, true
  from ob_eng_routines r
  join ob_eng_health   h on h.routine_id = r.id
  -- A janela e avaliada POR CONTA e so depois agregada: `bool_or(em_janela)` ao lado de
  -- `max(horas)` somava metades de contas DIFERENTES, e numa rotina multi-mercado a
  -- conta de Sao Paulo podia estar em janela enquanto a de Nova York tinha as 4h.
  join lateral (
    select bool_or(a.em_janela and a.horas >= 4)                      as pode_ha_4h,
           max(a.horas) filter (where a.em_janela)                    as horas_abertas,
           count(*) filter (where a.balde_morto)::int                 as sem_balde
      from (
        select coalesce(ob_li_in_window(s.unipile_account_id), false) as em_janela,
               (extract(hour from now() at time zone coalesce(mc.business_tz, 'America/New_York'))
                - coalesce(mc.hour_start, 9))::int                    as horas,
               (coalesce(s.read_tokens, 0) < 1 and s.read_tokens_refilled_at is null) as balde_morto
          from ob_eng_accounts ea
          join li_senders s on s.unipile_account_id = ea.unipile_account_id
          left join li_market_config mc on mc.market = lower(s.market)
         where ea.routine_id = r.id and ea.is_active
      ) a
  ) w on w.pode_ha_4h
  join lateral (
    select count(*)::int as fila
      from ob_eng_post_candidates c
      join ob_eng_targets t on t.id = c.target_id
      left join li_senders s2 on s2.unipile_account_id = t.assigned_account_id
      left join li_market_config mc2 on mc2.market = lower(s2.market)
     where c.routine_id = r.id
       and t.status = 'active'
       and (c.screen_safe = true or r.screen_enabled = false)
       and t.reactions_done < r.max_per_lead
       and (t.last_reacted_on is null
            or t.last_reacted_on < (now() at time zone coalesce(mc2.business_tz,
                                                               'America/New_York'))::date)
       and c.discovered_at < now() - interval '4 hours'
       and not exists (select 1 from ob_eng_actions a
                        where a.target_id = c.target_id and a.post_id = c.post_id)
  ) q on q.fila > 0
  where r.status = 'active'
    and r.starts_at is not null
    and r.starts_at < now() - interval '4 hours'
    and (h.last_reacted_at is null or h.last_reacted_at < now() - interval '4 hours')
    and exists (select 1 from jsonb_array_elements(h.accounts_usage) u
                 where coalesce((u->>'in_routine')::boolean, false)
                   and coalesce((u->>'sender_active')::boolean, false)
                   and coalesce((u->>'left_today')::int, 0) > 0)

  -- =========================================================================
  -- 14) MOTOR - campanha ativa PARADA na janela (fila vencida, caps livres, 0 envio >=3h)
  -- =========================================================================
  -- A sentinela de "parada silenciosa" do envio outbound (Feature 4 do PRD da
  -- fila-justa). O campaign_stale (condicao 8) so acorda com >26h sem dispatch; esta
  -- pega no MESMO DIA, dentro da janela, quando a fila esta vencida e os caps livres.
  -- Cada where e uma porta que erra para MENOS (este canal e vermelho):
  --   a) campanha 'active';
  --   b) DENTRO da janela DA CAMPANHA (ob_in_window, o mesmo predicado do ob_tick);
  --   c) fila VENCIDA (overdue_15m > 0);
  --   d) 0 ENVIO REAL ha >=3h (last_dispatch_at de ob_activities: li_invite_sent/
  --      li_message_sent/email_sent, nulo ou < now()-3h; NUNCA o dispatched do tick, #5);
  --   e) a fila ja envelheceu >=3h (next_run_soonest < now()-3h; sem isto uma campanha
  --      recem-ativada abriria "PARADA ha 3h" no susto);
  --   f) CAPS DISPONIVEIS de verdade: alguma matricula vencida tem o SEU sender fixado
  --      (assigned_*) com folga AGORA em ob_sender_health. No LinkedIn a folga e o flag
  --      'ok' - que exige active + CONECTADO + cota diaria/semanal (exclui cap_reached E
  --      disconnected_recent, senao co-dispararia com a condicao 4). No e-mail o flag nao
  --      reflete cap, entao a folga e left_today>0. Sem sender com folga, esta paceada/
  --      caida, nao parada - e nao abre.
  -- "Toda 1o grau" nao precisa de guarda: o ob_tick pula o convite e AVANCA a matricula
  -- (linhas ~637-654), entao audiencia toda 1o grau DRENA e nunca vira backlog vencido ha
  -- 3h. Chave UNICA por campanha (PK de ob_alert_state). pt-BR, sem PII (nome + contagens).
  union all
  select 'campaign_starved:' || ch.campaign_id,
         'error',
         'Campanha parada (fila vencida, sem envio)',
         ch.campaign_name
           || ' · PARADA ha '
           || greatest(1, floor(extract(epoch from (now() - coalesce(ch.last_dispatch_at, ch.next_run_soonest))) / 3600))::int
           || 'h: ' || ch.overdue_15m || ' matricula(s) vencida(s), limite disponivel, 0 envios na janela',
         true
  from ob_campaign_health ch
  join ob_campaigns c on c.id = ch.campaign_id
  where ch.campaign_status = 'active'
    and public.ob_in_window(c.timezone, c.active_days, c.start_hour, c.end_hour)
    and ch.overdue_15m > 0
    and coalesce(ch.last_dispatch_at, 'epoch'::timestamptz) < now() - interval '3 hours'
    and ch.next_run_soonest < now() - interval '3 hours'
    and exists (
      select 1
        from ob_enrollments e
        left join ob_sender_health shl
               on shl.channel = 'linkedin' and shl.account = e.assigned_linkedin_account
        left join email_senders es on es.id = e.assigned_email_sender_id
        left join ob_sender_health she
               on she.channel = 'email' and she.account = es.from_email
       where e.campaign_id = ch.campaign_id
         and e.status in ('active','waiting')
         and e.next_run_at <= now() - interval '15 minutes'
         and (
              shl.flag = 'ok'
           or (she.active is true and coalesce(she.left_today, 0) > 0)
         )
    );
$function$;

comment on function public.ob_engine_alerts() is
  'Detector de saude do motor ob_*: conjunto de problemas AGORA (0 linhas = saudavel), '
  'lido pelo ob_alert_reconcile(''engine'') a cada 15 min (cron jobid 38). 14 condicoes: '
  '10 do motor (envio/bounce/conta/webhook/campanha_stale>26h/resend/batch), 3 do '
  'engajamento (eng_account_down/eng_error/eng_stale) e campaign_starved - campanha '
  'ativa, DENTRO da janela (ob_in_window), com fila vencida (overdue_15m>0) que ja '
  'espera ha >=3h (next_run_soonest), 0 envio REAL ha >=3h (last_dispatch_at de '
  'ob_activities, nunca o dispatched do tick) e ALGUM sender com fila e folga de cap '
  '(ob_sender_health: LinkedIn flag=ok, e-mail left_today>0). Cada alert_key aparece no '
  'MAXIMO uma vez: ob_alert_state tem PK em alert_key e o insert do reconcile nao tem on conflict.';

revoke all on function public.ob_engine_alerts() from public, anon, authenticated;
grant execute on function public.ob_engine_alerts() to service_role;
