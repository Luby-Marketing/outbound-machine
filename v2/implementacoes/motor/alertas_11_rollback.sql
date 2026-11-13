-- =============================================================================
-- alertas_11_rollback  |  desfaz a tarefa 11.0 (alertas_11_lado_c_fechamento): volta ao estado da 10b
--
-- Parte do estado da 11.0 (chave 0df5d69d…, motivo 87741e39…; limites 38601f19… e fonte email 0ad45f1c… intocados).
-- Troca inversa âncora-aborta, com prova reversa, nos dois corpos: a chave volta a d0bd532b… (só A e B, os textos da
-- 10.0) e o motivo a 30d968d5… (o 🟢 da 10b, que sai com o primeiro registro que faltava). O comentário da chave volta
-- ao da 10.0. Nenhuma função nova a renomear (a 11.0 não criou nenhuma). Repetível: desfazer → reaplicar a 11.0 →
-- desfazer. Gerado da migração (cada par trocado), então as âncoras são as mesmas byte a byte.
-- Se a chave estiver aberta só pelo lado (C), a rodada seguinte do cron 38 deixa de vê-la e a fecha ⚪ pelo motivo da
-- 10b, postando no Discord. A edge resend-webhook v30 (só logs) não depende disto; voltar a edge = republicar a v29
-- (espelho em git: v2/implementacoes/fase2/resend-webhook.index.ts na revisão anterior à 11.0, md5 5b01b891…).
-- Rodar fora de :00/:15/:30/:45 ±2 min. Testar antes num do-bloco que termina em raise.
-- =============================================================================

do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_resend_webhook_parado(timestamptz, boolean)', '0df5d69d6e0da375370c19bc5096bcad'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '87741e39937b6609fecb35706c893bfd'),
      ('public.ob_resend_webhook_parado_limites()', '38601f1995b029eeb5d84528db7c0025'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '0ad45f1cb9d9aec5e61c1c594a46f8ca')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_11_rollback: % mudou (esperado %): rollback abortado', r.f, r.m;
    end if;
  end loop;
end;
$guarda$;

