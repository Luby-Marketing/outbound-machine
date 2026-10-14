-- =============================================================================
-- 024_ob_li_engage_adiamento.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 4.0
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- Decisoes 4 e 5 de tasks.md (2026-09-16): a fronteira entre "falhou" e "adia" e a
-- ORIGEM do erro. Este arquivo da ao banco o que a edge ob-li-engage precisa para
-- adiar sem perder o post e sem ficar cega:
--
--   1. ob_li_lock_engagement_day(conta, acao) - a TRAVA DO DIA. Esgota a cota do dia
--      daquela acao na conta em li_sender_engagement_usage. Nunca toca daily_*_cap.
--   2. ob_li_record_engagement v2 (substitui o corpo do 019):
--      a. `requeue` aceita `adiamento` no patch: grava o evento append-only
--         li_engage_deferred e chama a trava do dia NA MESMA transacao;
--      b. transicao nova `reconcile_miss`: a busca do reconcile nao achou o
--         comentario. A linha segue `uncertain` e a funcao conta as buscas;
--      c. a transicao para `uncertain` carimba payload.incerto_desde;
--      d. os carimbos da funcao nao sao escritos pelo patch nem apagados por transicao.
--
-- APLICADO em 2026-09-16 como ob_li_engage_adiamento_v1 e, depois que a suite 024 achou
-- o `failed` do reconcile apagando reconcile_buscas, como
-- ob_li_engage_adiamento_v1_carimbos (item d). Este arquivo ja reflete o estado final.
--
-- INERTE: nada no motor chama a edge ainda (o ramo do ob_tick e da 5.0), e nenhuma
-- campanha tem a chave li_engagement_steps ligada.
--
-- SUPERADO EM PARTE PELA 029 (tarefa 6.0, 2026-09-17): o corpo vivo de ob_li_record_engagement
-- e o v4 do 029_ob_li_comment_watch.sql (esta v2 + a agenda e as transicoes de acompanhamento,
-- com o review da 6.0: watch_read, reply_abandoned e a retentativa da ultima checagem no despacho).
-- A trava do dia (ob_li_lock_engagement_day) continua sendo a deste arquivo.
--
-- >>> POR QUE O EVENTO DE ADIAMENTO EXISTE
-- `requeue` nao grava evento, e o alerta de taxa de falha da 8.0 le eventos
-- append-only (#87). Sem este evento o li_engage_error ficaria cego justamente para o
-- limite do LinkedIn, que e o caso para o qual ele existe. O evento carrega a CLASSE:
--   indisponivel      conta desconectada; NAO conta no alerta (ja ha alerta de conta caida, #93)
--   recusou           429, 401/403, rota inexistente; conta no alerta
--   422_desconhecido  4xx de type nunca visto (decisao 5); conta e abre alerta na 1a vez
-- Nenhum leitor de ob_activities conta li_engage_deferred como envio nem como
-- resposta: todos filtram listas explicitas (#130, asercao 12 da suite 024).
--
-- >>> POR QUE A TRAVA ESGOTA A COTA E NAO ZERA O TETO
-- daily_*_cap e a parada de emergencia MANUAL e nao expira. A trava automatica por
-- erro de conta precisa expirar sozinha na virada do dia, no fuso da conta (#54):
-- por isso ela escreve em li_sender_engagement_usage, que ja zera sozinha.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: o corpo vivo do escritor unico tem de ser o do 019 (ou este, se o
--    arquivo for reaplicado). Patch sobre corpo que mudou por fora apagaria a
--    mudanca em silencio (#84).
--    Review da 4.0 (m8): a primeira versao aceitava QUALQUER corpo que contivesse
--    `reconcile_miss`. Agora so os dois md5 normalizados conhecidos passam. O texto
--    aplicado em ob_li_engage_adiamento_v1 tinha a guarda antiga; a diferenca e so esta.
-- -----------------------------------------------------------------------------
do $guard$
declare
  v_src text;
  v_md5 text;
begin
  select p.prosrc into v_src
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.oid = to_regprocedure('public.ob_li_record_engagement(uuid, text, jsonb)');
  if v_src is null then
    raise exception '024: ob_li_record_engagement(uuid,text,jsonb) nao existe - aplique o 019 antes';
  end if;
  v_md5 := md5(btrim(regexp_replace(regexp_replace(v_src, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')));
  if v_md5 not in ('7cb4e947932bf4ff1e3d00ad10bbe456', '406596571bfcce14ccbf00ede5949c4f') then
    raise exception '024: corpo vivo de ob_li_record_engagement divergente (md5 normalizado %), esperado o do 019 (7cb4e947...) ou o desta migration (40659657...)', v_md5;
  end if;
end
$guard$;

-- -----------------------------------------------------------------------------
-- 1) ob_li_lock_engagement_day - a trava do dia
-- -----------------------------------------------------------------------------
-- SEGUNDA ESCRITORA de li_sender_engagement_usage, e isso e contrato: a primeira e a
-- ob_li_reserve_engagement (reserva), esta so pode LEVAR a contagem do dia ao teto.
-- Nunca diminui (greatest), nunca mexe em last_reserved_at (o ritmo continua sendo da
-- reserva), nunca le nem escreve daily_*_cap alem de ler o valor do teto.
--
-- Depois dela, ob_li_reserve_engagement devolve `cap` para aquela acao naquela conta
-- ate a virada do dia no fuso DA CONTA; as outras acoes seguem livres. Conta com teto
-- zero (parada de emergencia) fica com 0: ja estava travada.
create or replace function public.ob_li_lock_engagement_day(
  p_account text,
  p_action  text
) returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_tz    text;
  v_cap   int;
  v_today date;
begin
  if p_action is null or p_action not in ('visit','like','comment') then
    raise exception 'ob_li_lock_engagement_day: acao invalida: % (visit|like|comment)',
      coalesce(p_action, '(null)') using errcode = '22023';
  end if;

  select coalesce(mc.business_tz, 'America/New_York'),
         case p_action
           when 'visit' then s.daily_visit_cap
           when 'like'  then s.daily_step_like_cap
           else              s.daily_comment_cap
         end
    into v_tz, v_cap
    from public.li_senders s
    left join public.li_market_config mc on mc.market = lower(s.market)
   where s.unipile_account_id = p_account;

  if not found then return 'not_found'; end if;

  v_today := (now() at time zone v_tz)::date;

  insert into public.li_sender_engagement_usage as u
         (unipile_account_id, usage_date, action, reserved_count, last_reserved_at)
  values (p_account, v_today, p_action, v_cap, null)
  on conflict (unipile_account_id, usage_date, action) do update
     set reserved_count = greatest(u.reserved_count, excluded.reserved_count);

  return 'ok';
end;
$fn$;

comment on function public.ob_li_lock_engagement_day(text, text) is
'Trava do dia (decisao 4, 2026-09-16): leva li_sender_engagement_usage.reserved_count do dia daquela acao na conta ao teto (greatest, nunca diminui), e a partir dai ob_li_reserve_engagement devolve cap ate a virada do dia no fuso DA CONTA (#54). NUNCA zera daily_*_cap: o teto zerado e a parada de emergencia manual e nao expira; a trava expira sozinha. Segunda escritora de li_sender_engagement_usage (a primeira e a ob_li_reserve_engagement). Chamada pelo ob_li_record_engagement no requeue com adiamento. Devolve ok|not_found; acao invalida levanta excecao.';

revoke all on function public.ob_li_lock_engagement_day(text, text) from public, anon, authenticated;
grant execute on function public.ob_li_lock_engagement_day(text, text) to service_role;

comment on table public.li_sender_engagement_usage is
  'Reservas do dia por conta e tipo de acao (RF-21), no molde do li_senders.react_reserved_* do v1. '
  'usage_date e a data no fuso DA CONTA (#54). A reserva NAO volta: disparo que falhou consumiu cota '
  'do dia, de proposito - sem rota de apagar comentario, errar para menos e a direcao segura. '
  'DUAS escritoras, e so elas: ob_li_reserve_engagement (reserva) e ob_li_lock_engagement_day (trava '
  'do dia por erro de conta, que so leva a contagem ao teto).';

-- -----------------------------------------------------------------------------
-- 2) ob_li_record_engagement v2 - O UNICO ESCRITOR DO LEDGER (#16)
-- -----------------------------------------------------------------------------
-- Tudo o que o 019 garante continua valendo, palavra por palavra (transicoes validas,
-- repetida e no-op, done nunca rebaixado, payload truncado, evento na mesma
-- transacao, chave desconhecida levanta erro, identidade e vaga imutaveis). O que a
-- v2 acrescenta:
--
-- (A) ADIAMENTO. `requeue` com `adiamento` no patch = a conta recusou ou esta
--     indisponivel. Na MESMA transacao: o evento append-only li_engage_deferred (com
--     classe, status, type, motivo e corpo truncado) e a trava do dia. `adiamento` so
--     vale com `requeue` numa linha que ja existe; a classe tem de ser uma das tres.
--     Chave de patch de NIVEL SUPERIOR, e nao dentro de `payload`, de proposito: se
--     morasse no payload, um patch que repetisse o payload antigo dispararia a trava de
--     novo sem erro nenhum.
--
-- (B) reconcile_miss. O reconcile leu todas as paginas e nao achou o comentario. A
--     linha continua `uncertain` (a vaga segue queimada) e a FUNCAO conta as buscas em
--     payload.reconcile_buscas / reconcile_primeira / reconcile_ultima. Precisa ser
--     transicao propria: repetir `uncertain` e no-op e descarta o patch (M2 do 2.0).
--     So de `uncertain`, so de comentario, sem patch, sem evento.
--
-- (C) incerto_desde. Toda entrada em `uncertain` carimba payload.incerto_desde (a
--     primeira vez; nunca recarimba). E o relogio da janela de 1 h do reconcile.
--
-- (D) CARIMBOS DA FUNCAO sao dela: incerto_desde, reconcile_buscas, reconcile_primeira,
--     reconcile_ultima e ultimo_adiamento. O patch da edge nao os escreve (sao
--     retirados do payload da chamada) e nenhuma transicao os apaga (sao copiados da
--     linha). Sem isso, o `failed` do reconcile substituia o payload e a linha perdia
--     quantas buscas houve e desde quando o comentario estava incerto - justamente a
--     auditoria de um ato publico que talvez tenha saido.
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
  c_defer_classes constant text[] := array['indisponivel','recusou','422_desconhecido'];
  c_stamps constant text[] := array['incerto_desde','reconcile_buscas','reconcile_primeira',
                                    'reconcile_ultima','ultimo_adiamento'];
  v_now       timestamptz := now();
  v_patch     jsonb := coalesce(p_patch, '{}'::jsonb);
  v_target    text;
  v_prev      text;
  v_row       public.ob_li_engagements%rowtype;
  v_new       public.ob_li_engagements%rowtype;
  v_bad       text;
  v_allowed   boolean;
  v_payload   jsonb;
  v_event     text;
  v_act_id    uuid;
  v_created   boolean := false;
  v_defer     jsonb;
  v_defer_id  uuid;
  v_lock      text;
begin
  -- ---------------------------------------------------------------- transicao
  if p_transition is null then
    raise exception 'ob_li_record_engagement: transicao nula' using errcode = '22023';
  end if;
  v_target := case p_transition
                when 'requeue'        then 'queued'
                when 'reconcile_miss' then 'uncertain'
                else p_transition
              end;
  if not (v_target = any (c_states)) then
    raise exception 'ob_li_record_engagement: transicao invalida: % (%, requeue, reconcile_miss)',
      p_transition, array_to_string(c_states, ', ') using errcode = '22023';
  end if;

  -- ---------------------------------------------------------------- patch
  if jsonb_typeof(v_patch) <> 'object' then
    raise exception 'ob_li_record_engagement: p_patch tem de ser objeto jsonb, veio %',
      jsonb_typeof(v_patch) using errcode = '22023';
  end if;
  select string_agg(k, ', ' order by k) into v_bad
    from jsonb_object_keys(v_patch) k
   where not (k = any (c_patchable)) and k <> 'adiamento';
  if v_bad is not null then
    if exists (select 1 from jsonb_object_keys(v_patch) k where k = any (c_reply)) then
      raise exception
        'ob_li_record_engagement: as transicoes de resposta ao comentario (%) sao da tarefa 6.0 e ainda nao existem',
        array_to_string(c_reply, ', ') using errcode = '22023';
    end if;
    raise exception 'ob_li_record_engagement: chave desconhecida no patch: %', v_bad
      using errcode = '22023';
  end if;

  -- (A) adiamento: validado e retirado do patch antes de virar linha.
  v_defer := v_patch->'adiamento';
  if v_patch ? 'adiamento' then
    if p_transition <> 'requeue' or p_engagement_id is null then
      raise exception
        'ob_li_record_engagement: adiamento so vale com requeue de uma linha que ja existe (transicao %)',
        p_transition using errcode = '22023';
    end if;
    if jsonb_typeof(v_defer) <> 'object'
       or not (coalesce(v_defer->>'classe', '') = any (c_defer_classes)) then
      raise exception 'ob_li_record_engagement: adiamento.classe invalida: % (%)',
        coalesce(v_defer->>'classe', '(null)'), array_to_string(c_defer_classes, ', ')
        using errcode = '22023';
    end if;
    v_patch := v_patch - 'adiamento';
  end if;

  -- (B) reconcile_miss: so linha existente, sem patch.
  if p_transition = 'reconcile_miss' and (p_engagement_id is null or v_patch <> '{}'::jsonb) then
    raise exception 'ob_li_record_engagement: reconcile_miss exige uma linha que ja existe e patch vazio'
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

    -- (0) IDENTIDADE E VAGA SAO IMUTAVEIS (C1 do review da 2.0). `action`,
    -- `unipile_account_id` e `post_id` estao no PREDICADO das quatro vagas; trocar
    -- qualquer um tiraria a linha do indice unico sem apagar nada.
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
        'patch_ignorado', v_patch <> '{}'::jsonb or v_defer is not null);
    end if;

    -- (B) reconcile_miss tem regra propria: nao e transicao repetida, e so existe
    -- para comentario em uncertain.
    if p_transition = 'reconcile_miss' then
      if v_row.action <> 'comment' or v_prev <> 'uncertain' then
        raise exception
          'ob_li_record_engagement: reconcile_miss so vale para comentario em uncertain (acao %, status %)',
          v_row.action, v_prev using errcode = '22023';
      end if;
    else
      -- (2) transicao repetida. 'requeue' e a excecao: recolocar na fila uma linha
      -- que ja esta em queued e justamente o caso de uso dele. O no-op DESCARTA o
      -- patch e avisa em `patch_ignorado` (M2 do review da 2.0).
      if v_prev = v_target and p_transition <> 'requeue' then
        return jsonb_build_object('ok', true, 'engagement_id', p_engagement_id,
          'action', v_row.action, 'status', v_prev, 'previous', v_prev,
          'noop', true, 'motivo', 'transicao_repetida', 'created', false,
          'patch_ignorado', v_patch <> '{}'::jsonb);
      end if;

      -- `uncertain` e o estado de "o provedor pode ter aceitado e ninguem sabe", e
      -- so o comentario tem esse problema: visita e curtida se repetem sem dano.
      if v_target = 'uncertain' and v_row.action <> 'comment' then
        raise exception
          'ob_li_record_engagement: uncertain so existe para comentario (acao: %). Visita e curtida falham ou voltam para a fila.',
          v_row.action using errcode = '22023';
      end if;

      -- (1) a maquina de estados da spec, escrita como tabela. Para COMENTARIO,
      -- `discarded` e `skipped` so valem antes da reserva (M1 do review da 2.0).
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

  v_payload := coalesce(v_new.payload, '{}'::jsonb);
  if jsonb_typeof(v_payload) <> 'object' then
    v_payload := jsonb_build_object('valor', v_payload);
  end if;

  -- (D) Carimbos que a FUNCAO mantem: saem do payload da chamada e voltam da linha.
  v_payload := (v_payload - c_stamps) || coalesce(
    (select jsonb_object_agg(e.key, e.value)
       from jsonb_each(case when jsonb_typeof(v_row.payload) = 'object' then v_row.payload
                            else '{}'::jsonb end) e
      where e.key = any (c_stamps)), '{}'::jsonb);

  if p_transition = 'reconcile_miss' then
    v_payload := v_payload || jsonb_build_object(
      'reconcile_buscas',   coalesce((v_row.payload->>'reconcile_buscas')::int, 0) + 1,
      'reconcile_primeira', coalesce(v_row.payload->'reconcile_primeira', to_jsonb(v_now)),
      'reconcile_ultima',   to_jsonb(v_now));
  elsif v_target = 'uncertain' then
    v_payload := v_payload || jsonb_build_object(
      'incerto_desde', coalesce(v_row.payload->'incerto_desde', to_jsonb(v_now)));
  elsif v_defer is not null then
    v_payload := v_payload || jsonb_build_object('ultimo_adiamento', jsonb_strip_nulls(jsonb_build_object(
      'classe', v_defer->>'classe', 'status', v_defer->'status', 'type', v_defer->'type',
      'motivo', v_defer->'motivo', 'em', to_jsonb(v_now))));
  end if;

  -- (4) trunca em vez de deixar o CHECK de 2 KB derrubar a transacao - preservando
  -- os carimbos que a propria funcao mantem.
  if char_length(v_payload::text) > 2048 then
    v_payload := jsonb_strip_nulls(jsonb_build_object(
      'truncated', true, 'transition', p_transition,
      'reason', left(coalesce(v_new.reason, ''), 200),
      'incerto_desde', v_payload->'incerto_desde',
      'reconcile_buscas', v_payload->'reconcile_buscas',
      'reconcile_primeira', v_payload->'reconcile_primeira',
      'reconcile_ultima', v_payload->'reconcile_ultima',
      'ultimo_adiamento', v_payload->'ultimo_adiamento'));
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
  -- leitores de ob_activities filtram por listas explicitas de event_type e nenhuma
  -- inclui os nomes abaixo (#130). A ob_lead_history_v mostra todo evento, como
  -- historico. A unica excecao prevista e a ob_campaign_health, que a 5.0 muda.
  -- reconcile_miss NAO gera evento: e leitura, nao ato.
  v_event := case
               when p_transition = 'reconcile_miss'                then null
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

  -- (A) adiamento: evento append-only + trava do dia, na mesma transacao.
  if v_defer is not null then
    v_lock := public.ob_li_lock_engagement_day(v_row.unipile_account_id, v_row.action);
    insert into public.ob_activities (
      enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
    values (
      v_row.enrollment_id, v_row.lead_id, v_row.campaign_id, v_row.step_id,
      'linkedin', 'li_engage_deferred',
      jsonb_strip_nulls(jsonb_build_object(
        'engagement_id',      v_row.id,
        'action',             v_row.action,
        'unipile_account_id', v_row.unipile_account_id,
        'post_id',            v_row.post_id,
        'classe',             v_defer->>'classe',
        'conta_recusou',      (v_defer->>'classe') in ('recusou','422_desconhecido'),
        'status',             v_defer->'status',
        'type',               v_defer->'type',
        'motivo',             v_defer->'motivo',
        'grita',              v_defer->'grita',
        'corpo',              left(v_defer->>'corpo', 300),
        'attempts',           v_row.attempts,
        'trava_do_dia',       v_lock)))
    returning id into v_defer_id;
  end if;

  return jsonb_build_object(
    'ok',                 true,
    'engagement_id',      v_row.id,
    'action',             v_row.action,
    'status',             v_row.status,
    'previous',           v_prev,
    'noop',               false,
    'created',            v_created,
    'attempts',           v_row.attempts,
    'activity_id',        coalesce(v_act_id, v_defer_id),
    'event_type',         case when v_defer_id is not null then 'li_engage_deferred' else v_event end,
    'trava_do_dia',       v_lock,
    'incerto_desde',      v_row.payload->'incerto_desde',
    'reconcile_buscas',   v_row.payload->'reconcile_buscas',
    'reconcile_primeira', v_row.payload->'reconcile_primeira');
end;
$fn$;

comment on function public.ob_li_record_engagement(uuid, text, jsonb) is
'Escritor UNICO do ledger ob_li_engagements (#16), inclusive na criacao da linha (p_engagement_id null -> ready|queued|skipped|discarded). Aceita so as transicoes validas da maquina de estados; transicao repetida e NO-OP (e avisa em patch_ignorado); done nunca e rebaixado (no-op, nao excecao); trunca o payload em vez de deixar o CHECK derrubar a escrita; e grava o evento em ob_activities na MESMA transacao (li_profile_visited, li_post_liked, li_post_commented, li_comment_uncertain, li_engage_failed). Chave desconhecida no patch levanta excecao. IMUTAVEIS depois de criada a linha: action, campanha, matricula, passo e lead; conta e post_id so podem ser DEFINIDOS a partir de null (RF-27). Para COMENTARIO, discarded/skipped so valem antes da reserva, e uncertain so existe para comentario. v2 (tarefa 4.0): requeue com `adiamento` {classe indisponivel|recusou|422_desconhecido, status, type, motivo, grita, corpo} grava o evento append-only li_engage_deferred e chama ob_li_lock_engagement_day na mesma transacao; a transicao reconcile_miss (so comentario em uncertain, sem patch, sem evento) conta as buscas em payload.reconcile_buscas/_primeira/_ultima; toda entrada em uncertain carimba payload.incerto_desde; e os carimbos da funcao (incerto_desde, reconcile_buscas/_primeira/_ultima, ultimo_adiamento) nao sao escritos pelo patch nem apagados por transicao nenhuma. As transicoes de resposta ao comentario sao da tarefa 6.0.';

revoke all on function public.ob_li_record_engagement(uuid, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.ob_li_record_engagement(uuid, text, jsonb) to service_role;

-- -----------------------------------------------------------------------------
-- 3) Prova, depois dos grants (molde do #132): atributos e grants das duas funcoes.
-- -----------------------------------------------------------------------------
do $proof$
declare
  v_fn   text;
  v_bad  text;
begin
  foreach v_fn in array array['public.ob_li_lock_engagement_day(text, text)',
                              'public.ob_li_record_engagement(uuid, text, jsonb)'] loop
    select case
             when not p.prosecdef then 'nao e security definer'
             when p.proconfig is distinct from array['search_path=public, pg_temp'] then
               'search_path ' || coalesce(array_to_string(p.proconfig, ','), '(nulo)')
             when has_function_privilege('anon', p.oid, 'execute') then 'anon executa'
             when has_function_privilege('authenticated', p.oid, 'execute') then 'authenticated executa'
             when not has_function_privilege('service_role', p.oid, 'execute') then 'service_role nao executa'
           end
      into v_bad
      from pg_proc p where p.oid = to_regprocedure(v_fn);
    if v_bad is not null then
      raise exception '024: prova falhou em %: %', v_fn, v_bad;
    end if;
  end loop;
  if position('li_engage_deferred' in (select prosrc from pg_proc
        where oid = to_regprocedure('public.ob_li_record_engagement(uuid, text, jsonb)'))) = 0 then
    raise exception '024: prova falhou: o corpo novo do escritor unico nao foi gravado';
  end if;
end
$proof$;
