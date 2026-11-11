-- =============================================================================
-- alertas_05_rollback  |  desfaz a tarefa 5.0 de prd-alertas-acionaveis (alertas_05 + alertas_05b)
--
-- Volta o detector ob_engine_alerts ao corpo e3d4dba64da9901519fe4bf9e8af90ee (19 ramos, o de antes da 5.0) e o
-- ob_alert_motivo a e8b32cf47efdad1c90394c48806daf76, pelo mesmo caminho âncora-aborta da ida: lê o corpo vivo,
-- confere o md5 (aceita o da 05b, 4274e8ef1a53cdb82778795690e891f6, ou o da 05, 640a430e…), troca de volta os trechos
-- novos pelos antigos (embutidos abaixo) e confere o md5 de chegada antes de gravar. Mesmos atributos e grants.
-- As funções ob_motor_* ficam (nada mais as chama). Não mexe em cron, campanha nem estado de alerta.
-- Review B4: a migração do cold-call/014 é uma EMENDA e não traz o corpo inteiro; este arquivo traz os trechos.
-- Testar antes numa transação que termina em raise (ver 5_task.md).
-- =============================================================================
do $rollback$
declare
  c_det_05b constant text := '4274e8ef1a53cdb82778795690e891f6';
  c_det_05  constant text := '640a430e81df940e65617a08a8463735';
  c_det_ant constant text := 'e3d4dba64da9901519fe4bf9e8af90ee';
  c_mot_05  constant text := 'a69594bea67d5766d7a4d68dc4cf62d7';
  c_mot_ant constant text := 'e8b32cf47efdad1c90394c48806daf76';
  v5o  constant text := $v5o$  -- 5) Sender inativo com fila - NOTIFICA
  select 'sender_stuck:' || channel || ':' || coalesce(account,'?'), 'warn', 'Sender inativo com fila',
         channel || ' · ' || sender || ' · ' || coalesce(assigned_live,0) || ' enrollments parados', true
  from ob_sender_health where flag = 'inactive_with_queue'
$v5o$;
  v8o  constant text := $v8o$  -- 8) Campanha ativa sem dispatch ha >26h - NOTIFICA
  select 'campaign_stale:' || campaign_id, 'error', 'Campanha sem envio há >26h', campaign_name, true
  from ob_campaign_health where campaign_status = 'active' and flow_flag = 'stale_gt_26h'
$v8o$;
  v14o constant text := $v14o$  -- =========================================================================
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
    )
$v14o$;
  v5n  constant text := $v5n$  -- 5) Remetente inativo com fila de campanha ATIVA - NOTIFICA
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
$v5n$;
  v8a  constant text := $v8a$  -- 8) Campanha ativa sem envio por UMA JANELA INTEIRA de envio - NOTIFICA
  --    Tarefa 5.0 de prd-alertas-acionaveis (RF-16, RF-17, RF-19). Antes: >26h de relogio sem envio, o que
  --    abria todo sabado e para cadencia que so esperava um prazo ou o `end`. Agora tres portas:
  --    a) campanha 'active';
  --    b) ENVIO PENDENTE (ob_motor_envios_pendentes): matricula viva cujo PROXIMO passo (next_step_id, o que o
  --       ob_tick executa) e de envio (email ou linkedin_*) e vence ate agora + 15 min (com a janela fechada, ate
  --       a proxima abertura + 15 min), fora as esperas legitimas do LinkedIn (aceite do convite e prazo em dias
  --       do passo). Cobre o laco de reagendamento (Auto Lenders: o tick devolve o mesmo passo a cada 3-5 min e
  --       a fila nunca fica vencida), que o "fila vencida" (ramo 14) nao ve. NAO usar overdue_15m aqui
  --       (contexto-e-decisoes.md);
  --    c) relogio = greatest(ultimo envio real, desde o status 'active' em ob_campaign_status_visto, que o
  --       reconcile v2 atualiza antes do detector); abre quando as HORAS DE ENVIO desde ele
  --       (ob_motor_horas_envio: janela da campanha x dias UTC do tick dos canais dela, lookback 7 dias) somam
  --       >= uma janela inteira (end_hour - start_hour). Fim de semana, madrugada e tempo pausado nao contam.
  --    Envio real = o mesmo de ob_campaign_health.last_dispatch_at (ob_activities, nunca o dispatched do tick).
  select 'campaign_stale:' || c.id, 'error', 'Campanha sem envio',
         c.name || ' · ' || floor(h.horas)::int || 'h de janela de envio sem nenhum envio (limite: uma janela, '
           || (c.end_hour - c.start_hour) || 'h) · '
           || case when u.ultimo_envio is not null and u.ultimo_envio >= coalesce(sv.desde, '-infinity'::timestamptz)
                   then 'último envio em ' else 'ativa desde ' end
           || to_char(coalesce(greatest(u.ultimo_envio, sv.desde), c.created_at) at time zone 'UTC', 'DD/MM HH24:MI')
           || ' UTC · ' || p.pendentes || ' pessoa(s) com envio pendente', true
  from ob_campaigns c
  left join ob_campaign_status_visto sv on sv.campaign_id = c.id and sv.status = 'active'
  join lateral (select public.ob_motor_envios_pendentes(c.id) as pendentes) p on p.pendentes > 0
  cross join lateral (
    select max(a.created_at) as ultimo_envio
      from ob_activities a
     where a.campaign_id = c.id
       and a.event_type in ('li_invite_sent', 'li_message_sent', 'email_sent',
                            'li_profile_visited', 'li_post_liked', 'li_post_commented')
  ) u
  cross join lateral (
    select public.ob_motor_horas_envio(c.id, coalesce(greatest(u.ultimo_envio, sv.desde), c.created_at), now()) as horas
  ) h
  where c.status = 'active'
    and c.end_hour > c.start_hour
    and h.horas >= (c.end_hour - c.start_hour)
