-- =============================================================================
-- alertas_13_ramo8_pendente_desde  |  APLICADA em 17/11/2026 18:47 UTC - ramo 8 (campaign_stale, "Campanha sem envio")
--   Migracao 20261117184737. md5(statements[1]) = 9bee654dfe417ac3d16352ce8200b54b (15.436 bytes) = a linha
--   "-- alertas_13_ramo8_pendente_desde (motor/alertas_13_ramo8_pendente_desde.sql, blocos 1 e 2; cabecalho no arquivo)"
--   + este arquivo a partir da linha do bloco 1 ("-- 1) Pendentes por tipo, com desde ..."), sem a quebra de linha final.
--   Depois: ob_engine_alerts 85efb7fe -> 95932fce92c9a1451dd9ed998cc3263b (40.197 caracteres; espelho
--   motor/ob_engine_alerts_campanha_parada.sql atualizado e conferido), ob_motor_pendentes_por_tipo_desde
--   3a683d9fc23724dcfe116e8a1ab9b3de (acl postgres + service_role). Paridade com ob_motor_pendentes_por_tipo depois
--   de aplicar: 0 diferencas; detector sem nenhuma linha as 18:47. A 1a tentativa abortou na guarda das pecas (o
--   ramo 8 perde o 
 final no split por union all) e nao gravou nada; a guarda foi corrigida (|| chr(10)).
