-- =============================================================================
-- 032_ob_engine_alerts_li_engage.sql  |  Tarefa 8.0 (prd-comentarios-linkedin)
--   ob_engine_alerts(): 14 -> 18 condicoes. As QUATRO novas cobrem os passos de
--   engajamento da cadencia (visitar / curtir / comentar):
--     15) li_engage_error:<conta>        - taxa de falha em 2h, + 4xx de type novo na 1a
--     16) li_comment_uncertain:<conta>   - comentario sem reconciliar ha >1h
--     17) li_comment_watch:<conta>       - leitura das respostas parada (m7 do review da 6.0)
--     18) li_engage_sem_progresso:<camp> - preparo que nao progride (decisao 10a, Karime)
--
-- ██ PATCH ANCORA-ABORTA, NAO ARQUIVO REAPLICAVEL. ██
--    O detector e UMA funcao sql de um `union all` so: nao da para acrescentar uma
--    condicao sem reescrever o corpo inteiro. Em vez de REDIGITAR as 14 anteriores
--    (e arriscar mudar uma virgula), esta migration LE O CORPO VIVO, confere o md5,
--    recorta o `;` terminador e ANEXA os ramos novos. Se o corpo vivo nao for o que
--    foi conferido em 2026-09-21, ela ABORTA sem mudar nada (#84, #111).
--    => As condicoes 1-14 ficam byte-a-byte iguais POR CONSTRUCAO, nao por promessa.
--
--    md5 do corpo ANTES  (14 condicoes, aplicado em 2026-09-14): b1671827d4046428c8588eaa578e4942
--    md5 do corpo DEPOIS (18 condicoes):                          b8a9f22c2f0b68f345e471a0580bfe4f
--    PROVA REVERSA: recortando os 4 ramos novos e devolvendo o `;`, volta o md5 de
--    antes (assercao 04 da suite 032, calculada a partir do corpo vivo).
--
-- O ESPELHO VIVO passa a ser ../motor/ob_engine_alerts_campanha_parada.sql, com as 18.
--
-- COMO O ALERTA CHEGA AO DISCORD: nada novo. cron jobid 38 (`ob_engine_alert`, */15)
--    -> edge `ob-engine-alert` -> `ob_engine_alert_reconcile()`, que faz o diff
--    "caiu->voltou" contra ob_alert_state/ob_alert_log. As 4 chaves novas herdam o
--    dedup DE GRACA. SEM cron, edge ou segredo novos.
--    ⚠️ Cada chave aparece no MAXIMO uma vez: ob_alert_state tem PK em alert_key e o
--    insert do reconcile nao tem `on conflict` - duas linhas derrubam o ciclo INTEIRO
--    do motor, nao so a condicao nova (#89). Por isso as quatro AGREGAM.
--
-- Testes: 032_ob_engine_alerts_li_engage.test.sql (banco, transacao que aborta).
-- Reusa sem alterar: ob_activities, ob_li_engagements, li_senders, li_market_config,
--    ob_campaigns, ob_enrollments, ob_steps, ob_li_in_window, ob_alert_reconcile,
--    ob_alert_state, ob_alert_log, cron jobid 38, edge ob-engine-alert.
-- =============================================================================

do $patch$
declare
  c_md5_antes  constant text := 'b1671827d4046428c8588eaa578e4942';
  c_md5_depois constant text := 'b8a9f22c2f0b68f345e471a0580bfe4f';
  c_fim        constant text := '    );' || chr(10);
  v_src  text;
  v_novo text;
begin
  select p.prosrc into v_src
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'ob_engine_alerts';

  if v_src is null then
    raise exception 'ABORTA: public.ob_engine_alerts() nao existe.' using errcode = '22023';
  end if;

  if md5(v_src) <> c_md5_antes then
    raise exception
      'ABORTA: o corpo vivo nao e o conferido em 2026-09-21 (md5 % <> %). Outra frente '
      'mexeu no detector. Releia o corpo de hoje e refaca o patch a partir dele (#84, #111).',
      md5(v_src), c_md5_antes using errcode = '22023';
  end if;

  if right(v_src, length(c_fim)) <> c_fim then
    raise exception 'ABORTA: o corpo vivo nao termina no `);` esperado.' using errcode = '22023';
  end if;

  if (length(v_src) - length(replace(v_src, 'union all', ''))) / length('union all') <> 13 then
    raise exception 'ABORTA: o corpo vivo nao tem 13 `union all` (14 ramos).' using errcode = '22023';
  end if;

  -- o `;` terminador sai do fim do ramo 14 e vai para o fim do ramo 18
  v_novo := left(v_src, length(v_src) - length(c_fim)) || '    )' || chr(10) || $novos$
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
  --     Sem ele o alerta ficaria CEGO justamente para o limite: `requeue` nao gera
  --     li_engage_failed, e limite e o caso para o qual este alerta existe (#87, #137).
  --     conta_recusou e false so na classe 'indisponivel' - conta caida ja tem o alerta 4/11,
  --     e abrir os dois seria dois vermelhos para um fato (#93).
  -- EXCECAO DA DECISAO 5: um 4xx de `type` desconhecido abre na PRIMEIRA ocorrencia, sem os
  --   limiares de 5 tentativas e 30%, com status, type e corpo truncado - e o unico jeito de
  --   alguem enxergar um type novo e transforma-lo em contrato. O rotulo da classe continua
  --   '422_desconhecido' por compatibilidade; o status REAL vai no embed (#135).
  -- UMA LINHA POR CHAVE (#89): agrega por conta, e li_senders tem unico em unipile_account_id.
  union all
  select 'li_engage_error:' || e.conta, 'error', 'Passos de engajamento com falhas',
         coalesce(sn.display_name, '?') || ' (' || e.conta || ') · '
         || e.falhas || ' falha(s) em ' || e.tentativas || ' tentativa(s) nas ultimas 2h ('
         || round(100.0 * e.falhas / e.tentativas) || '%)'
         || case when e.n_422 > 0
                 then ' · RESPOSTA NOVA DA UNIPILE, abre na 1a ocorrencia (' || e.n_422 || 'x): status '
                      || coalesce(e.status_422, '?') || ' · type ' || coalesce(e.type_422, '(sem type)')
                      || ' · corpo: ' || coalesce(left(e.corpo_422, 120), '(vazio)')
                 else '' end
         || coalesce(' · ex: ' || left(e.exemplo, 120), ''), true
  from (
    select a.payload->>'unipile_account_id' as conta,
           count(*) filter (where a.event_type in ('li_engage_failed','li_engage_deferred'))::int as falhas,
           count(*)::int as tentativas,
           count(*) filter (where a.payload->>'classe' = '422_desconhecido')::int as n_422,
           max(a.payload->>'status') filter (where a.payload->>'classe' = '422_desconhecido') as status_422,
           max(a.payload->>'type')   filter (where a.payload->>'classe' = '422_desconhecido') as type_422,
           max(a.payload->>'corpo')  filter (where a.payload->>'classe' = '422_desconhecido') as corpo_422,
           max(coalesce(a.payload->>'reason', a.payload->>'motivo'))
             filter (where a.event_type in ('li_engage_failed','li_engage_deferred')) as exemplo
      from ob_activities a
     where a.created_at > now() - interval '2 hours'
       and a.payload->>'unipile_account_id' is not null
       and (a.event_type in ('li_profile_visited','li_post_liked','li_post_commented')
            or (a.event_type = 'li_engage_failed'   and a.payload->>'noop' is null)
            or (a.event_type = 'li_engage_deferred' and a.payload->>'conta_recusou' = 'true'))
     group by 1
  ) e
  left join li_senders sn on sn.unipile_account_id = e.conta
  where (e.tentativas >= 5 and e.falhas::numeric / e.tentativas >= 0.30)
     or e.n_422 > 0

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
  -- preparar a cada 2 a 15 min PARA SEMPRE:
  --   * a desistencia de 3 dias uteis (#146) so alcanca linha que ja existe, e curtida e
  --     comentario comecam SEM linha;
  --   * o campaign_starved (condicao 14) exige fila vencida ha 3h, e o tick REAGENDA a matricula
  --     antes disso - por isso esta condicao NAO olha next_run_at (#150);
  --   * o campaign_stale nao abre, porque a 028 fez a visita concluida alimentar last_dispatch_at;
  --   * e o li_engage_error (condicao 15) nao ve no-op, por desenho.
  -- Exemplo real que isso cobre: a chave do OpenRouter fica sem credito na piloto e a campanha
  -- para em silencio.
  -- ANCORA DE "PARADO": o ultimo evento REAL da matricula em ob_activities, com piso em
  --   launched_at (nao enrolled_at: campanha montada pausada semanas antes e ativada agora nao
  --   pode abrir alerta no primeiro minuto). Nada de next_run_at, que o tick renova.
  -- A PROVA DE QUE E ESTE O BURACO: `not exists` no ledger. Se existe linha, o caminho normal
  --   (desistencia, vaga, failed) ja cuida; o que nao tem dono e a matricula SEM NENHUMA linha.
  -- So curtida e comentario: a visita reserva e cria a linha no mesmo tick (#144, linha 9), entao
  --   nao passa por `prepare` e nao tem este buraco.
  -- UMA LINHA POR CHAVE (#89): agrega por campanha, que e onde o operador age (pausar).
  union all
  select 'li_engage_sem_progresso:' || p.campaign_id, 'error', 'Passo de engajamento sem progresso',
         p.campaign_name || ' · ' || p.matriculas
         || ' matricula(s) paradas em passo de curtir/comentar SEM NENHUM registro, com a janela'
         || ' da conta aberta · a mais antiga ha ' || p.horas || 'h'
         || ' · o preparo esta devolvendo no-op (barreira de IA fora do ar, balde de leitura vazio'
         || ' ou conta indisponivel na leitura): a campanha nao anda e nada fica gravado', true
  from (
    select c.id as campaign_id, c.name as campaign_name, count(*)::int as matriculas,
           floor(extract(epoch from (now() - min(x.parado_desde))) / 3600)::int as horas
      from ob_campaigns c
      join ob_enrollments en on en.campaign_id = c.id
                            and en.status in ('active','waiting')
                            and en.assigned_linkedin_account is not null
      join ob_steps st on st.id = en.current_step_id
                      and st.type in ('linkedin_react_post','linkedin_comment_post')
      left join li_senders s on s.unipile_account_id = en.assigned_linkedin_account
      left join li_market_config mc on mc.market = lower(s.market)
      cross join lateral (
        select greatest(coalesce(en.launched_at, en.enrolled_at),
                        coalesce((select max(a.created_at) from ob_activities a
                                   where a.enrollment_id = en.id),
                                 coalesce(en.launched_at, en.enrolled_at))) as parado_desde
      ) x
     where c.status = 'active'
       and c.li_engagement_steps
       and coalesce(public.ob_li_in_window(en.assigned_linkedin_account), false)
       and (extract(hour from now() at time zone coalesce(mc.business_tz, 'America/New_York'))
            - coalesce(mc.hour_start, 9))::int >= 2
       and x.parado_desde < now() - interval '3 hours'
       and not exists (select 1 from ob_li_engagements g
                        where g.enrollment_id = en.id and g.step_id = en.current_step_id)
     group by c.id, c.name
  ) p$novos$ || ';' || chr(10);

  if md5(v_novo) <> c_md5_depois then
    raise exception
      'ABORTA: o corpo novo deu md5 % (esperado %). O texto dos ramos novos mudou desde a '
      'conferencia - refaca o md5 antes de aplicar.', md5(v_novo), c_md5_depois
      using errcode = '22023';
  end if;

  execute 'create or replace function public.ob_engine_alerts()'
       || ' returns table(alert_key text, severity text, title text, detail text, notify boolean)'
       || ' language sql security definer set search_path to ''public'' as $f$' || v_novo || '$f$';

  raise notice 'ob_engine_alerts(): 14 -> 18 condicoes. corpo % -> %', c_md5_antes, md5(v_novo);
end
$patch$;

comment on function public.ob_engine_alerts() is
  'Detector de saude do motor ob_*: conjunto de problemas AGORA (0 linhas = saudavel), '
  'lido pelo ob_alert_reconcile(''engine'') a cada 15 min (cron jobid 38). 18 condicoes: '
  '10 do motor (envio/bounce/conta/webhook/campanha_stale>26h/resend/batch), 3 da rotina de '
  'engajamento v1 (eng_account_down/eng_error/eng_stale), campaign_starved (campanha ativa e '
  'parada dentro da janela) e 4 dos passos de engajamento da CADENCIA: li_engage_error '
  '(>=30% de falha com >=5 tentativas em 2h, no-op fora, adiamento por "conta recusou" dentro, '
  'e 4xx de type desconhecido abrindo na 1a ocorrencia), li_comment_uncertain (comentario sem '
  'reconciliar ha >1h, ancorado em payload.incerto_desde), li_comment_watch (leitura das '
  'respostas parada: checagem vencida em janela aberta, despachos sem leitura provada, aviso '
  'pendente ha >1h, agenda encerrada sem leitura provada) e li_engage_sem_progresso (matricula '
  'em passo de curtir/comentar sem NENHUMA linha no ledger ha >3h, com a janela da conta '
  'aberta). Cada alert_key aparece no MAXIMO uma vez: ob_alert_state tem PK em alert_key e o '
  'insert do reconcile nao tem on conflict.';

revoke all on function public.ob_engine_alerts() from public, anon, authenticated;
grant execute on function public.ob_engine_alerts() to service_role;