$v8a$;
  v14a constant text := $v14a$  -- =========================================================================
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
  --      ob_campaign_status_visto). Horas de envio = ob_motor_horas_envio (janela x dias UTC do tick). Acaba
  --      com: abrir as 10:00 quando a janela abre (Partner Network), abrir sabado/domingo nas campanhas de 7
  --      dias (o tick e 1-5 em UTC) e abrir no minuto da reativacao (TP email, 15/10).
  -- RETENCAO (RF-18): chave JA aberta nesta fonte (ob_alert_state, source 'engine'), campanha 'active', nenhum
  --   envio real depois de opened_at e a regra NAO avaliavel agora -> o ramo continua emitindo a chave. Sem
  --   isso ela "recuperava" quando a janela fechava. Quando a regra volta a ser avaliavel (3 horas de envio na
  --   janela seguinte), ela decide: segue aberta, ou fecha com o motivo de ob_alert_motivo. Unica dependencia
  --   do detector no estado, de proposito (techspec, Principais decisoes). Chave UNICA por campanha.
  union all
  select 'campaign_starved:' || ch.campaign_id,
         'error',
         'Campanha parada (fila vencida, sem envio)',
         ch.campaign_name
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
                else 0 end as horas_paradas
      from (
        select w.inicio_hoje, w.agora,
               case when w.agora > 0 then public.ob_motor_horas_envio(c.id, w.inicio_hoje, now()) else 0 end as hoje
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
          and coalesce(ch.last_dispatch_at, 'epoch'::timestamptz) <= ast.opened_at
          and not j.avaliavel)
    )
$v14a$;
  v8b  constant text := $v8b$  -- 8) Campanha ativa sem envio por UMA JANELA de envio, POR TIPO de envio pendente - NOTIFICA
  --    Tarefa 5.0 de prd-alertas-acionaveis (RF-16, RF-17, RF-19), com o ajuste A1 do review (06/11):
  --    a) campanha 'active';
  --    b) para cada TIPO com envio pendente (ob_motor_pendentes_por_tipo: e-mail, convite, mensagem/inmail,
  --       visita, curtida, comentario; fora as esperas legitimas do ob_tick), o relogio e o ultimo envio DAQUELE
  --       tipo (eventos de ob_motor_tipos_envio em ob_activities), com piso no desde do status 'active'
  --       (ob_campaign_status_visto, que o reconcile v2 atualiza antes do detector);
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
                        || case when x.ultimo is not null and x.ultimo >= coalesce(sv.desde, '-infinity'::timestamptz)
                                then 'último em ' else 'ativa desde ' end
                        || to_char(x.relogio at time zone 'UTC', 'DD/MM HH24:MI') || ' UTC)',
                      '; ' order by x.ordem) as parados
      from (
        select tp.rotulo, tp.ordem, p.n, u.ultimo, r.relogio, h.horas,
               public.ob_motor_limite_sem_envio(h.janela) as limite
          from public.ob_motor_pendentes_por_tipo(c.id) p
          join public.ob_motor_tipos_envio() tp on tp.familia = p.familia
          cross join lateral (
            select max(a.created_at) as ultimo
              from ob_activities a
             where a.campaign_id = c.id
               and a.event_type = any (tp.eventos)
          ) u
          cross join lateral (select coalesce(greatest(u.ultimo, sv.desde), c.created_at) as relogio) r
          cross join lateral public.ob_motor_horas_envio_canal(c.id, tp.canal, r.relogio, now()) h
      ) x
     where x.horas >= x.limite
  ) t on t.parados is not null
  where c.status = 'active'