--   ⚠️ cold-call/023_...test.sql fixa ob_engine_alerts em 85efb7fe e passa a falhar por construcao; o
--   cold-call/014_rollback_ob_engine_alerts.sql confere md5 e aborta (o ramo 19 segue intacto).
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). Achado de 17/11/2026: o aviso das 17:30 UTC de
-- "Networking BR nos EUA - Rodrigo - Set/26" ("mensagens (1 pendente(s), 50h de janela de envio sem enviar,
-- limite 11h, ultimo em 09/10 14:32 UTC)") era falso. A mensagem tinha ficado pendente as 17:25:57 (aceite do
-- convite) e saiu as 17:31:02; o aviso fechou 🟢 as 17:45. Na vespera (16/11 23:15) o mesmo para convites:
-- 200 leads carregados as 23:14:34 numa campanha 'active' desde 11/09, aviso aberto 1 minuto depois.
--
-- CAUSA. O relogio do ramo 8 e greatest(ultimo envio DAQUELE tipo, desde do status 'active'). Ele nunca olha
-- QUANDO o envio pendente passou a estar pendente. Numa campanha que fica semanas sem nada a enviar de um tipo
-- (sem pausa: o status nao muda, entao o piso do ob_campaign_status_visto nao anda), o primeiro item que vence
-- ja nasce "parado ha N horas".
--
-- CORRECAO. Terceiro piso no relogio: desde quando o item pendente MAIS ANTIGO daquele tipo esta pendente
-- (ob_motor_pendentes_por_tipo_desde). "Pendente desde", por matricula, e o maior entre:
--   a) enrolled_at;
--   b) o ultimo AVANCO da matricula em ob_activities: enrollment_started, step_skipped, enrollment_sender_reassigned,
--      qualquer envio real (eventos de ob_motor_tipos_envio) e wait_started - este pelo payload.resumes_at (o fim da
--      espera), nao pelo created_at. FORA de proposito enrollment_retry, enrollment_error, li_engage_deferred e
--      qualquer outro evento de reagendamento: e o laco de reagendamento (Auto Lenders) que este ramo existe para
--      pegar, e ele nao pode zerar o relogio;
--   c) linkedin_message: connection_accepted_at (o gate de aceite do ob_tick);
--   d) linkedin_message/inmail com content.days > 0 fora do 1o grau: a meia-noite (fuso do mercado) do dia em que o
--      prazo vence - a mesma conta do filtro de ob_motor_pendentes_por_tipo.
-- O piso do tipo e o MENOR desses entre os pendentes (o mais antigo manda: fila travada continua envelhecendo) e
-- nunca passa de now() - com a janela fechada, ob_motor_pendente_ate conta como pendente o e-mail que so vence na
-- proxima abertura; o piso no futuro vira now() e as horas de envio dao 0.
--
-- MEDICAO (as 10 aberturas de "Campanha sem envio" de 06/11 a 17/11, reconstruidas pelas matriculas que enviaram
-- o tipo entre a abertura e o 🟢):
--   9 das 10 caem - o item pendente mais antigo tinha ficado pendente MINUTOS antes da abertura, ou so venceria
--   depois dela:
--     09/11 11:45 Credit OS (e-mails)            pendente desde 11:42, ultimo 30/10, aberto 30 min
--     09/11 23:00 TP E-mail Giovanna (e-mails)   espera acabava 10/11 14:00 (contado com a janela fechada), 915 min
--     10/11 06:15 Talent Pool US (email)         espera acabou 06:00, janela fechada ate 14h, 480 min
--     11/11 11:15 CTOs em Transicao (e-mails)    espera acabou 11:00, ultimo 20/10, 120 min
--     11/11 17:00 Talent Pool US (offer) (msgs)  aceite 16:57, 15 min
--     12/11 06:15 Talent Pool US (email)         espera acabou 06:00, 480 min
--     14/11 00:00 CTOs em Transicao (e-mails)    esperas acabavam seg 16/11 13:00 (fim de semana inteiro), 3675 min
--     16/11 23:15 Networking Rodrigo (convites)  carga 23:14, 15 min
--     17/11 17:30 Networking Rodrigo (mensagens) aceite 17:25, 15 min
--   1 sem reconstrucao: 06/11 20:30 Talent Pool US (offer) (convites, 92 pendentes, fechou ⚪ "sem envio pendente"
--   depois de 6.900 min). Nenhuma dessas matriculas chegou a enviar convite e o loader da Talent Pool rotaciona
--   matriculas, entao nao da para reconstruir o "pendente desde" delas naquele instante. ⚠️ E o unico caso
--   que pode ter sido real: conferir com a Karime antes de aplicar.
--
-- CUSTO: a leitura nova (ultimo avanco por matricula pendente, indice idx_ob_activities_enrollment) levou ~0,25 s
--   para todas as campanhas ativas em 17/11; o detector inteiro ~1,7 s. Controle positivo: FDE-US-A (102 e-mails
--   pendentes, o mais antigo desde 02/11, carga grande paceada) daria 45 h de janela pelo piso novo - o piso so
--   manda quando o ultimo envio e mais velho que ele, entao parada de verdade continua abrindo.
--
-- RISCO ACEITO. Se o item travado mais antigo sair da fila (expira, responde) e so restarem itens novos, o relogio
--   recomeca dos novos: o aviso atrasa no maximo um limite (janela + 1 h). Antes ele abria com o relogio velho.
--
-- O QUE MUDA NO BANCO (quando aplicado):
--   1) funcao NOVA public.ob_motor_pendentes_por_tipo_desde(uuid) -> (familia, n, desde). O filtro de pendente e
--      COPIA de ob_motor_pendentes_por_tipo (md5 c93e3894...): em 17/11 18:20 UTC, n igual nas duas para todas as
--      campanhas (19 linhas, 0 diferencas - alertas_13_ramo8_pendente_desde.reproducao.sql, bloco A; rodar de novo
--      antes de aplicar e depois de qualquer mudanca em ob_motor_pendentes_por_tipo). ob_motor_pendentes_por_tipo NAO muda (o ramo 14, ob_motor_envios_pendentes e o ob_alert_motivo
--      continuam nela).
--   2) ob_engine_alerts: so o trecho do ramo 8 (md5 f4a602a7..., 2.990 caracteres, o $r8b$ da alertas_05b) e
--      trocado pelo $r8c$ abaixo. Patch ancora-aborta: corpo vivo 85efb7fe..., trecho 1 vez, prova reversa, as
--      outras 16 pecas com o md5 de antes, atributos e grants iguais. O texto do aviso ganha um terceiro rotulo,
--      "pendente desde DD/MM HH:MI UTC", quando e esse piso que manda (o ob_alert_motivo nao le o parenteses).
-- ROLLBACK: o mesmo bloco 2 com $r8c$ e $r8b$ trocados e c_md5_antes = o md5 novo; a funcao nova pode ficar.
-- =============================================================================

