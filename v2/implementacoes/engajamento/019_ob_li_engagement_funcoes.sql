-- =============================================================================
-- 019_ob_li_engagement_funcoes.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 2.0
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- PRD:     RF-21 (cotas), RF-22/RF-35 (motivo), RF-26/RF-27 (nao repetir)
-- Spec:    techspec.md, "Principais interfaces" + "Maquina de estados do passo"
--
-- As DUAS funcoes por onde todo o resto escreve. Ficam INERTES nesta tarefa:
-- ninguem as chama ainda (o ramo do ob_tick e da 5.0, a edge e da 4.0).
--
-- Blindagem (#117): search_path fixo e EXECUTE so para service_role.
--
-- APLICADO em 2026-09-16 como ob_li_engagement_funcoes_v1 e, depois do review da
-- 2.0, como ob_li_review_2_0 (C1: identidade e vaga imutaveis; M1: comentario nao
-- sai da vaga por discarded/skipped; uncertain so para comentario; M2: o no-op
-- avisa que ignorou o patch). Este arquivo ja reflete o estado final - aplicar so
-- ele num banco novo basta.
--
-- >>> SUPERADO EM PARTE PELA 024 (tarefa 4.0, 2026-09-16)
-- O corpo de ob_li_record_engagement abaixo e a v1. A v2 (evento li_engage_deferred e
-- trava do dia no requeue com `adiamento`, transicao reconcile_miss e carimbos do
-- reconcile) esta em 024_ob_li_engage_adiamento.sql, que guarda contra este corpo
-- pelo md5 antes de substitui-lo. ob_li_reserve_engagement continua sendo a daqui.
-- Num banco novo: aplicar a 019 e depois a 024.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- ob_li_reserve_engagement - reserva atomica de cota E de ritmo
-- -----------------------------------------------------------------------------
-- DUAS GUARDAS NUMA OPERACAO SO:
--   cap     - o teto diario da conta para AQUELA acao (RF-21). Limita o VOLUME.
--   spacing - o intervalo minimo entre duas acoes do mesmo tipo na mesma conta:
--             visita 3 min, curtida 5 min, comentario 15 min (contrato #127).
--             Limita o RITMO. O teto sozinho nao impede uma conta de fazer os 8
--             comentarios do dia em 24 minutos, que e exatamente o padrao que o
--             LinkedIn pune.
--
-- TETO DURO, RESERVADO NO DISPARO (#67), e nao contado depois. A licao do 010: o
-- ledger so ganha a linha depois, entao entre disparar e registrar existe uma
-- janela em que a conta parece ter mais folga do que tem. Aqui a reserva e a
-- escrita do ledger caem na mesma transacao do tick, mas a guarda continua sendo
-- greatest(ledger, reserva): so ela nao subestima linha escrita por fora do tick.
--
-- A RESERVA NAO VOLTA. Disparo que falha consumiu cota do dia, de proposito -
-- sem rota de apagar comentario, errar para menos e a unica direcao segura.
-- O contador zera sozinho na virada do dia, no fuso DA CONTA (#54).
--
-- Contrato de retorno, no molde do ob_li_reserve_read e do ob_eng_reserve_react:
--   ok | cap | spacing | inactive | not_found   -- e nada mais.
-- Acao invalida NAO vira um sexto valor: levanta excecao, porque e bug de quem
-- chama, nao estado da conta.
create or replace function public.ob_li_reserve_engagement(
  p_account text,
  p_action  text
) returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_now    timestamptz := now();
  v_tz     text;
  v_active boolean;
  v_cap    int;
  v_today  date;
  v_gap    interval;
  v_ledger int;
  v_prev   timestamptz;
  v_res    int;
  v_ok     boolean;
begin
  if p_action is null or p_action not in ('visit','like','comment') then
    raise exception 'ob_li_reserve_engagement: acao invalida: % (visit|like|comment)',
      coalesce(p_action, '(null)') using errcode = '22023';
  end if;

  v_gap := case p_action
             when 'visit'   then interval '3 minutes'
             when 'like'    then interval '5 minutes'
             else                interval '15 minutes'
           end;

  -- Fuso e teto DA CONTA (nao da campanha): o limite do provedor e por conta.
  select coalesce(mc.business_tz, 'America/New_York'),
         s.active,
         case p_action
           when 'visit' then s.daily_visit_cap
           when 'like'  then s.daily_step_like_cap
           else              s.daily_comment_cap
         end
    into v_tz, v_active, v_cap
    from public.li_senders s
    left join public.li_market_config mc on mc.market = lower(s.market)
   where s.unipile_account_id = p_account;

  if not found            then return 'not_found'; end if;
  if not coalesce(v_active, false) then return 'inactive'; end if;

  v_today := (v_now at time zone v_tz)::date;

  -- O ledger de hoje. Conta so o que JA PASSOU do ponto da reserva: ready,
  -- discarded e skipped nunca tocaram o provedor. Fica fora da escrita de
  -- proposito (leitura indexada); quem serializa e o lock da linha de usage.
  select count(*)::int into v_ledger
    from public.ob_li_engagements e
   where e.unipile_account_id = p_account
     and e.action = p_action
     and e.status in ('queued','in_flight','done','uncertain','failed')
     and (coalesce(e.done_at, e.claimed_at, e.created_at) at time zone v_tz)::date = v_today;

  -- Ultima reserva desta acao nesta conta, em QUALQUER dia. Olhar so a linha de
  -- hoje deixaria passar duas acoes coladas na virada da meia-noite.
  select max(u.last_reserved_at) into v_prev
    from public.li_sender_engagement_usage u
   where u.unipile_account_id = p_account
     and u.action = p_action;

  -- UMA operacao, com as guardas no WHERE - nada de "conferir e depois gravar".
  -- Primeira reserva do dia: o INSERT so acontece se as guardas passarem. Reserva
  -- concorrente: a PK colide, o DO UPDATE reavalia ja com o valor que a outra
  -- transacao gravou, e a segunda e recusada.
  insert into public.li_sender_engagement_usage as u
         (unipile_account_id, usage_date, action, reserved_count, last_reserved_at)
  select p_account, v_today, p_action, v_ledger + 1, v_now
   where v_ledger < v_cap
     and (v_prev is null or v_prev <= v_now - v_gap)
  on conflict (unipile_account_id, usage_date, action) do update
     set reserved_count   = greatest(v_ledger, u.reserved_count) + 1,
         last_reserved_at = v_now
   where greatest(v_ledger, u.reserved_count) < v_cap
     and (u.last_reserved_at is null or u.last_reserved_at <= v_now - v_gap)
  returning true into v_ok;

  if coalesce(v_ok, false) then return 'ok'; end if;

  -- Recusada: dizer QUAL das duas guardas barrou, porque o passo trata as duas de
  -- formas diferentes (cap adia para a janela seguinte; spacing adia poucos minutos).
  -- O teto vem primeiro: se as duas valem, "cap" e a afirmacao mais forte - e teto
  -- zero, a parada de emergencia, tem de sair como cap, nunca como spacing.
  select u.reserved_count into v_res
    from public.li_sender_engagement_usage u
   where u.unipile_account_id = p_account
     and u.usage_date = v_today
     and u.action = p_action;

  if greatest(v_ledger, coalesce(v_res, 0)) >= v_cap then
    return 'cap';
  end if;
  return 'spacing';
end;
$fn$;

comment on function public.ob_li_reserve_engagement(text, text) is
'Reserva atomica de cota E de ritmo para um passo de engajamento (RF-21). Devolve ok|cap|spacing|inactive|not_found e nada mais; acao invalida levanta excecao. Teto duro reservado no disparo (#67), contado por greatest(ledger de hoje, reservas de hoje) e zerado na virada do dia no fuso DA CONTA (#54). Espacamento minimo por acao: visita 3 min, curtida 5 min, comentario 15 min (#127). A reserva NAO volta se o disparo falhar - deliberado. Teto zero devolve cap: e a parada de emergencia por conta.';

revoke all on function public.ob_li_reserve_engagement(text, text)
  from public, anon, authenticated;
grant execute on function public.ob_li_reserve_engagement(text, text) to service_role;


-- -----------------------------------------------------------------------------
-- ob_li_record_engagement - O UNICO ESCRITOR DO LEDGER (#16)
-- -----------------------------------------------------------------------------
-- Inclusive na CRIACAO da linha (p_engagement_id null). Nenhum outro caminho
-- escreve em ob_li_engagements - nem o tick, nem a edge, nem a mao. O motivo e o
-- mesmo do ob_eng_record_action: o ledger e a unica prova de um ato publico e
-- permanente, e prova com dois caminhos de escrita tem dois jeitos de sumir.
--
-- O QUE ELA GARANTE:
--   1. So transicoes validas da maquina de estados (tabela em v_allowed).
--   2. Transicao repetida e NO-OP, nao erro: a edge pode reentregar o mesmo
--      resultado sem inflar attempts nem recarimbar done_at.
--   3. done NUNCA e rebaixado - e no-op, nao excecao. E corrida real: o reconcile
--      acha o comentario e grava done enquanto o tratador do timeout ainda vai
--      reportar failed. Levantar erro ali transformaria uma corrida benigna em
--      incidente; rebaixar apagaria a unica pista do que existe publicado.
--   4. O payload e TRUNCADO, nunca deixa o CHECK derrubar a escrita (licao M-3 do
--      005: um CHECK de logging destruindo a prova da acao).
--   5. O evento em ob_activities sai na MESMA transacao do ledger.
--
-- CHAVE DESCONHECIDA NO PATCH LEVANTA ERRO. jsonb_populate_record ignoraria em
-- silencio, e um "comment_txt" digitado errado viraria comentario publicado com o
-- ledger sem o texto - exatamente o tipo de falha silenciosa que o CLAUDE.md manda
-- nao criar.
--
-- Transicoes: os nomes sao os estados de destino, mais 'requeue' (volta para
-- queued de propria vontade, somando uma tentativa). As transicoes de RESPOSTA
-- (lead_replied_at, reply_comment_id, reply_notified_at, comment_gone_at) sao da
-- tarefa 6.0 e sao recusadas com mensagem propria ate la.
create or replace function public.ob_li_record_engagement(
  p_engagement_id uuid,
  p_transition    text,
  p_patch         jsonb default '{}'::jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  c_states constant text[] := array['ready','queued','in_flight','done',
                                    'uncertain','failed','discarded','skipped'];
  c_patchable constant text[] := array[
    'action','campaign_id','enrollment_id','step_id','lead_id','unipile_account_id',
    'post_id','post_url','posted_at','post_language','comment_language','reaction_type',
    'comment_text','comment_id','family','reason','payload','watch_until','next_watch_at'];
  c_reply constant text[] := array['lead_replied_at','reply_comment_id',
                                   'reply_notified_at','comment_gone_at'];
  v_now     timestamptz := now();
  v_patch   jsonb := coalesce(p_patch, '{}'::jsonb);
  v_target  text;
  v_prev    text;
  v_row     public.ob_li_engagements%rowtype;
  v_new     public.ob_li_engagements%rowtype;
  v_bad     text;
  v_allowed boolean;
  v_payload jsonb;
  v_event   text;
  v_act_id  uuid;
  v_created boolean := false;
begin
  -- ---------------------------------------------------------------- transicao
  if p_transition is null then
    raise exception 'ob_li_record_engagement: transicao nula' using errcode = '22023';
  end if;
  v_target := case p_transition when 'requeue' then 'queued' else p_transition end;
  if not (v_target = any (c_states)) then
    raise exception 'ob_li_record_engagement: transicao invalida: % (%, requeue)',
      p_transition, array_to_string(c_states, ', ') using errcode = '22023';
  end if;

  -- ---------------------------------------------------------------- patch
  if jsonb_typeof(v_patch) <> 'object' then
    raise exception 'ob_li_record_engagement: p_patch tem de ser objeto jsonb, veio %',
      jsonb_typeof(v_patch) using errcode = '22023';
  end if;
  select string_agg(k, ', ' order by k) into v_bad
    from jsonb_object_keys(v_patch) k
   where not (k = any (c_patchable));
  if v_bad is not null then
    if exists (select 1 from jsonb_object_keys(v_patch) k where k = any (c_reply)) then
      raise exception
        'ob_li_record_engagement: as transicoes de resposta ao comentario (%) sao da tarefa 6.0 e ainda nao existem',
        array_to_string(c_reply, ', ') using errcode = '22023';
    end if;
    raise exception 'ob_li_record_engagement: chave desconhecida no patch: %', v_bad
      using errcode = '22023';
  end if;

  -- ---------------------------------------------------------------- linha base
  if p_engagement_id is null then
    if v_target not in ('ready','queued','skipped','discarded') then
      raise exception
        'ob_li_record_engagement: linha nova nasce em ready|queued|skipped|discarded, nunca em %',
        v_target using errcode = '22023';
    end if;
    v_new := jsonb_populate_record(null::public.ob_li_engagements, v_patch);
    if v_new.action is null or v_new.campaign_id is null or v_new.enrollment_id is null
       or v_new.step_id is null or v_new.lead_id is null then
      raise exception
        'ob_li_record_engagement: linha nova exige action, campaign_id, enrollment_id, step_id e lead_id no patch'
        using errcode = '22023';
    end if;
  else
    -- FOR UPDATE: duas entregas concorrentes da mesma linha se enfileiram aqui, e
    -- a segunda le o estado que a primeira gravou - que e o que faz a regra 2 e a
    -- regra 3 valerem de fato, e nao so quando ninguem corre.
    select * into v_row from public.ob_li_engagements where id = p_engagement_id for update;
    if not found then
      raise exception 'ob_li_record_engagement: engajamento % nao existe', p_engagement_id
        using errcode = '22023';
    end if;
    v_prev := v_row.status;

    -- -------------------------------------------------------------------------
    -- (0) IDENTIDADE E VAGA SAO IMUTAVEIS. Achado C1 do review da 2.0.
    --
    -- `action`, `unipile_account_id` e `post_id` estao no PREDICADO das quatro
    -- vagas. Deixar o patch trocar qualquer um deles tira a linha do indice unico
    -- sem apagar nada: um comentario `queued` em (conta, post) que vira `like`
    -- LIBERA a vaga, e um segundo comentario no mesmo post pela mesma conta entra.
    -- O RF-27 furava exatamente por ai, e a vaga - que e a unica garantia de
    -- verdade, porque e do Postgres - virava decoracao.
    --
    -- Reenviar o MESMO valor passa (a edge pode repetir o corpo inteiro); o que e
    -- recusado e mudar. Conta e publicacao podem ser DEFINIDAS a partir de null
    -- (e o que a reserva faz no ready -> queued), nunca trocadas depois.
    -- -------------------------------------------------------------------------
    if v_patch ? 'action' and (v_patch->>'action') is distinct from v_row.action then
      raise exception
        'ob_li_record_engagement: action nao muda depois de criada a linha (% -> %). A acao esta no predicado da vaga.',
        v_row.action, coalesce(v_patch->>'action', '(null)') using errcode = '22023';
    end if;
    if (v_patch ? 'campaign_id'   and (v_patch->>'campaign_id')   is distinct from v_row.campaign_id::text)
    or (v_patch ? 'enrollment_id' and (v_patch->>'enrollment_id') is distinct from v_row.enrollment_id::text)
    or (v_patch ? 'step_id'       and (v_patch->>'step_id')       is distinct from v_row.step_id::text)
    or (v_patch ? 'lead_id'       and (v_patch->>'lead_id')       is distinct from v_row.lead_id::text) then
      raise exception
        'ob_li_record_engagement: campanha, matricula, passo e lead nao mudam depois de criada a linha (engajamento %)',
        p_engagement_id using errcode = '22023';
    end if;
    if v_patch ? 'unipile_account_id' and v_row.unipile_account_id is not null
       and (v_patch->>'unipile_account_id') is distinct from v_row.unipile_account_id then
      raise exception
        'ob_li_record_engagement: a conta nao muda depois de definida (% -> %). A vaga e por (conta, publicacao).',
        v_row.unipile_account_id, coalesce(v_patch->>'unipile_account_id', '(null)') using errcode = '22023';
    end if;
    if v_patch ? 'post_id' and v_row.post_id is not null
       and (v_patch->>'post_id') is distinct from v_row.post_id then
      raise exception
        'ob_li_record_engagement: a publicacao nao muda depois de definida (% -> %). Post diferente e LINHA nova.',
        v_row.post_id, coalesce(v_patch->>'post_id', '(null)') using errcode = '22023';
    end if;

    -- (3) done e terminal. No-op, nunca excecao.
    if v_prev = 'done' and v_target <> 'done' then
      return jsonb_build_object('ok', true, 'engagement_id', p_engagement_id,
        'action', v_row.action, 'status', 'done', 'previous', 'done',
        'noop', true, 'motivo', 'done_e_terminal', 'created', false,
        'patch_ignorado', v_patch <> '{}'::jsonb);
    end if;

    -- (2) transicao repetida. 'requeue' e a excecao: recolocar na fila uma linha
    -- que ja esta em queued e justamente o caso de uso dele.
    --
    -- ATENCAO (M2 do review): o no-op DESCARTA o patch, e avisa isso em
    -- `patch_ignorado`. Quem precisar gravar campo novo numa linha que ja esta no
    -- estado de destino - a 6.0, com watch_until/next_watch_at numa linha `done` -
    -- tem de acrescentar uma TRANSICAO PROPRIA aqui, nao repetir `done` com patch.
    if v_prev = v_target and p_transition <> 'requeue' then
      return jsonb_build_object('ok', true, 'engagement_id', p_engagement_id,
        'action', v_row.action, 'status', v_prev, 'previous', v_prev,
        'noop', true, 'motivo', 'transicao_repetida', 'created', false,
        'patch_ignorado', v_patch <> '{}'::jsonb);
    end if;

    -- `uncertain` e o estado de "o provedor pode ter aceitado e ninguem sabe", e
    -- so o comentario tem esse problema: visita e curtida se repetem sem dano. Alem
    -- disso o evento gravado seria li_comment_uncertain, que alimenta o alerta da
    -- 8.0 - uma visita incerta abriria alerta de comentario.
    if v_target = 'uncertain' and v_row.action <> 'comment' then
      raise exception
        'ob_li_record_engagement: uncertain so existe para comentario (acao: %). Visita e curtida falham ou voltam para a fila.',
        v_row.action using errcode = '22023';
    end if;

    -- (1) a maquina de estados da spec, escrita como tabela.
    --
    -- M1 do review: para COMENTARIO, `discarded` e `skipped` so valem antes da
    -- reserva. Depois de `queued` o POST pode ter saido (o pg_net drena depois), e
    -- os dois estados estao FORA da vaga - descartar ali liberaria (conta, post)
    -- para um segundo comentario justamente no caso em que ninguem sabe se o
    -- primeiro saiu. Quem nao sabe termina em `uncertain`, que queima a vaga.
    v_allowed := case v_prev
      when 'ready'     then v_target in ('queued','discarded','skipped')
      when 'queued'    then v_target in ('in_flight','done','failed','uncertain','queued')
                           or (v_row.action <> 'comment' and v_target in ('discarded','skipped'))
      when 'in_flight' then v_target in ('done','failed','uncertain','queued')
                           or (v_row.action <> 'comment' and v_target in ('discarded','skipped'))
      when 'uncertain' then v_target in ('done','failed')
      else false  -- done, failed, discarded e skipped sao terminais
    end;
    if not coalesce(v_allowed, false) then
      raise exception 'ob_li_record_engagement: transicao invalida % -> % (engajamento %, acao %)',
        v_prev, p_transition, p_engagement_id, v_row.action using errcode = '22023';
    end if;

    v_new := jsonb_populate_record(v_row, v_patch);
  end if;

  -- ------------------------------------------------- campos que a funcao manda
  v_new.status     := v_target;
  v_new.attempts   := coalesce(v_row.attempts, 0)
                      + case when v_target = 'queued' then 1 else 0 end;
  v_new.claimed_at := case when v_target = 'in_flight' then v_now else v_row.claimed_at end;
  -- done_at nunca e recarimbado: o teto do dia conta por ele.
  v_new.done_at    := case when v_target = 'done' then coalesce(v_row.done_at, v_now)
                           else v_row.done_at end;

  -- (4) trunca em vez de deixar o CHECK de 2 KB derrubar a transacao.
  v_payload := coalesce(v_new.payload, '{}'::jsonb);
  if jsonb_typeof(v_payload) <> 'object' then
    v_payload := jsonb_build_object('valor', v_payload);
  end if;
  if char_length(v_payload::text) > 2048 then
    v_payload := jsonb_build_object(
      'truncated', true, 'transition', p_transition,
      'reason', left(coalesce(v_new.reason, ''), 200));
  end if;
  v_new.payload := v_payload;

  -- ---------------------------------------------------------------- escrita
  if p_engagement_id is null then
    insert into public.ob_li_engagements (
      action, campaign_id, enrollment_id, step_id, lead_id, unipile_account_id,
      post_id, post_url, posted_at, post_language, comment_language, reaction_type,
      comment_text, comment_id, status, family, reason, attempts, claimed_at,
      done_at, payload, watch_until, next_watch_at)
    values (
      v_new.action, v_new.campaign_id, v_new.enrollment_id, v_new.step_id, v_new.lead_id,
      v_new.unipile_account_id, v_new.post_id, v_new.post_url, v_new.posted_at,
      v_new.post_language, v_new.comment_language, v_new.reaction_type, v_new.comment_text,
      v_new.comment_id, v_new.status, v_new.family, v_new.reason, v_new.attempts,
      v_new.claimed_at, v_new.done_at, v_new.payload, v_new.watch_until, v_new.next_watch_at)
    returning * into v_row;
    v_created := true;
  else
    update public.ob_li_engagements set
      action             = v_new.action,
      unipile_account_id = v_new.unipile_account_id,
      post_id            = v_new.post_id,
      post_url           = v_new.post_url,
      posted_at          = v_new.posted_at,
      post_language      = v_new.post_language,
      comment_language   = v_new.comment_language,
      reaction_type      = v_new.reaction_type,
      comment_text       = v_new.comment_text,
      comment_id         = v_new.comment_id,
      status             = v_new.status,
      family             = v_new.family,
      reason             = v_new.reason,
      attempts           = v_new.attempts,
      claimed_at         = v_new.claimed_at,
      done_at            = v_new.done_at,
      payload            = v_new.payload,
      watch_until        = v_new.watch_until,
      next_watch_at      = v_new.next_watch_at
    where id = p_engagement_id
    returning * into v_row;
  end if;

  -- ------------------------------------------------- (5) evento, mesma transacao
  -- ATENCAO: nenhum destes eventos pode ser lido como ENVIO ou como RESPOSTA. Os
  -- leitores de ob_activities (ob_campaign_funnel, ob_eng_lead_suppression,
  -- ob_eng_load_targets, ob_block_scan_enrollments, ob_sync_offer_status) filtram
  -- por listas explicitas de event_type e nenhuma inclui os nomes abaixo. A
  -- ob_lead_history_v mostra todo evento, mas como historico, sem classificar. A
  -- unica excecao prevista e a ob_campaign_health, que a 5.0 muda de proposito
  -- para que cadencia so de engajamento nao seja acusada de campanha parada.
  v_event := case
               when v_target = 'done' and v_row.action = 'visit'   then 'li_profile_visited'
               when v_target = 'done' and v_row.action = 'like'    then 'li_post_liked'
               when v_target = 'done' and v_row.action = 'comment' then 'li_post_commented'
               when v_target = 'uncertain'                         then 'li_comment_uncertain'
               when v_target = 'failed'                            then 'li_engage_failed'
             end;

  if v_event is not null then
    insert into public.ob_activities (
      enrollment_id, lead_id, campaign_id, step_id, channel, event_type, external_id, payload)
    values (
      v_row.enrollment_id, v_row.lead_id, v_row.campaign_id, v_row.step_id,
      'linkedin', v_event, v_row.comment_id,
      v_payload || jsonb_strip_nulls(jsonb_build_object(
        'engagement_id',      v_row.id,
        'action',             v_row.action,
        'unipile_account_id', v_row.unipile_account_id,
        'post_id',            v_row.post_id,
        'post_url',           v_row.post_url,
        'comment_id',         v_row.comment_id,
        'family',             v_row.family,
        'reason',             v_row.reason)))
    returning id into v_act_id;
  end if;

  return jsonb_build_object(
    'ok',            true,
    'engagement_id', v_row.id,
    'action',        v_row.action,
    'status',        v_row.status,
    'previous',      v_prev,
    'noop',          false,
    'created',       v_created,
    'attempts',      v_row.attempts,
    'activity_id',   v_act_id,
    'event_type',    v_event);
end;
$fn$;

comment on function public.ob_li_record_engagement(uuid, text, jsonb) is
'Escritor UNICO do ledger ob_li_engagements (#16), inclusive na criacao da linha (p_engagement_id null -> ready|queued|skipped|discarded). Aceita so as transicoes validas da maquina de estados; transicao repetida e NO-OP (e avisa em patch_ignorado); done nunca e rebaixado (no-op, nao excecao - e corrida real entre reconcile e timeout tardio); trunca o payload em vez de deixar o CHECK derrubar a escrita; e grava o evento em ob_activities na MESMA transacao (li_profile_visited, li_post_liked, li_post_commented, li_comment_uncertain, li_engage_failed). Chave desconhecida no patch levanta excecao em vez de ser ignorada. IMUTAVEIS depois de criada a linha: action, campanha, matricula, passo e lead; conta e post_id so podem ser DEFINIDOS a partir de null - os tres primeiros estao no predicado das vagas, e troca-los tiraria a linha do indice unico sem apagar nada (RF-27). Para COMENTARIO, discarded/skipped so valem antes da reserva, e uncertain so existe para comentario. As transicoes de resposta ao comentario sao da tarefa 6.0, e precisam de transicao PROPRIA: repetir done com patch nao grava nada.';

revoke all on function public.ob_li_record_engagement(uuid, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.ob_li_record_engagement(uuid, text, jsonb) to service_role;