$v8b$;
  v14b constant text := $v14b$  -- =========================================================================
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
$v14b$;
  m5d  constant text := $m5d$        elsif not exists (
                select 1
                  from ob_enrollments e
                  join ob_steps s on s.id = e.next_step_id
                 where e.campaign_id = v_cid
                   and e.status in ('active', 'waiting')
                   and (s.type = 'email' or s.type like 'linkedin\_%')) then
          classe := 'encerrado';
          motivo := 'Sem envio pendente: quem segue na campanha só aguarda um prazo ou o fim da cadência.';$m5d$;
  m5p  constant text := $m5p$        elsif public.ob_motor_envios_pendentes(v_cid) = 0 then
          -- tarefa 5.0: a mesma pendência do ramo 8 (passo de envio vencendo até agora + 15 min, ou até a
          -- próxima abertura da janela, fora as esperas de aceite e de prazo do LinkedIn)
          classe := 'encerrado';
          motivo := 'Sem envio pendente: quem segue na campanha só aguarda um prazo, um aceite ou o fim da cadência.';$m5p$;
  mbd  constant text := $mbd$      elsif exists (
              select 1
                from ob_activities a
               where a.campaign_id = v_cid
                 and a.event_type in ('email_sent', 'li_invite_sent', 'li_message_sent',
                                      'li_profile_visited', 'li_post_liked', 'li_post_commented')
                 and a.created_at > p_opened_at) then
        classe := 'resolvido';
        motivo := 'A campanha voltou a enviar.';$mbd$;
  mbp  constant text := $mbp$      elsif public.ob_motor_envio_parado_voltou(p_alert_key, v_cid, p_opened_at) then
        -- tarefa 5.0, review A1: 🟢 só com envio do TIPO que estava parado (lido do detalhe do aviso, "envio
        -- parado: convites …"). Envio de outro tipo não prova nada: em 06/11 o laço de convites da Talent Pool US
        -- (offer) fechou 🟢 com uma mensagem de convite antigo aceito.
        classe := 'resolvido';
        motivo := 'A campanha voltou a enviar o que estava parado.';$mbp$;
  v_src text; v_novo text; v_def text; v_attr text;
  v_msrc text; v_mnovo text; v_mdef text; v_mattr text;
begin
  -- detector
  select p.prosrc, format('%s|%s|%s|%s|%s', p.prosecdef, p.provolatile, p.proconfig, p.proowner::regrole, p.proacl)
    into v_src, v_attr from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure;
  if md5(v_src) not in (c_det_05b, c_det_05) then
    raise exception 'rollback: ob_engine_alerts com md5 % (esperado 05b % ou 05 %): abortado', md5(v_src), c_det_05b, c_det_05;
  end if;
  v_novo := v_src;
  if md5(v_novo) = c_det_05b then
    v_novo := replace(replace(v_novo, v14b, v14a), v8b, v8a);
  end if;
  if md5(v_novo) <> c_det_05 then
    raise exception 'rollback: a volta da 05b não deu 640a430e (deu %): abortado', md5(v_novo);
  end if;
  v_novo := replace(replace(replace(v_novo, v14a, v14o), v8a, v8o), v5n, v5o);
  if md5(v_novo) <> c_det_ant then
    raise exception 'rollback: a volta da 05 não deu e3d4dba6 (deu %): abortado', md5(v_novo);
  end if;
  -- motivo
  select p.prosrc, format('%s|%s|%s|%s|%s', p.prosecdef, p.provolatile, p.proconfig, p.proowner::regrole, p.proacl)
    into v_msrc, v_mattr from pg_proc p where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure;
  v_mnovo := v_msrc;
  if md5(v_mnovo) <> c_mot_05 then
    v_mnovo := replace(v_mnovo, mbp, mbd);
  end if;
  if md5(v_mnovo) <> c_mot_05 then
    raise exception 'rollback: ob_alert_motivo com md5 % não volta a a69594be: abortado', md5(v_msrc);
  end if;
  v_mnovo := replace(v_mnovo, m5p, m5d);
  if md5(v_mnovo) <> c_mot_ant then
    raise exception 'rollback: a volta do motivo não deu e8b32cf4 (deu %): abortado', md5(v_mnovo);
  end if;
  -- grava os dois e confere
  v_def := pg_get_functiondef('public.ob_engine_alerts()'::regprocedure);
  execute replace(v_def, v_src, v_novo);
  v_mdef := pg_get_functiondef('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure);
  execute replace(v_mdef, v_msrc, v_mnovo);
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_engine_alerts()'::regprocedure) <> c_det_ant
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure) <> c_mot_ant
     or (select format('%s|%s|%s|%s|%s', p.prosecdef, p.provolatile, p.proconfig, p.proowner::regrole, p.proacl)
           from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure) <> v_attr
     or (select format('%s|%s|%s|%s|%s', p.prosecdef, p.provolatile, p.proconfig, p.proowner::regrole, p.proacl)
           from pg_proc p where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure) <> v_mattr then
    raise exception 'rollback: corpo ou atributos gravados não conferem';
  end if;
end;
$rollback$;