-- 1) Pendentes por tipo, com desde quando o mais antigo esta pendente --------------------------------------
create or replace function public.ob_motor_pendentes_por_tipo_desde(p_campaign_id uuid)
 returns table(familia text, n integer, desde timestamp with time zone)
 language sql
 stable
 set search_path to 'public'
as $function$
  -- MESMO filtro de ob_motor_pendentes_por_tipo (md5 c93e3894...; n igual, ver alertas_13 .reproducao), mais "desde": o menor
  -- "pendente desde" entre os pendentes do tipo, limitado a now(). Pendente desde (por matricula) = o maior entre
  -- enrolled_at, o ultimo AVANCO em ob_activities (inicio, passo pulado, troca de remetente, envio real, fim de
  -- espera por payload.resumes_at), o aceite (mensagem) e a meia-noite do prazo em dias (mensagem/inmail).
  -- Reagendamento (enrollment_retry, li_engage_deferred, ...) NAO e avanco: nao zera o relogio do ramo 8.
  with lim as (
    select public.ob_motor_pendente_ate(p_campaign_id) as email,
           now() + interval '50 minutes'                as linkedin
  )
  select tp.familia, count(*)::integer,
         least(min(greatest(
           e.enrolled_at,
           av.ultimo_avanco,
           case when st.type = 'linkedin_message' then lo.connection_accepted_at end,
           case when st.type in ('linkedin_message', 'linkedin_inmail')
                 and (case when st.content ->> 'days' ~ '^[0-9]+$' then (st.content ->> 'days')::integer else 0 end) > 0
                 and not (   upper(coalesce(lo.network_distance, '')) like 'FIRST%'
                          or upper(coalesce(lo.network_distance, '')) = 'DISTANCE_1')
                then (((case when st.type = 'linkedin_message'
                             then coalesce(lo.connection_accepted_at, lo.connection_sent_at, lo.created_at, now())
                             else coalesce(lo.created_at, now()) end
                        at time zone coalesce(mc.business_tz, 'America/New_York'))::date
                       + (case when st.content ->> 'days' ~ '^[0-9]+$' then (st.content ->> 'days')::integer else 0 end))
                      ::timestamp at time zone coalesce(mc.business_tz, 'America/New_York'))
           end
         )), now()) as desde
    from lim
    join ob_enrollments e on e.campaign_id = p_campaign_id
                         and e.status in ('active', 'waiting')
                         and e.next_run_at <= greatest(lim.email, lim.linkedin)
    join ob_steps st on st.id = e.next_step_id
    join public.ob_motor_tipos_envio() tp
      on tp.familia = case st.type when 'linkedin_inmail' then 'linkedin_message' else st.type end
    left join lateral (
      select lo.connection_sent_at, lo.connection_accepted_at, lo.created_at, lo.network_distance
        from li_outbox lo
       where lo.id = e.active_li_outbox_id or lo.ob_enrollment_id = e.id
       order by (lo.id = e.active_li_outbox_id) desc nulls last
       limit 1
    ) lo on tp.canal = 'linkedin'
    left join li_senders s on s.unipile_account_id = e.assigned_linkedin_account
    left join li_market_config mc on mc.market = lower(s.market)
    left join lateral (
      select max(case when a.event_type = 'wait_started'
                       and a.payload ->> 'resumes_at' ~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}'
                      then (a.payload ->> 'resumes_at')::timestamptz
                      else a.created_at end) as ultimo_avanco
        from ob_activities a
       where a.enrollment_id = e.id
         and (   a.event_type in ('enrollment_started', 'wait_started', 'step_skipped', 'enrollment_sender_reassigned')
              or a.event_type in (select unnest(t.eventos) from public.ob_motor_tipos_envio() t))
    ) av on true
   where e.next_run_at <= case when tp.canal = 'email' then lim.email else lim.linkedin end
     and not coalesce(
           (st.type = 'linkedin_message' and lo.connection_sent_at is not null and lo.connection_accepted_at is null)
        or (    st.type in ('linkedin_message', 'linkedin_inmail')
            and (case when st.content ->> 'days' ~ '^[0-9]+$' then (st.content ->> 'days')::integer else 0 end) > 0
            and not (   upper(coalesce(lo.network_distance, '')) like 'FIRST%'
                     or upper(coalesce(lo.network_distance, '')) = 'DISTANCE_1')
            and ((case when st.type = 'linkedin_message'
                       then coalesce(lo.connection_accepted_at, lo.connection_sent_at, lo.created_at, now())
                       else coalesce(lo.created_at, now()) end
                  at time zone coalesce(mc.business_tz, 'America/New_York'))::date
                 + (case when st.content ->> 'days' ~ '^[0-9]+$' then (st.content ->> 'days')::integer else 0 end))
                > (now() at time zone coalesce(mc.business_tz, 'America/New_York'))::date),
           false)
   group by tp.familia
