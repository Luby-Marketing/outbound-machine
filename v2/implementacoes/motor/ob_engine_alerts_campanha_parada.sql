-- =============================================================================
-- ob_engine_alerts  |  ESPELHO VIVO do detector de saude do motor ob_*
--   18 pecas. Ultima mudanca: alertas_14c_openrouter_alertas (tarefa 13.0 de prd-alertas-acionaveis, 13.6; 21/12/2026,
--   migracao 20261221182055): a peca "20) OPENROUTER" entrou ANTES do ramo 19 (cold call) e le
--   ob_openrouter_alerts() (openrouter_saldo, openrouter_config:<codigo>, openrouter_sonda_parada); as 17 pecas de antes
--   ficaram byte a byte (pecas 1-16 iguais, peca 18 = antiga 17). Antes: alertas_13_ramo8_pendente_desde (17/11 18:47
--   UTC, migracao 20261117184737): o
--   relogio do ramo 8 (campaign_stale) ganhou o piso "desde quando o pendente mais antigo do tipo esta pendente"
--   (ob_motor_pendentes_por_tipo_desde); so o trecho $r8b$ trocado pelo $r8c$. Antes: tarefa 6.0 de
--   prd-alertas-acionaveis - alertas_06_sonda_respostas
--   (06/11 21:08 UTC): sairam os ramos 6 (webhook_silent:email_inbound) e 9 (resend_down), que liam o
--   warmup_log parado desde 28/09; a sonda de respostas de e-mail foi para a fonte email
--   (ob_email_health_alerts, chave email_respostas_mudas). Antes: tarefa 5.0 - alertas_05 (ramos 5, 8 e 14,
--   19:17 UTC) e alertas_05b_review_ajustes (ramos 8 e 14 por TIPO de envio, 20:19 UTC).
--
-- ██ NAO REAPLIQUE ARQUIVO ANTIGO POR CIMA DESTE. ██
--    O detector e UMA funcao sql de um `union all` so - nao ha como acrescentar ou trocar uma
--    condicao sem REESCREVER o corpo inteiro. Este arquivo e a definicao viva.
--    Reaplicar `fase2/ob_engine_alerts.sql` (9 condicoes), o `engajamento/012` (13), a 032/033
--    (18) ou o `cold-call/014` apaga em silencio o que veio depois. Confira a contagem de ramos
--    (16 `\n  union all\n` = 17 ramos) e o md5 contra o banco antes de confiar.
--
-- file = DB: o CORPO abaixo (entre os marcadores) e byte-a-byte o `prosrc` vivo.
--    md5 do corpo: b6a79aace867cd33bf609561284f8f02 (40.612 caracteres; 18 pecas)
--    historico do corpo: b1671827 (14 cond.) -> b8a9f22c (032) -> 684c0890 (033, 18 cond.)
--      -> e3d4dba6 (cold-call/014, ramo 19) -> 640a430e (alertas_05, ramos 5/8/14)
--      -> 4274e8ef (alertas_05b, ramos 8 e 14: relogio e retencao por tipo de envio, review A1)
--      -> 85efb7fe (alertas_06, sem os ramos 6 e 9: as 17 pecas restantes com o md5 de antes; reinserir os
--         trechos $r6$/$r9$ de alertas_06_sonda_respostas.sql nas posicoes 6 e 9 devolve 4274e8ef).
--      -> 95932fce (alertas_13, ramo 8 com piso "pendente desde"; trocar o $r8c$ pelo $r8b$ de
--         alertas_13_ramo8_pendente_desde.sql devolve 85efb7fe - conferido no arquivo e no banco em 17/11).
--      -> b6a79aac (alertas_14c, peca 20 do OpenRouter antes do ramo 19; tirar o trecho $p20$ de
--         alertas_14c_openrouter_alertas_rollback.sql devolve 95932fce - conferido no arquivo e no banco em 21/12).
--    Os comentarios numerados dos ramos NAO foram renumerados (mudaria o md5 das pecas): a lista pula do 5
--    para o 7 e do 8 para o 10. Rollback da 6.0: motor/alertas_06_rollback.sql.
--    A 05b troca os trechos $r8a$/$r14a$ (os da 05) pelos $r8b$/$r14b$; prova reversa = 640a430e e as 16
--    pecas sem trecho trocado com o md5 de 640a430e. Rollback das duas: motor/alertas_05_rollback.sql.
--    A 5.0 nao redigitou os outros 16 ramos: a migracao LE o corpo vivo, confere o md5, recorta
--    os tres trechos por posicao (md5 de cada um conferido) e troca so eles. Prova reversa:
--    trocar os trechos novos pelos antigos devolve e3d4dba6; as 15 pecas do split que nao contem
--    trecho trocado (1-4, 6, 7, 9-12, 15-19) tem o md5 de antes (assercao 44 da suite alertas_05).
--    Reconstrucao local reproduzivel: corpo 684c0890 deste arquivo no git + emenda do 014 =
--    e3d4dba6; + os trechos $r5$/$r8$/$r14$ de alertas_05_calendario_campanha_parada.sql =
--    640a430e; + os trechos $r8b$/$r14b$ de alertas_05b_review_ajustes.sql = 4274e8ef.
--
-- AS 17 CONDICOES (numeracao historica; 6 e 9 sairam na 6.0)
--   MOTOR (1-10)   send_error:linkedin · send_error:email · email_bounce ·
--                  li_account_down · sender_stuck (5) · webhook_silent:unipile (7) ·
--                  campaign_stale (8) · batch_stuck (10)
--   ROTINA v1 (11-13) eng_account_down · eng_error · eng_stale
--   MOTOR (14)     campaign_starved - campanha ativa e PARADA dentro da janela
--   CADENCIA DE ENGAJAMENTO (15-18), tarefa 8.0 de prd-comentarios-linkedin:
--     15) li_engage_error:<conta>        >=30% de falha com >=5 tentativas em 2h, no-op
--                                        fora (#93), adiamento por "conta recusou" dentro
--                                        (#137); 4xx de `type` novo abre na 1a ocorrencia
--     16) li_comment_uncertain:<conta>   comentario sem reconciliar ha >1h, ancorado em
--                                        payload.incerto_desde (NUNCA updated_at)
--     17) li_comment_watch:<conta>       leitura das respostas parada - 4 sinais
--     18) li_engage_sem_progresso:<camp> matricula em passo de curtir/comentar sem
--                                        NENHUMA linha no ledger ha >3h, janela aberta
--   OPENROUTER (20) ob_openrouter_alerts() (motor/alertas_14c_openrouter_alertas.sql) - no texto fica ANTES do 19:
--     openrouter_saldo (🟡 < 7 dias de consumo; 🔴 < 2 dias ou < US$ 5), openrouter_config:<codigo> (🔴 na 1a falha
--     de configuracao da conta/chave/modelo; pedido_recusado 🟡), openrouter_sonda_parada (🟡 3 h sem leitura boa).
--     Regras ajustadas na alertas_14d (21/12, review B1) sem mudar este corpo: 🔴 pelo ritmo so com 3+ dias de
--     leitura; openrouter_config aberta enquanto houver mensagem esperando; pedido_recusado a partir de 2 pessoas.
--   COLD CALL (19) ob_cold_call_enrich_alerts() (cold-call/014) - nao tocar
--
-- TAREFA 5.0 (prd-alertas-acionaveis), o que mudou nos ramos 5, 8 e 14:
--    5) sender_stuck: so matricula viva de campanha 'active'; detalhe nomeia ate 3 campanhas;
--       le li_senders/email_senders direto (sem o ob_li_budget da view ob_sender_health).
--    8) campaign_stale ("Campanha sem envio"): POR TIPO de envio pendente (ob_motor_pendentes_por_tipo),
--       uma janela de HORAS DE ENVIO (ob_motor_limite_sem_envio; e-mail na janela da campanha, LinkedIn na
--       do mercado da conta; x dias UTC do tick lidos de cron.job) sem envio DAQUELE tipo desde
--       greatest(ultimo envio do tipo, desde do status 'active'). Antes: >26h de relogio por campanha.
--   14) campaign_starved: so avaliavel com o motor enviando e >=3 horas de envio na janela de
--       hoje; abre com >=3 horas de envio paradas; RETENCAO pelo ob_alert_state (chave aberta,
--       campanha ativa, sem envio do TIPO parado desde opened_at -> continua emitida enquanto nao avaliavel).
--    Funcoes de apoio e motivo de fechamento: motor/alertas_05_calendario_campanha_parada.sql.
--
-- COMO O ALERTA CHEGA AO DISCORD (desde 06/11, reconcile v2 e edge v19):
--    cron jobid 38 (`ob_engine_alert`, */15) -> edge `ob-engine-alert` ->
--    `ob_alert_reconcile_engine_v2()` -> `ob_alert_reconcile_v2('engine')`, que atualiza
--    `ob_campaign_status_visto` ANTES do detector e faz o diff contra `ob_alert_state` /
--    `ob_alert_log` (abre, escala, fecha 🟢/⚪ com o motivo de `ob_alert_motivo`).
--    ⚠️ A chave e UNICA (PK de `ob_alert_state`): duas linhas com a mesma chave derrubam o ciclo
--    INTEIRO do motor (#89). Por isso toda condicao por conta/campanha AGREGA.
--    ⚠️ Qualquer varredura de `ob_alert_log` filtra por `alert_key`/`source`, NUNCA so por
--    `transition` (a tabela e multi-subsistema).
--
-- Testes: motor/alertas_05_calendario_campanha_parada.test.sql (ramos 5, 8 e 14, 65 assercoes;
--    substitui motor/ob_engine_alerts_campanha_parada.test.sql, que testa a regra antiga do 14
--    e passa a falhar por construcao) e engajamento/032-033 (condicoes 15-18).
--    motor/alertas_06_sonda_respostas.test.sql (44 assercoes: sem os ramos 6 e 9, prova reversa).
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
  -- 5) Remetente inativo com fila de campanha ATIVA - NOTIFICA
  --    Tarefa 5.0 de prd-alertas-acionaveis (RF-20). Antes lia ob_sender_health.inactive_with_queue, que conta
  --    matricula viva de QUALQUER campanha: as 1.335 do Daniel (05/11) eram todas de campanha pausada. Agora so
  --    conta matricula viva (active/waiting) de campanha 'active', e o detalhe nomeia ate 3 campanhas. Le
  --    li_senders/email_senders direto, com a mesma regra de "inativo" da view (LinkedIn `not active`, e-mail
  --    `status <> 'active'`) e sem o ob_li_budget por conta que a view calcula. Chave igual a de antes.
  select 'sender_stuck:' || q.channel || ':' || coalesce(q.account, '?'), 'warn', 'Remetente inativo com fila',
         q.channel || ' · ' || coalesce(q.sender, '?') || ' · ' || q.pessoas
           || ' pessoa(s) parada(s) em campanha ativa: ' || q.campanhas, true
  from (
    select k.channel, k.account, max(k.sender) as sender, sum(k.n)::int as pessoas,
           string_agg(k.name, ', ' order by k.n desc, k.name) filter (where k.ord <= 3)
             || case when count(*) > 3 then ' e mais ' || (count(*) - 3) || ' campanha(s)' else '' end
             as campanhas
      from (
        select f.channel, f.account, max(f.sender) as sender, cp.name, count(*)::int as n,
               row_number() over (partition by f.channel, f.account order by count(*) desc, cp.name) as ord
          from (
                select 'linkedin'::text as channel, s.unipile_account_id as account,
                       s.display_name as sender, e.campaign_id
                  from li_senders s
                  join ob_enrollments e on e.assigned_linkedin_account = s.unipile_account_id
                 where not s.active
                   and e.status in ('active', 'waiting')
                union all
                select 'email'::text, es.from_email, es.display_name, e.campaign_id
                  from email_senders es
                  join ob_enrollments e on e.assigned_email_sender_id = es.id
                 where es.status <> 'active'
                   and e.status in ('active', 'waiting')
               ) f
          join ob_campaigns cp on cp.id = f.campaign_id and cp.status = 'active'
         group by f.channel, f.account, cp.id, cp.name
      ) k
     group by k.channel, k.account
  ) q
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
  -- 8) Campanha ativa sem envio por UMA JANELA de envio, POR TIPO de envio pendente - NOTIFICA
  --    Tarefa 5.0 de prd-alertas-acionaveis (RF-16, RF-17, RF-19), com o ajuste A1 do review (06/11):
  --    a) campanha 'active';
  --    b) para cada TIPO com envio pendente (ob_motor_pendentes_por_tipo_desde: e-mail, convite, mensagem/inmail,
  --       visita, curtida, comentario; fora as esperas legitimas do ob_tick), o relogio e o ultimo envio DAQUELE
  --       tipo (eventos de ob_motor_tipos_envio em ob_activities), com piso no desde do status 'active'
  --       (ob_campaign_status_visto, que o reconcile v2 atualiza antes do detector) e - alertas_13, 17/11 - piso
  --       em desde quando o pendente MAIS ANTIGO daquele tipo esta pendente (aceite, fim da espera, carga, passo
  --       anterior; nunca um reagendamento). Sem este piso, a campanha que passava semanas sem nada daquele tipo
  --       abria no minuto em que o primeiro item vencia (Networking Rodrigo, 16/11 23:15 e 17/11 17:30);
  --    c) abre quando ALGUM tipo pendente passou >= ob_motor_limite_sem_envio(janela) horas de envio sem envio
  --       proprio (ob_motor_horas_envio_canal: e-mail na janela da campanha, LinkedIn na janela do mercado da
  --       conta; x dias UTC do tick). Um envio de OUTRO tipo nao zera o relogio: era o que fechava o laco de
  --       convites como "voltou a enviar" quando saia uma mensagem (Talent Pool US (offer), 06/11 19:45).
  --    Cobre o laco de reagendamento (Auto Lenders), que o "fila vencida" (ramo 14) nao ve. NAO usar
  --    overdue_15m aqui. O detalhe lista os tipos parados ("envio parado: convites (...)"): e dele que o
  --    ob_alert_motivo tira o tipo para o 🟢 (ob_motor_envio_parado_voltou). Envio real = ob_activities.
  select 'campaign_stale:' || c.id, 'error', 'Campanha sem envio',
         c.name || ' · envio parado: ' || t.parados, true
  from ob_campaigns c
  left join ob_campaign_status_visto sv on sv.campaign_id = c.id and sv.status = 'active'
  join lateral (
    select string_agg(x.rotulo || ' (' || x.n || ' pendente(s), ' || floor(x.horas)::int
                        || 'h de janela de envio sem enviar, limite ' || trim_scale(x.limite) || 'h, '
                        || case when x.desde is not null and x.relogio = x.desde
                                     and x.desde is distinct from x.ultimo
                                     and x.desde is distinct from sv.desde
                                then 'pendente desde '
                                when x.ultimo is not null and x.ultimo >= coalesce(sv.desde, '-infinity'::timestamptz)
                                then 'último em ' else 'ativa desde ' end
                        || to_char(x.relogio at time zone 'UTC', 'DD/MM HH24:MI') || ' UTC)',
                      '; ' order by x.ordem) as parados
      from (
        select tp.rotulo, tp.ordem, p.n, p.desde, u.ultimo, r.relogio, h.horas,
               public.ob_motor_limite_sem_envio(h.janela) as limite
          from public.ob_motor_pendentes_por_tipo_desde(c.id) p
          join public.ob_motor_tipos_envio() tp on tp.familia = p.familia
          cross join lateral (
            select max(a.created_at) as ultimo
              from ob_activities a
             where a.campaign_id = c.id
               and a.event_type = any (tp.eventos)
          ) u
          cross join lateral (select coalesce(greatest(u.ultimo, sv.desde, p.desde), c.created_at) as relogio) r
          cross join lateral public.ob_motor_horas_envio_canal(c.id, tp.canal, r.relogio, now()) h
      ) x
     where x.horas >= x.limite
  ) t on t.parados is not null
  where c.status = 'active'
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
  -- 14) MOTOR - campanha ativa PARADA na janela (fila vencida, caps livres, 0 envio em 3 horas de envio)
  -- =========================================================================
  -- A sentinela de "parada silenciosa" do mesmo dia (Feature 4 do PRD da fila-justa). Cada porta erra para
  -- MENOS (este canal e vermelho):
  --   a) campanha 'active';
  --   b) DENTRO da janela DA CAMPANHA (ob_in_window, o mesmo predicado do ob_tick);
  --   c) fila VENCIDA (overdue_15m > 0);
  --   d) 0 ENVIO REAL ha >=3h (last_dispatch_at de ob_activities, nunca o dispatched do tick, #5);
  --   e) a fila ja envelheceu >=3h (next_run_soonest < now()-3h);
  --   f) CAPS DISPONIVEIS de verdade: alguma matricula vencida tem o SEU sender fixado com folga AGORA em
  --      ob_sender_health (LinkedIn: flag 'ok'; e-mail: ativo e left_today > 0). Sem folga, esta paceada/caida;
  --   g) tarefa 5.0 (RF-16, RF-18, RF-19): a regra so e AVALIAVEL com o motor enviando agora (horas de envio no
  --      ultimo minuto) e >= 3 HORAS DE ENVIO desde a abertura da janela de hoje; e abre com >= 3 horas de envio
  --      desde greatest(abertura de hoje, ultimo envio real, desde do status 'active' em
  --      ob_campaign_status_visto). Horas de envio = ob_motor_horas_envio (o maior entre os canais: e-mail na
  --      janela da campanha, LinkedIn na do mercado da conta; x dias UTC do tick).
  --   Janela da campanha com menos de 3 h: nunca fica avaliavel, entao este ramo nao abre nela (review B1).
  -- RETENCAO (RF-18): chave JA aberta nesta fonte (ob_alert_state, source 'engine'), campanha 'active', nenhum
  --   envio DO TIPO PARADO depois de opened_at (ob_motor_envio_parado_voltou, review A1: os tipos vem do detalhe,
  --   "envio parado: ...") e a regra NAO avaliavel agora -> o ramo continua emitindo a chave. Quando a regra volta
  --   a ser avaliavel (3 horas de envio na janela seguinte), ela decide: segue aberta, ou fecha com o motivo de
  --   ob_alert_motivo. Unica dependencia do detector no estado, de proposito. Chave UNICA por campanha.
  union all
  select 'campaign_starved:' || ch.campaign_id,
         'error',
         'Campanha parada (fila vencida, sem envio)',
         ch.campaign_name
           || ' · envio parado: ' || coalesce(j.parados, 'nenhum envio pendente agora')
           || case when j.avaliavel
                   then ' · PARADA há ' || greatest(1, floor(j.horas_paradas))::int || 'h de janela de envio: '
                        || ch.overdue_15m || ' matrícula(s) vencida(s), limite disponível, 0 envios na janela'
                   else ' · fora do horário de envio: o aviso segue aberto até a próxima janela mostrar se a'
                        || ' campanha voltou a enviar' end,
         true
  from ob_campaign_health ch
  join ob_campaigns c on c.id = ch.campaign_id
  left join ob_campaign_status_visto sv on sv.campaign_id = ch.campaign_id and sv.status = 'active'
  left join ob_alert_state ast on ast.alert_key = 'campaign_starved:' || ch.campaign_id and ast.source = 'engine'
  cross join lateral (
    select a.agora > 0 and a.hoje >= 3 as avaliavel,
           case when a.agora > 0 and a.hoje >= 3
                then public.ob_motor_horas_envio(c.id, greatest(a.inicio_hoje, ch.last_dispatch_at, sv.desde), now())
                else 0 end as horas_paradas,
           a.parados
      from (
        select w.inicio_hoje, w.agora,
               case when w.agora > 0 then public.ob_motor_horas_envio(c.id, w.inicio_hoje, now()) else 0 end as hoje,
               (select string_agg(tp.rotulo, ', ' order by tp.ordem)
                  from public.ob_motor_pendentes_por_tipo(c.id) p
                  join public.ob_motor_tipos_envio() tp on tp.familia = p.familia) as parados
          from (
            select (((now() at time zone c.timezone)::date + make_time(c.start_hour, 0, 0)) at time zone c.timezone)
                     as inicio_hoje,
                   public.ob_motor_horas_envio(c.id, now() - interval '1 minute', now()) as agora
             -- as duas portas abaixo exigem fila vencida ou chave aberta: sem nenhuma, nem calcula as horas
             where ch.overdue_15m > 0 or ast.alert_key is not null
          ) w
      ) a
  ) j
  where ch.campaign_status = 'active'
    and (
         (    public.ob_in_window(c.timezone, c.active_days, c.start_hour, c.end_hour)
          and ch.overdue_15m > 0
          and coalesce(ch.last_dispatch_at, 'epoch'::timestamptz) < now() - interval '3 hours'
          and ch.next_run_soonest < now() - interval '3 hours'
          and j.avaliavel
          and j.horas_paradas >= 3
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
          ))
      or (    ast.alert_key is not null
          and not public.ob_motor_envio_parado_voltou(ast.alert_key, c.id, ast.opened_at)
          and not j.avaliavel)
    )

  -- =========================================================================
  -- 15) ENGAJAMENTO DE CAMPANHA - TAXA de falha dos passos novos em 2h - NOTIFICA
  -- =========================================================================
  -- O par do eng_error (condicao 12), agora para visita/curtida/comentario da CADENCIA.
  -- Fonte: ob_activities append-only, nunca o ledger, que e reescrito na retentativa (#87).
  -- QUEM CONTA COMO FALHA (decisao 4 de tasks.md):
  --   * li_engage_failed SEM payload.noop. O noop e o RF-15 do lado do alerta (#93): falha do
  --     POST (invalid_post, resource_not_found, post fora da data) e a desistencia por conta
  --     indisponivel gravam noop e NAO sao tentativa - nem no numerador nem no denominador.
  --     Falha de validacao do texto (familia 'validacao') vem SEM noop e conta: e bug de quem
  --     enfileirou (#135).
  --   * li_engage_deferred com payload.conta_recusou (429, 401/403, 4xx de type desconhecido).
  --     conta_recusou e false so na classe 'indisponivel' - conta caida ja tem o alerta 4/11,
  --     e abrir os dois seria dois vermelhos para um fato (#93).
  --
  -- ## DUAS CORRECOES DO REVIEW DA 8.0 (achados M1 e M2). ##
  -- (M1) RECUSA ABRE NA PRIMEIRA OCORRENCIA, como o 4xx de type novo ja fazia. O limiar de
  --   5 tentativas era INALCANCAVEL para recusa: o mesmo ob_li_record_engagement que grava o
  --   li_engage_deferred chama ob_li_lock_engagement_day, que poe reserved_count = CAP CHEIO
  --   para (conta, acao, hoje) - logo existe no MAXIMO 1 evento de recusa por (conta, acao)
  --   por dia, 3 por conta. Um 429 as 10h deixava 1 falha, travava o comentario o dia inteiro
  --   e as visitas seguintes diluiam a taxa para 14%: o alerta ficava cego JUSTAMENTE para o
  --   limite, que e o caso para o qual ele existe (#87, #164). E defensavel abrir na 1a: uma
  --   recusa ja custou a cota do dia daquela acao naquela conta.
  -- (M2) A TAXA E POR (CONTA, ACAO), e a chave segue por conta. Os tetos sao 30/15/8, entao a
  --   visita domina o denominador: 12 visitas boas + 3 de 5 comentarios falhando davam 17,6%
  --   e NAO abriam, com a cota de comentario queimada em texto reprovado. Agora cada acao e
  --   medida no seu proprio ritmo (bool_or), e o detail diz qual estourou.
  -- UMA LINHA POR CHAVE (#89): o group by externo e por conta, e li_senders tem unico em
  --   unipile_account_id - nenhum join multiplica.
  union all
  select 'li_engage_error:' || e.conta, 'error', 'Passos de engajamento com falhas',
         coalesce(sn.display_name, '?') || ' (' || e.conta || ') · ' || e.resumo
         || case when e.n_recusa > 0
                 then ' · A CONTA RECUSOU (' || e.n_recusa || 'x): cada recusa esgota a cota do'
                      || ' dia daquela acao nesta conta'
                 else '' end
         || case when e.n_422 > 0
                 then ' · RESPOSTA NOVA DA UNIPILE, abre na 1a ocorrencia (' || e.n_422 || 'x): status '
                      || coalesce(e.status_422, '?') || ' · type ' || coalesce(e.type_422, '(sem type)')
                      || ' · corpo: ' || coalesce(left(e.corpo_422, 120), '(vazio)')
                 else '' end
         || coalesce(' · ex: ' || left(e.exemplo, 120), ''), true
  from (
    select q.conta,
           bool_or(q.estourou)                                as abre,
           string_agg(q.acao || ' ' || q.falhas || '/' || q.tentativas
                      || ' (' || round(100.0 * q.falhas / q.tentativas) || '%)'
                      || case when q.estourou then ' <<' else '' end,
                      ' · ' order by q.acao)                  as resumo,
           sum(q.n_422)::int                                  as n_422,
           sum(q.n_recusa)::int                               as n_recusa,
           max(q.status_422)                                  as status_422,
           max(q.type_422)                                    as type_422,
           max(q.corpo_422)                                   as corpo_422,
           max(q.exemplo)                                     as exemplo
      from (
        select a.payload->>'unipile_account_id' as conta,
               coalesce(a.payload->>'action', '?') as acao,
               count(*) filter (where a.event_type in ('li_engage_failed','li_engage_deferred'))::int as falhas,
               count(*)::int as tentativas,
               count(*) filter (where a.payload->>'classe' = '422_desconhecido')::int as n_422,
               count(*) filter (where a.payload->>'classe' in ('recusou','422_desconhecido'))::int as n_recusa,
               max(a.payload->>'status') filter (where a.payload->>'classe' = '422_desconhecido') as status_422,
               max(a.payload->>'type')   filter (where a.payload->>'classe' = '422_desconhecido') as type_422,
               max(a.payload->>'corpo')  filter (where a.payload->>'classe' = '422_desconhecido') as corpo_422,
               max(coalesce(a.payload->>'reason', a.payload->>'motivo'))
                 filter (where a.event_type in ('li_engage_failed','li_engage_deferred')) as exemplo,
               (count(*) filter (where a.payload->>'classe' in ('recusou','422_desconhecido')) > 0
                or (count(*) >= 5
                    and count(*) filter (where a.event_type in ('li_engage_failed','li_engage_deferred'))::numeric
                        / count(*) >= 0.30)) as estourou
          from ob_activities a
         where a.created_at > now() - interval '2 hours'
           and a.payload->>'unipile_account_id' is not null
           and (a.event_type in ('li_profile_visited','li_post_liked','li_post_commented')
                or (a.event_type = 'li_engage_failed'   and a.payload->>'noop' is null)
                or (a.event_type = 'li_engage_deferred' and a.payload->>'conta_recusou' = 'true'))
         group by 1, 2
      ) q
     group by q.conta
  ) e
  left join li_senders sn on sn.unipile_account_id = e.conta
  where e.abre
  -- =========================================================================
  -- 16) ENGAJAMENTO DE CAMPANHA - comentario sem reconciliar ha >1h - NOTIFICA
  -- =========================================================================
  -- `uncertain` = o POST saiu e nao se sabe se o comentario foi publicado. A vaga do post fica
  -- QUEIMADA de proposito (RF-27: nunca dois comentarios no mesmo post), entao um uncertain que
  -- nao reconcilia e um post perdido + um comentario possivelmente publico fora da lista do RF-41.
  -- ANCORA: payload.incerto_desde, NUNCA updated_at. O `reconcile_miss` reescreve a linha a cada
  --   busca (soma reconcile_buscas), entao updated_at reinicia o relogio a cada tentativa e o
  --   alerta nunca abriria. O carimbo incerto_desde e preservado pelo escritor (#137).
  -- RECUPERA sozinho: reconciliado vira done ou failed, a linha sai do conjunto e a chave some.
  -- So comentario fica uncertain (#129), entao nao ha risco de visita incerta abrir este alerta.
  union all
  select 'li_comment_uncertain:' || u.conta, 'error', 'Comentario sem confirmacao',
         coalesce(sn.display_name, '?') || ' (' || u.conta || ') · '
         || u.n || ' comentario(s) sem reconciliar · o mais antigo ha ' || u.horas || 'h'
         || ' · a vaga do post segue queimada e o comentario pode estar publico'
         || ' (lista de remocao manual no status da campanha, RF-41)', true
  from (
    select g.unipile_account_id as conta, count(*)::int as n,
           floor(extract(epoch from (now() - min(g.desde))) / 3600)::int as horas
      from (
        select e.unipile_account_id,
               coalesce((e.payload->>'incerto_desde')::timestamptz, e.updated_at) as desde
          from ob_li_engagements e
         where e.action = 'comment' and e.status = 'uncertain'
      ) g
     where g.desde < now() - interval '1 hour'
     group by 1
  ) u
  left join li_senders sn on sn.unipile_account_id = u.conta

  -- =========================================================================
  -- 17) ENGAJAMENTO DE CAMPANHA - leitura das respostas aos comentarios parada - NOTIFICA
  -- =========================================================================
  -- O buraco m7 do review da 6.0: hoje a falha do acompanhamento NAO CHEGA A NINGUEM. O
  -- ob_li_comment_watch devolve {ok:false, motivo:'secret_ausente'} e so faz `raise warning`; o
  -- cron.job_run_details marca `succeeded` do mesmo jeito, e o 502 da acao watch so aparece em
  -- net._http_response. Conferido no banco em 2026-09-21.
  -- VIGIA A CONSEQUENCIA, NAO A CAUSA: a fila que parou cobre segredo sumido, edge fora do ar,
  -- 502, pg_net que nao entrega e cron desagendado de uma vez so, sem tocar a funcao do watch.
  -- QUATRO SINAIS, porque um so nao cobre os dois modos de falha:
  --   a) `vencidas` - checagem devida ha >2h com a janela DA CONTA aberta ha >=2h hoje. Pega o
  --      caso "nada roda" (segredo, cron desligado). A dupla guarda de janela e necessaria: uma
  --      checagem vencida as 2h da manha e normal, e uma janela recem-aberta ainda nao teve
  --      chance. Mesmo idioma da condicao 13.
  --   b) `mudas` - 3+ despachos e ZERO leitura provada. Pega o caso "roda mas nada volta"
  --      (502, edge fora do ar, orcamento de tempo), que o sinal (a) NAO pega: `watch_dispatched`
  --      AVANCA a agenda no disparo (#151), entao a checagem nao fica vencida.
  --   c) `avisos` - resposta detectada, aviso ao Discord pendente ha >1h e nao abandonado. O lead
  --      respondeu e ninguem ficou sabendo (RF-40).
  --   d) `sem_leitura` - agenda encerrada como `sem_leitura_provada` nas ultimas 24h (#151). Tem
  --      janela de 24h porque o carimbo e terminal: sem ela a chave nunca recuperaria.
  -- UMA LINHA POR CHAVE (#89): agrega por conta e concatena os sinais no detail.
  union all
  select 'li_comment_watch:' || w.conta, 'error', 'Leitura das respostas aos comentarios parada',
         coalesce(sn.display_name, '?') || ' (' || w.conta || ')'
         || case when w.vencidas > 0
                 then ' · ' || w.vencidas || ' checagem(ns) vencida(s) ha >2h com a janela da conta aberta'
                 else '' end
         || case when w.mudas > 0
                 then ' · ' || w.mudas || ' comentario(s) com 3+ leituras despachadas e NENHUMA leitura provada'
                 else '' end
         || case when w.avisos > 0
                 then ' · ' || w.avisos || ' aviso(s) de resposta do lead pendente(s) ha >1h'
                 else '' end
         || case when w.sem_leitura > 0
                 then ' · ' || w.sem_leitura || ' agenda(s) encerrada(s) sem leitura provada em 24h'
                 else '' end
         || ' · cron ob_li_comment_watch / edge ob-li-engage acao watch', true
  from (
    select e.unipile_account_id as conta,
           count(*) filter (where e.lead_replied_at is null and e.comment_gone_at is null
                              and e.next_watch_at is not null
                              and e.next_watch_at < now() - interval '2 hours'
                              and j.em_janela and j.horas_abertas >= 2)::int as vencidas,
           count(*) filter (where e.lead_replied_at is null and e.comment_gone_at is null
                              and e.watch_until > now()
                              and coalesce((e.payload->>'watch_despachos')::int, 0) >= 3
                              and coalesce((e.payload->>'watch_leituras_provadas')::int, 0) = 0)::int as mudas,
           count(*) filter (where e.lead_replied_at is not null and e.reply_notified_at is null
                              and not (e.payload ? 'aviso_abandonado')
                              and coalesce((e.payload->>'resposta_detectada_em')::timestamptz, e.lead_replied_at)
                                  < now() - interval '1 hour')::int as avisos,
           count(*) filter (where e.payload->>'watch_encerrado' = 'sem_leitura_provada'
                              and (e.payload->>'watch_encerrado_em')::timestamptz
                                  > now() - interval '24 hours')::int as sem_leitura
      from ob_li_engagements e
      left join lateral (
        select coalesce(public.ob_li_in_window(e.unipile_account_id), false) as em_janela,
               (extract(hour from now() at time zone coalesce(mc.business_tz, 'America/New_York'))
                - coalesce(mc.hour_start, 9))::int as horas_abertas
          from li_senders s
          left join li_market_config mc on mc.market = lower(s.market)
         where s.unipile_account_id = e.unipile_account_id
      ) j on true
     where e.action = 'comment' and e.status = 'done' and e.comment_id is not null
     group by 1
  ) w
  left join li_senders sn on sn.unipile_account_id = w.conta
  where w.vencidas > 0 or w.mudas > 0 or w.avisos > 0 or w.sem_leitura > 0

  -- =========================================================================
  -- 18) ENGAJAMENTO DE CAMPANHA - passo de curtir/comentar sem progresso - NOTIFICA
  -- =========================================================================
  -- Decisao 10 de tasks.md, opcao (a), escolhida pela Karime em 2026-09-21. O buraco M2 do
  -- review da 5.0 (#150): quando o `prepare` devolve no-op (barreira de IA fora do ar, balde de
  -- leitura vazio, conta indisponivel NA LEITURA), NADA e gravado no ledger. A matricula volta a
  -- preparar a cada 2 a 15 min PARA SEMPRE, e nenhum detector ve o giro: a desistencia de 3 dias
  -- uteis (#146) so alcanca linha que ja existe; o campaign_starved exige fila vencida ha 3h e o
  -- tick REAGENDA antes disso; o campaign_stale nao abre com never_dispatched; e o li_engage_error
  -- nao ve no-op, por desenho. Exemplo: a chave do OpenRouter fica sem credito na piloto e a
  -- campanha para em silencio.
  --
  -- ## CORRECAO DO REVIEW DA 8.0 (achado C1). ##
  -- A primeira versao ancorava em "ultimo evento DA MATRICULA, com piso em launched_at", e isso
  -- abria no instante em que a matricula CHEGAVA ao passo. Numa cadencia normal
  -- (convite -> wait 3 dias -> comentar), ao entrar no passo o ultimo evento da matricula e o
  -- convite de 3 dias atras e ainda nao existe linha (o `prepare` e assincrono): as duas portas
  -- passavam e o alerta abria "PARADA ha 72h", com diagnostico afirmativo e ERRADO, para uma
  -- matricula que chegou ha segundos. Mexer no limiar nao resolvia: com um wait de 3 dias a
  -- ancora ja nasce velha. E `ob_enrollments` nao guarda QUANDO a matricula entrou no passo.
  --
  -- A ANCORA CERTA E O RELOGIO DA CAMPANHA, nao o da matricula: a falha que esta condicao
  -- persegue e SISTEMICA (IA fora do ar, balde vazio, conta indisponivel) e para a campanha
  -- INTEIRA. Entao o que se mede e "ha quanto tempo esta campanha nao grava NADA no ledger" -
  -- um relogio que existe, e verdadeiro, e nao depende de saber a hora de entrada no passo.
  -- Uma matricula que chega ao passo numa campanha saudavel nao abre nada, porque a campanha
  -- acabou de gravar (o proprio `prepare` grava ready, skipped ou discarded).
  --
  -- LIMITE CONHECIDO, e deliberado: `l.ultimo is not null` exige que a campanha JA tenha gravado
  -- ao menos uma linha. Campanha que nasce quebrada (IA fora do ar desde o minuto zero) NAO abre
  -- por aqui - fica com o registro vazio, que e o que o resumo de ativacao e o status da 7.0
  -- mostram na hora de ligar. Errar para menos (#85) num canal vermelho vale mais do que abrir
  -- em toda campanha recem-ativada.
  -- So curtida e comentario: a visita reserva e cria a linha no mesmo tick (#144), sem `prepare`.
  -- UMA LINHA POR CHAVE (#89): agrega por campanha, que e onde o operador age (pausar).
  union all
  select 'li_engage_sem_progresso:' || p.campaign_id, 'error', 'Passo de engajamento sem progresso',
         p.campaign_name || ' · a campanha nao grava NADA no registro ha ' || p.horas || 'h'
         || ' · ' || p.matriculas || ' matricula(s) parada(s) em passo de curtir/comentar, com a'
         || ' janela da conta aberta e nenhuma linha no registro'
         || ' · o preparo esta devolvendo no-op (barreira de IA fora do ar, balde de leitura vazio'
         || ' ou conta indisponivel na leitura): a campanha nao anda e nada fica gravado', true
  from (
    select c.id as campaign_id, c.name as campaign_name, count(*)::int as matriculas,
           floor(extract(epoch from (now() - min(l.ultimo))) / 3600)::int as horas
      from ob_campaigns c
      join lateral (
        select max(greatest(g.created_at, coalesce(g.updated_at, g.created_at))) as ultimo
          from ob_li_engagements g
         where g.campaign_id = c.id
      ) l on l.ultimo is not null and l.ultimo < now() - interval '3 hours'
      join ob_enrollments en on en.campaign_id = c.id
                            and en.status in ('active','waiting')
                            and en.assigned_linkedin_account is not null
      join ob_steps st on st.id = en.current_step_id
                      and st.type in ('linkedin_react_post','linkedin_comment_post')
      left join li_senders s on s.unipile_account_id = en.assigned_linkedin_account
      left join li_market_config mc on mc.market = lower(s.market)
     where c.status = 'active'
       and c.li_engagement_steps
       and coalesce(public.ob_li_in_window(en.assigned_linkedin_account), false)
       and (extract(hour from now() at time zone coalesce(mc.business_tz, 'America/New_York'))
            - coalesce(mc.hour_start, 9))::int >= 2
       and not exists (select 1 from ob_li_engagements g
                        where g.enrollment_id = en.id and g.step_id = en.current_step_id)
     group by c.id, c.name
  ) p
  union all
  -- =========================================================================
  -- 20) OPENROUTER - saldo da conta, falha de configuracao da conta/chave/modelo e sonda de saldo parada - NOTIFICA
  --     condicoes em ob_openrouter_alerts() (tarefa 13.0 de prd-alertas-acionaveis, 13.6), que nunca lanca
  select o.alert_key, o.severity, o.title, o.detail, o.notify from public.ob_openrouter_alerts() o
  union all
  -- =========================================================================
  -- 19) COLD CALL - enriquecimento de telefone (pendente 48h, erro 2x, sem execucao) - NOTIFICA
  --     condicoes em ob_cold_call_enrich_alerts(), que nunca lanca (feature /cold-call, tarefa 4.0)
  select a.alert_key, a.severity, a.title, a.detail, a.notify from public.ob_cold_call_enrich_alerts() a;
$function$;

-- comentario vivo (o do cold-call/014; a 5.0 nao mexeu nele), md5 2188d6e8ba96c2b6015ee91469fb676c
comment on function public.ob_engine_alerts() is
  'Detector de saude do motor: 19 condicoes. 1-18 do motor e do engajamento (ver engajamento/033); 19 = cold call, enriquecimento de telefone (union all com ob_cold_call_enrich_alerts(), feature /cold-call, migracao ob_cold_call_014). Reaplicar um arquivo antigo deste detector remove o ramo 19.';

revoke all on function public.ob_engine_alerts() from public, anon, authenticated;
grant execute on function public.ob_engine_alerts() to service_role;