create or replace function pg_temp._r11_patch(p_sig regprocedure, p_md5_antes text, p_trocas text[])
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
    raise exception '%: mudou (md5 % <> %): rollback abortado', p_sig, md5(v_src), p_md5_antes;
  end if;
  v_novo := v_src;
  for v_i in 1 .. array_length(p_trocas, 1) / 2 loop
    if (length(v_novo) - length(replace(v_novo, p_trocas[2 * v_i - 1], ''))) / length(p_trocas[2 * v_i - 1]) <> 1 then
      raise exception '%: âncora % não aparece exatamente 1 vez: rollback abortado', p_sig, v_i;
    end if;
    v_novo := replace(v_novo, p_trocas[2 * v_i - 1], p_trocas[2 * v_i]);
  end loop;
  v_rev := v_novo;
  for v_i in reverse array_length(p_trocas, 1) / 2 .. 1 loop
    if (length(v_rev) - length(replace(v_rev, p_trocas[2 * v_i], ''))) / length(p_trocas[2 * v_i]) <> 1 then
      raise exception '%: trecho novo % não aparece exatamente 1 vez: rollback abortado', p_sig, v_i;
    end if;
    v_rev := replace(v_rev, p_trocas[2 * v_i], p_trocas[2 * v_i - 1]);
  end loop;
  if md5(v_rev) <> p_md5_antes then
    raise exception '%: prova reversa falhou: rollback abortado', p_sig;
  end if;
  v_def := pg_get_functiondef(p_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception '%: corpo não encontrado 1 vez na definição: rollback abortado', p_sig;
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


-- a chave sem o (C), com os textos da 10.0
select pg_temp._r11_patch('public.ob_resend_webhook_parado(timestamptz, boolean)'::regprocedure,
  '0df5d69d6e0da375370c19bc5096bcad',
  array[
$d4$  return query
  select 'resend_webhook_parado'::text,
         'warn'::text,
         (case when v_a > 0 or v_b > 0
               then 'O nosso webhook do Resend parou de registrar os eventos de e-mail'
               else 'O nosso webhook do Resend registrou eventos de e-mail sem aplicá-los às campanhas' end)::text,
         concat_ws(' ',
           case when v_a > 0
                then format('%s evento(s) do Resend que o sistema externo gravou na tabela email_events nas últimas %s h não chegaram ao nosso webhook depois de %s min (o mais antigo é de %s UTC).',
                            public.ob_alert_num_texto(v_a), l.horas_busca, l.minutos_sem_par,
                            to_char(v_a_desde at time zone 'UTC', 'DD/MM "às" HH24:MI')) end,
           case when v_b > 0
                then format('%s e-mail(s) que o motor enviou nas últimas %s h estão há mais de %s min sem nenhum evento do Resend no nosso webhook (o mais antigo saiu em %s UTC)%s',
                            public.ob_alert_num_texto(v_b), l.horas_busca, l.minutos_sem_par,
                            to_char(v_b_desde at time zone 'UTC', 'DD/MM "às" HH24:MI'),
                            case when v_b_ext = 0 then ', e o sistema externo também não gravou evento nenhum deles.'
                                 else '.' end) end,
           case when v_c > 0
                then format('%s evento(s) de entrega, bounce ou reclamação que o nosso webhook registrou nas últimas %s h não chegaram ao e-mail correspondente do motor depois de %s min (o mais antigo é de %s UTC%s).',
                            public.ob_alert_num_texto(v_c), l.horas_busca, l.minutos_sem_par,
                            to_char(v_c_desde at time zone 'UTC', 'DD/MM "às" HH24:MI'),
                            case when v_c_bc > 0
                                 then format('; %s de bounce ou reclamação', public.ob_alert_num_texto(v_c_bc))
                                 else '' end) end)
         || E'\n'
         || case when v_ultimo is null then 'O nosso webhook não tem nenhum evento registrado.'
                 else format('O último evento que o nosso webhook registrou é de %s UTC (%s).',
                             to_char(v_ultimo at time zone 'UTC', 'DD/MM "às" HH24:MI'),
                             public.ob_alert_idade_texto(p_agora - v_ultimo)) end
         || case when v_a = 0 and v_b > 0 and v_b_ext = 0
                 then ' Como o sistema externo também não recebeu, o problema pode estar no próprio Resend, que deixou de mandar os eventos.'
                 else '' end
         || E'\n'
         || concat_ws(' ',
              case when v_a > 0 or v_b > 0
                   then 'Enquanto isso, o motor pode deixar de saber de entrega, abertura, clique, bounce e reclamação de spam: o andamento das campanhas pode parar de se atualizar, e quem der bounce definitivo ou reclamar pode continuar recebendo os próximos toques da cadência. O aviso de que o sistema externo parou também pode ficar mudo.' end,
              case when v_c > 0
                   then 'Nos eventos registrados que não chegaram ao e-mail, o andamento da campanha não se atualizou e, se for bounce definitivo ou reclamação, a pessoa pode não ter saído da cadência.' end,
              'Os envios continuam saindo e as respostas continuam chegando (vêm por outro caminho).')
         || E'\n' || 'O que fazer: no painel do Resend, em Webhooks, ver as entregas ao endpoint do nosso webhook (resend-webhook). Se estão falhando (erro ou sem resposta), é a função que está fora: o Resend tenta reenviar sozinho por algumas horas, e o que voltar se atualiza. Se aparecem como entregues, nada volta sozinho: nos registros da função resend-webhook no Supabase, procurar as linhas "resend-webhook passo=" com o erro do banco, corrigir a causa e reenviar pelo painel do Resend as mensagens do período, a começar por bounce e reclamação (a consulta por tipo está no runbook dos alertas).'
         || E'\n' || format('O aviso fecha quando não restar, das últimas %s h, evento do email_events sem o par no nosso webhook, e-mail do motor sem evento nosso nem evento nosso sem chegar ao e-mail do motor. Fecha como resolvido só se chegar tudo o que faltou enquanto ele esteve aberto; senão, como encerrado, dizendo quanto chegou.', l.horas_busca),
         true;
$d4$,
$c4$  return query
  select 'resend_webhook_parado'::text,
         'warn'::text,
         'O nosso webhook do Resend parou de registrar os eventos de e-mail'::text,
         concat_ws(' ',
           case when v_a > 0
                then format('%s evento(s) do Resend que o sistema externo gravou na tabela email_events nas últimas %s h não chegaram ao nosso webhook depois de %s min (o mais antigo é de %s UTC).',
                            public.ob_alert_num_texto(v_a), l.horas_busca, l.minutos_sem_par,
                            to_char(v_a_desde at time zone 'UTC', 'DD/MM "às" HH24:MI')) end,
           case when v_b > 0
                then format('%s e-mail(s) que o motor enviou nas últimas %s h estão há mais de %s min sem nenhum evento do Resend no nosso webhook (o mais antigo saiu em %s UTC)%s',
                            public.ob_alert_num_texto(v_b), l.horas_busca, l.minutos_sem_par,
                            to_char(v_b_desde at time zone 'UTC', 'DD/MM "às" HH24:MI'),
                            case when v_b_ext = 0 then ', e o sistema externo também não gravou evento nenhum deles.'
                                 else '.' end) end)
         || E'\n'
         || case when v_ultimo is null then 'O nosso webhook não tem nenhum evento registrado.'
                 else format('O último evento que o nosso webhook registrou é de %s UTC (%s).',
                             to_char(v_ultimo at time zone 'UTC', 'DD/MM "às" HH24:MI'),
                             public.ob_alert_idade_texto(p_agora - v_ultimo)) end
         || case when v_a = 0 and v_b > 0 and v_b_ext = 0
                 then ' Como o sistema externo também não recebeu, o problema pode estar no próprio Resend, que deixou de mandar os eventos.'
                 else '' end
         || E'\n' || 'Enquanto isso, o motor não fica sabendo de entrega, abertura, clique, bounce nem reclamação de spam: o andamento das campanhas para de se atualizar, e quem der bounce definitivo ou reclamar pode continuar recebendo os próximos toques da cadência. O aviso de que o sistema externo parou também fica mudo. Os envios continuam saindo e as respostas continuam chegando (vêm por outro caminho).'
         || E'\n' || 'O que fazer: no painel do Resend, em Webhooks, conferir se o endpoint do nosso webhook (resend-webhook) está ativo e se as entregas a ele estão falhando; nos registros da função resend-webhook no Supabase, ver se ela está respondendo erro. Quando ele voltar, o Resend tenta reenviar sozinho os eventos que falharam e o andamento se atualiza; os que não voltarem podem ser reenviados pelo painel do Resend.'
         || E'\n' || format('O aviso fecha quando não restar, das últimas %s h, evento do email_events sem o par no nosso webhook nem e-mail do motor sem evento nosso.', l.horas_busca),
         true;
$c4$,
$d3$  -- (C) tarefa 11.0 (K10.2): eventos nossos de entrega, bounce ou reclamação de um e-mail do motor (o evento com o
  -- provider_message_id = email_outbox.resend_email_id) que não chegaram ao email_outbox até p_agora — o reflexo é o que
  -- o resend-webhook escreve para cada tipo: delivered_at, bounced_at, status complained (ou replied, que a reclamação
  -- não rebaixa e em que o ob_stop_on_complaint não faria nada). O webhook gravou o outbound_events e falhou no resto,
  -- ou o evento chegou antes de o motor gravar o envio. Pelo índice (event_type, created_at) e o único do resend_email_id.
  with ev as materialized (
    select o.event_type, o.created_at, x.delivered_at, x.bounced_at, x.status
      from outbound_events o
      join email_outbox x on x.resend_email_id = o.provider_message_id
     where o.event_type in ('delivered', 'bounced', 'complained')
       and o.provider = 'resend'
       and o.channel = 'email'
       and o.created_at >= p_agora - make_interval(hours => l.horas_busca)
       and o.created_at <  p_agora - make_interval(mins => l.minutos_sem_par)
  )
  select count(*)::integer, min(ev.created_at), (count(*) filter (where ev.event_type <> 'delivered'))::integer
    into v_c, v_c_desde, v_c_bc
    from ev
   where case ev.event_type
           when 'delivered' then ev.delivered_at is null or ev.delivered_at >= p_agora
           when 'bounced'   then ev.bounced_at is null or ev.bounced_at >= p_agora
           else coalesce(ev.status, '') not in ('complained', 'replied')
         end;

  if v_a < v_lim and v_b < v_lim and v_c < v_lim then
    return;
  end if;
$d3$,
$c3$  if v_a < v_lim and v_b < v_lim then
    return;
  end if;
$c3$,
$d2$  --   (B) e-mails do motor enviados em [p_agora − H, p_agora − M) sem nenhum evento nosso gravado antes de p_agora;
  --   (C) (tarefa 11.0) eventos nossos de entrega, bounce ou reclamação de um e-mail do motor recebidos em
  --       [p_agora − H, p_agora − M) sem o reflexo no email_outbox até p_agora.
  -- Abre: (A), (B) ou (C) ≥ N, em qualquer dia e hora (ob_resend_webhook_parado_limites: N, M, H). Retenção
  -- (p_aberta): continua emitida enquanto (A), (B) ou (C) ≥ 1. created_at e sent_at são horas de gravação, então a
$d2$,
$c2$  --   (B) e-mails do motor enviados em [p_agora − H, p_agora − M) sem nenhum evento nosso gravado antes de p_agora.
  -- Abre: (A) ≥ N ou (B) ≥ N, em qualquer dia e hora (ob_resend_webhook_parado_limites: N, M, H). Retenção
  -- (p_aberta): continua emitida enquanto (A) ≥ 1 ou (B) ≥ 1. created_at e sent_at são horas de gravação, então a
$c2$,
$d1$  v_c       integer;
  v_c_desde timestamptz;
  v_c_bc    integer;
  v_ultimo  timestamptz;
begin
$d1$,
$c1$  v_ultimo  timestamptz;
begin
$c1$]);

-- o motivo com o ramo da 10 + 10b
select pg_temp._r11_patch('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure,
  '87741e39937b6609fecb35706c893bfd',
  array[
$n1$
    -- tarefa 11.0 (K10.3): 🟢 só quando chegou TUDO o que faltou enquanto o aviso esteve aberto. M = os registros que
    -- a chave contou na abertura ou em alguma rodada depois dela, nos três lados: (A) eventos do email_events sem o par
    -- no outbound_events, (B) e-mails do motor sem evento nosso, (C) eventos nossos de entrega, bounce ou reclamação sem
    -- o reflexo no email_outbox. Um registro de [abertura − H, fechamento − M) conta se o par / o 1º evento nosso / o
    -- reflexo não existe ou chegou depois de max(abertura, registro + M min) — quem chegou antes nunca foi contado.
    -- Chegou = existe antes do fechamento (now(): o motivo roda na rodada que fecha). N = os que chegaram; com N = M,
    -- 🟢; senão ⚪ com "N de M" e o que fazer. (Só o conjunto da abertura daria 🟢 falso se o que faltou depois se
    -- perdesse.) Os filtros do (A) são os da chave (o que o ingest_outbound_event descarta); reclamação já refletida não
    -- tem hora no email_outbox e não entra no M. Custo: a leitura cresce com o tempo aberto (~0,1 s por dia a quente,
    -- medido em 12/11) e o query_canceled escapa do "when others"; por isso a conta cobre no máximo os 7 primeiros dias
    -- (v_ate) — aberto há mais tempo, nunca 🟢, e o texto diz que o resto não foi conferido.
    elsif p_alert_key = 'resend_webhook_parado' then
      declare
        v_chegaram    integer;
        v_faltaram    integer;
        v_perdidos_bc integer;
        v_ate         timestamptz := least(now(), p_opened_at + interval '7 days');
      begin
        select l.horas_busca, l.minutos_sem_par into v_horas, v_minutos from public.ob_resend_webhook_parado_limites() l;
        with recursive tipos (t) as (
          select min(e.event_type) from email_events e
          union all
          select (select min(e.event_type) from email_events e where e.event_type > tipos.t)
            from tipos
           where tipos.t is not null
        ), a as materialized (
          select e.event_type as tipo, e.created_at as ts, e.provider_message_id as pm, lower(e.email_from) as de,
                 lower(e.email_to) as para, (e.payload -> 'data' -> 'tags')::text as tags,
                 (select o.created_at
                    from outbound_events o
                   where o.dedupe_key = e.dedupe_key
                     and o.created_at < now()) as chegou
            from tipos
            cross join lateral (
              select e.created_at, e.dedupe_key, e.event_type, e.provider_message_id, e.email_from, e.email_to, e.payload
                from email_events e
               where e.event_type = tipos.t
                 and e.created_at >= p_opened_at - make_interval(hours => v_horas)
                 and e.created_at <  v_ate - make_interval(mins => v_minutos)
            ) e
           where tipos.t like 'email.%'
        ), a_conta as (
          select a.tipo, a.ts, a.chegou
            from a
           where (a.chegou is null or a.chegou >= greatest(p_opened_at, a.ts + make_interval(mins => v_minutos)))
             and not (coalesce(a.tags ilike '%warmup%' or a.tags ilike '%ops-alert%', false)
                      or exists (select 1 from warmup_log w where w.resend_email_id = a.pm)
                      or (exists (select 1 from warmup_mailboxes m where lower(m.address) = a.de)
                          and exists (select 1 from warmup_mailboxes m where lower(m.address) = a.para)))
        ), b_env as materialized (
          select x.resend_email_id, x.sent_at
            from email_senders c
            cross join lateral (
              select x.resend_email_id, x.sent_at
                from email_outbox x
               where x.sender_id = c.id
                 and x.sent_at is not null
                 and x.sent_at >= p_opened_at - make_interval(hours => v_horas)
                 and x.sent_at <  v_ate - make_interval(mins => v_minutos)
            ) x
           where x.resend_email_id is not null
        ), b_nossos as materialized (
          select o.provider_message_id as pm, min(o.created_at) as primeiro
            from outbound_events o
           where o.provider = 'resend'
             and o.channel = 'email'
             and o.created_at >= p_opened_at - make_interval(hours => v_horas + 1)
             and o.created_at <  v_ate
             and o.provider_message_id is not null
           group by o.provider_message_id
        ), c as (
          select o.event_type as tipo, o.created_at as ts,
                 case o.event_type
                   when 'delivered' then x.delivered_at
                   when 'bounced'   then x.bounced_at
                   else case when coalesce(x.status, '') in ('complained', 'replied') then o.created_at end
                 end as chegou
            from outbound_events o
            join email_outbox x on x.resend_email_id = o.provider_message_id
           where o.event_type in ('delivered', 'bounced', 'complained')
             and o.provider = 'resend'
             and o.channel = 'email'
             and o.created_at >= p_opened_at - make_interval(hours => v_horas)
             and o.created_at <  v_ate - make_interval(mins => v_minutos)
        ), itens as (
          select a_conta.tipo, a_conta.ts, a_conta.chegou from a_conta
          union all
          select null::text, v.sent_at, n.primeiro
            from b_env v
            left join b_nossos n on n.pm = v.resend_email_id
          union all
          select c.tipo, c.ts, c.chegou from c
        )
        select (count(*) filter (where i.chegou < now()))::integer,
               count(*)::integer,
               max(i.chegou) filter (where i.chegou < now()),
               (count(*) filter (where not coalesce(i.chegou < now(), false)
                                   and i.tipo in ('email.bounced', 'email.complained', 'bounced', 'complained')))::integer
          into v_chegaram, v_faltaram, v_quando, v_perdidos_bc
          from itens i
         where i.chegou is null
            or i.chegou >= greatest(p_opened_at, i.ts + make_interval(mins => v_minutos));
        if v_faltaram > 0 and v_chegaram = v_faltaram and v_ate = now() then
          classe := 'resolvido';
          motivo := format('O nosso webhook voltou a registrar tudo o que faltava: %s de %s chegaram (o último em %s UTC). O andamento das campanhas está atualizado com eles.',
                           public.ob_alert_num_texto(v_chegaram), public.ob_alert_num_texto(v_faltaram),
                           to_char(v_quando at time zone 'UTC', 'DD/MM "às" HH24:MI'));
        elsif v_faltaram > 0 or v_ate < now() then
          classe := 'encerrado';
          motivo := format('Encerrado sem prova de solução: %s de %s registro(s) que faltaram enquanto o aviso esteve aberto chegaram ao nosso webhook; %s%s. O que fazer: rodar a consulta por tipo do runbook dos alertas e reenviar pelo painel do Resend as mensagens do período, a começar por bounce e reclamação, antes do próximo toque.',
                           public.ob_alert_num_texto(v_chegaram), public.ob_alert_num_texto(v_faltaram),
                           case when v_ate < now()
                                then 'o aviso ficou aberto mais de 7 dias, e a conta cobre só os 7 primeiros (o que faltou depois não foi conferido)'
                                else format('os outros saíram da janela de %s h sem chegar', v_horas) end,
                           case when v_perdidos_bc > 0
                                then format(' (%s de bounce ou reclamação sem chegar)', public.ob_alert_num_texto(v_perdidos_bc))
                                else '' end);
        else
          classe := 'encerrado';
          motivo := 'Encerrado sem prova de solução: o que faltava quando o aviso abriu não foi encontrado.';
        end if;
      end;

    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then
$n1$,
$m1$
    -- tarefa 10.0: 🟢 quando o que faltava chegou ao nosso webhook — o primeiro evento gravado no outbound_events
    -- depois da abertura que é o par de um evento do email_events ou o evento de um e-mail do motor que já estavam
    -- sem evento nosso nela (na janela de busca até M min antes da abertura)
    elsif p_alert_key = 'resend_webhook_parado' then
      select l.horas_busca, l.minutos_sem_par into v_horas, v_minutos from public.ob_resend_webhook_parado_limites() l;
      with recursive tipos (t) as (
        select min(e.event_type) from email_events e
        union all
        select (select min(e.event_type) from email_events e where e.event_type > tipos.t)
          from tipos
         where tipos.t is not null
      )
      select min(o.created_at) into v_quando
        from tipos
        cross join lateral (
          select e.dedupe_key
            from email_events e
           where e.event_type = tipos.t
             and e.created_at >= p_opened_at - make_interval(hours => v_horas)
             and e.created_at <  p_opened_at - make_interval(mins => v_minutos)
        ) e
        join outbound_events o on o.dedupe_key = e.dedupe_key
       where tipos.t like 'email.%'
         and o.created_at > p_opened_at;
      with enviados as materialized (
        select x.resend_email_id
          from email_senders c
          cross join lateral (
            select x.resend_email_id
              from email_outbox x
             where x.sender_id = c.id
               and x.sent_at is not null
               and x.sent_at >= p_opened_at - make_interval(hours => v_horas)
               and x.sent_at <  p_opened_at - make_interval(mins => v_minutos)
          ) x
         where x.resend_email_id is not null
      )
      select least(v_quando, min(o.created_at)) into v_quando
        from outbound_events o
       where o.provider = 'resend'
         and o.channel = 'email'
         and o.created_at > p_opened_at
         and o.provider_message_id in (
               -- só os e-mails que estavam SEM evento nosso na abertura (10b: um evento novo de um e-mail que já
               -- tinha registro não prova nada)
               select v.resend_email_id
                 from enviados v
                where not exists (select 1
                                    from outbound_events o2
                                   where o2.provider = 'resend'
                                     and o2.channel = 'email'
                                     and o2.created_at >= p_opened_at - make_interval(hours => v_horas + 1)
                                     and o2.created_at <= p_opened_at
                                     and o2.provider_message_id = v.resend_email_id));
      if v_quando is not null then
        classe := 'resolvido';
        motivo := 'O nosso webhook voltou a registrar os eventos que faltavam (o primeiro chegou em '
                  || to_char(v_quando at time zone 'UTC', 'DD/MM "às" HH24:MI')
                  || ' UTC). O andamento das campanhas se atualiza com os eventos que o Resend reenviar.';
      else
        classe := 'encerrado';
        motivo := format('Encerrado sem prova de solução: os eventos e os e-mails sem registro saíram da janela de %s h sem chegar ao nosso webhook.', v_horas);
      end if;

    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then
$m1$]);

comment on function public.ob_resend_webhook_parado(timestamptz, boolean) is
  'Tarefa 10.0 (prd-alertas-acionaveis): chave resend_webhook_parado da fonte email — eventos do email_events (alimentador externo) sem o par no outbound_events do nosso resend-webhook, ou e-mails do motor sem nenhum evento nosso; p_aberta = retenção enquanto restar 1.';

do $confere$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_resend_webhook_parado(timestamptz, boolean)', 'd0bd532bf9002de39d300686eee377da'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '30d968d5c1ddcc6307d31958f0b164cd'),
      ('public.ob_resend_webhook_parado_limites()', '38601f1995b029eeb5d84528db7c0025'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '0ad45f1cb9d9aec5e61c1c594a46f8ca'),
      ('public.ob_email_events_parado(timestamptz, boolean)', '252f5a92d85d73dbb2e41be766fd5ae2'),
      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c'),
      ('public.ingest_outbound_event(jsonb)', '5db1047aec8ddc983c6621c416c5797b')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_11_rollback: % com md5 % (esperado %)', r.f,
        (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure), r.m;
    end if;
  end loop;
end;
$confere$;