$function$;

revoke all on function public.ob_motor_pendentes_por_tipo_desde(uuid) from public, anon, authenticated;
grant execute on function public.ob_motor_pendentes_por_tipo_desde(uuid) to service_role;

-- 2) Ramo 8 com o terceiro piso -------------------------------------------------------------------------------
do $ramo8$
declare
  c_md5_antes constant text := '85efb7fe788471b59bcbeeb408e77154';
  c_md5_r8b   constant text := 'f4a602a7389a59f5b1b14b16ece1945f';
  c_r8b constant text := $r8b$  -- 8) Campanha ativa sem envio por UMA JANELA de envio, POR TIPO de envio pendente - NOTIFICA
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
$r8b$;
  c_r8c constant text := $r8c$  -- 8) Campanha ativa sem envio por UMA JANELA de envio, POR TIPO de envio pendente - NOTIFICA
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
$r8c$;
  c_sig  constant regprocedure := 'public.ob_engine_alerts()'::regprocedure;
  v_src  text;
  v_novo text;
  v_def  text;
  v_attr text;
  v_attr_depois text;
  v_pecas_antes text[];
  v_pecas_depois text[];
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p where p.oid = c_sig;
  if md5(v_src) is distinct from c_md5_antes then
    raise exception 'ob_engine_alerts mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if md5(c_r8b) <> c_md5_r8b then
    raise exception 'ob_engine_alerts: trecho de partida do ramo 8 com md5 inesperado (%): patch abortado', md5(c_r8b);
  end if;
  if (length(v_src) - length(replace(v_src, c_r8b, ''))) / length(c_r8b) <> 1 then
    raise exception 'ob_engine_alerts: trecho do ramo 8 nao aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_r8b, c_r8c);
  if (length(v_novo) - length(replace(v_novo, c_r8c, ''))) / length(c_r8c) <> 1 then
    raise exception 'ob_engine_alerts: trecho novo repetido: patch abortado';
  end if;
  if md5(replace(v_novo, c_r8c, c_r8b)) <> c_md5_antes then
    raise exception 'ob_engine_alerts: prova reversa falhou: patch abortado';
  end if;
  -- as outras 16 pecas do union all ficam byte a byte iguais
  v_pecas_antes  := string_to_array(v_src,  E'\n  union all\n');
  v_pecas_depois := string_to_array(v_novo, E'\n  union all\n');
  if cardinality(v_pecas_antes) <> 17 or cardinality(v_pecas_depois) <> 17 then
    raise exception 'ob_engine_alerts: % / % ramos (esperado 17): patch abortado',
      cardinality(v_pecas_antes), cardinality(v_pecas_depois);
  end if;
  for i in 1 .. 17 loop
    if (v_pecas_antes[i] = v_pecas_depois[i]) = (strpos(v_pecas_antes[i] || chr(10), c_r8b) > 0) then
      raise exception 'ob_engine_alerts: a peca % mudou (ou o ramo 8 nao mudou): patch abortado', i;
    end if;
  end loop;
  v_def := pg_get_functiondef(c_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'ob_engine_alerts: corpo nao encontrado 1 vez na definicao: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_attr_depois
    from pg_proc p where p.oid = c_sig;
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> md5(v_novo) then
    raise exception 'ob_engine_alerts: o corpo gravado nao e o corpo novo';
  end if;
  if v_attr_depois is distinct from v_attr then
    raise exception 'ob_engine_alerts: atributos ou grants mudaram (% -> %)', v_attr, v_attr_depois;
  end if;
  raise warning 'alertas_13: ob_engine_alerts % -> % (ramo 8 com piso pendente desde)', c_md5_antes, md5(v_novo);
end;
$ramo8$;
