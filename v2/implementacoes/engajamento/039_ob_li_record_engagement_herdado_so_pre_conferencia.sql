-- =============================================================================
-- 039_ob_li_record_engagement_herdado_so_pre_conferencia.sql
-- Visitar, curtir e comentar como passos da cadencia  |  C1 do review de 2026-10-01
--
-- >>> SUPERSEDE o corpo de `ob_li_record_engagement` em `037` (e, por ele, no `029`). O `029`
-- >>> segue valendo para `ob_li_comment_watch` e para o cron (030); o que mudou aqui foi SO o
-- >>> escritor. Este arquivo e o ESTADO FINAL da funcao (**v6**).
--
-- ########################## O QUE MUDA AQUI, E POR QUE ##########################
-- C1 (Alta) do review de 2026-10-01 (tasks/prd-comentarios-linkedin/codereview.md).
-- O `037` (v5) testou a PRESENCA de `payload.achado_por` para nao agendar o acompanhamento.
-- Mas essa chave tem DOIS autores na edge ob-li-engage, e eles sao opostos:
--   `recordFoundComment(..., "pre_conferencia")`  (index.ts:1298) - a linha HERDADA: a conta ja
--      tinha aquele comentario no post, esta campanha nao publicou nada, e nao se acompanha;
--   `recordFoundComment(..., "reconcile")`        (index.ts:1451) - o POST SAIU e deu
--      timeout/rede/5xx; a pre-conferencia PROVADA, antes do POST, ja havia dito que a conta
--      nao tinha comentario naquele post, entao o que o reconcile acha e o NOSSO comentario.
-- Resultado do teste por presenca: a linha do `reconcile` nascia SEM agenda, e RF-39 (acompanhar
-- a thread por 14 dias) e RF-40 (avisar a resposta no Discord) deixavam de valer **em silencio**
-- justamente no comentario cujo envio foi incerto. Agora o teste e pelo VALOR.
-- Valor desconhecido = NAO herdado: so o marcador explicito da pre-conferencia tira a agenda.
-- Nenhuma linha viva muda: a unica com `achado_por` em 2026-10-01 e a da piloto, encerrada em
-- 25/09 com `watch_expired {"motivo":"herdado"}` (e `next_watch_at` nulo desde entao).
-- ###############################################################################
--
-- O QUE O `037` (v5) JA CORRIGIA, e segue valendo:
-- BUG-03 (Media), aberto pelo QA de 2026-09-25 - tasks/prd-comentarios-linkedin/bugs.md.
-- Raiz: o contrato #180. Uma linha `done` NAO significa que esta campanha publicou.
--
-- O QUE ESTAVA ERRADO. A transicao `done` de comentario agendava o acompanhamento de 14 dias
-- (RF-39) sem olhar a origem. Quando a pre-conferencia do RF-27 acha um comentario que a conta
-- JA tinha feito naquele post, a linha nasce `done` com `payload.achado_por` e nada foi
-- publicado por esta campanha - mas a thread passava a ser lida de hora em hora pelo cron
-- `ob_li_comment_watch`. Na piloto isso aconteceu de verdade: a linha do Rodrigo (o post da
-- Febraban, comentado a mao pela Karime meses antes) foi lida DUAS vezes antes de alguem notar.
--
-- POR QUE ISSO IMPORTA. Se o lead respondesse aquele comentario, o motor gravaria
-- `li_comment_reply_received`, contaria a resposta na campanha e postaria no Discord com o
-- template `discord_template_comment`, que diz literalmente "Campanha: {campaign}" e
-- "Comentario que publicamos:". As duas afirmacoes seriam falsas. E ler a thread e tratamento
-- de dado pessoal de terceiro por causa de um ato que NAO houve - a mesma razao pela qual a
-- decisao 12 ja fazia o opt-out encerrar o acompanhamento.
--
-- A CORRECAO (decisao da Karime, 2026-09-25 - opcao "nao acompanhar o herdado"):
--   (1) `herdado` entra em `c_end_motives`, o que libera `watch_expired {"motivo":"herdado"}`
--       a encerrar a linha que JA estava agendada (foi assim que a da piloto foi encerrada).
--       ⚠️ CORRIGIDO EM 2026-10-01 (M2 do review): a versao anterior desta nota dizia que isso
--       "impede o re-despacho, porque a guarda do watch_dispatched ja consulta essa lista". NAO
--       e verdade - a guarda do `watch_dispatched` olha `lead_replied_at`, `comment_gone_at` e
--       `next_watch_at is null`, e nunca `c_end_motives` (quem consulta a lista e o
--       `watch_read`). Quem impede o re-despacho e `next_watch_at = null`, que o `watch_expired`
--       grava e que a fila do cron (`next_watch_at <= now()`) nunca seleciona. O comportamento
--       sempre esteve certo; errado estava o registro.
--   (2) a transicao `done` de comentario so agenda quando a linha NAO e a da pre-conferencia.
--       Sem agenda, o cron nunca despacha a linha.
-- O custo aceito, escrito: se o lead responder ao comentario herdado, ninguem fica sabendo.
--
-- A linha do Rodrigo foi encerrada em 25/09 pelo ESCRITOR UNICO (#16), com
-- `watch_expired {"motivo":"herdado"}` - nunca por UPDATE direto.
--
-- Migrations, em ordem:
--   ob_li_record_engagement_nao_acompanha_herdado  (2026-09-25) - `037`, a v5 (BUG-03).
--   ob_li_record_engagement_herdado_so_pre_conferencia (2026-10-01) - ESTE arquivo, a **v6**:
--     C1 do review. Patch ANCORA-ABORTA derivado do corpo vivo (#84, #111), UMA ancora; o
--     resultado so e aplicado se o md5 bruto bater com o deste arquivo, entao tudo fora da
--     ancora fica identico POR CONSTRUCAO.
--
--   md5 do corpo: 19582e53... (v4, o 029) -> ba5ef611... (v5, o 037, vivo de 25/09 a 01/10)
--                 -> 69b2823bacd9f48bd0e9de7e80f3588c (v6, este arquivo)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: so substitui um corpo conhecido (#84).
-- -----------------------------------------------------------------------------
do $guard$
declare
  v_md5 text;
begin
  select md5(p.prosrc) into v_md5
    from pg_proc p
   where p.oid = to_regprocedure('public.ob_li_record_engagement(uuid, text, jsonb)');
  if v_md5 is not null and v_md5 not in ('19582e533b9657d00f6f685c4c987b50',   -- v4 (029 + review da 6.0)
                                         'ba5ef611b7c708695797e59aa8246ab1',   -- v5 (037, vivo de 25/09 a 01/10)
                                         '69b2823bacd9f48bd0e9de7e80f3588c')   -- v6, este arquivo (reaplicacao)
  then
    raise exception '039: ob_li_record_engagement ja existe com outro corpo (md5 %). Derive o patch do corpo vivo.', v_md5;
  end if;
end
$guard$;

-- -----------------------------------------------------------------------------
-- 1) ob_li_record_engagement (v6)
-- -----------------------------------------------------------------------------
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
    'comment_text','comment_id','family','reason','payload'];
  c_watch_columns constant text[] := array['watch_until','next_watch_at','lead_replied_at',
                                           'reply_comment_id','reply_notified_at','comment_gone_at'];
  c_watch constant text[] := array['watch_dispatched','watch_read','watch_expired',
                                   'reply_received','reply_claim','reply_unclaim',
                                   'reply_abandoned','comment_gone'];
  c_end_motives constant text[] := array['prazo','opt_out','herdado'];
  -- RF-39: +2 h, 6 h, 1, 2, 4, 7, 10 e 14 dias depois do done. O ultimo e o watch_until.
  c_watch_offsets constant interval[] := array['2 hours','6 hours','1 day','2 days','4 days',
                                               '7 days','10 days','14 days']::interval[];
  c_watch_retry_gap constant interval := interval '1 hour';
  c_watch_max_retries constant int := 2;
  c_defer_classes constant text[] := array['indisponivel','recusou','422_desconhecido'];
  c_stamps constant text[] := array['incerto_desde','reconcile_buscas','reconcile_primeira',
                                    'reconcile_ultima','ultimo_adiamento',
                                    'watch_despachos','watch_ultimo_despacho','watch_retentativas',
                                    'watch_leituras_provadas','watch_ultima_leitura_provada',
                                    'watch_encerrado','watch_encerrado_em','resposta_detectada_em',
                                    'aviso_tentativas','aviso_falhas','aviso_ultima_falha',
                                    'aviso_abandonado','aviso_abandonado_em'];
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
  v_noop      text;
  v_motivo    text;
begin
  -- ---------------------------------------------------------------- transicao
  if p_transition is null then
    raise exception 'ob_li_record_engagement: transicao nula' using errcode = '22023';
  end if;
  if not (p_transition = any (c_watch)) then
    v_target := case p_transition
                  when 'requeue'        then 'queued'
                  when 'reconcile_miss' then 'uncertain'
                  else p_transition
                end;
    if not (v_target = any (c_states)) then
      raise exception 'ob_li_record_engagement: transicao invalida: % (%, requeue, reconcile_miss, %)',
        p_transition, array_to_string(c_states, ', '), array_to_string(c_watch, ', ') using errcode = '22023';
    end if;
  end if;

  -- ---------------------------------------------------------------- patch
  if jsonb_typeof(v_patch) <> 'object' then
    raise exception 'ob_li_record_engagement: p_patch tem de ser objeto jsonb, veio %',
      jsonb_typeof(v_patch) using errcode = '22023';
  end if;

  -- =============================== (F) ACOMPANHAMENTO ===========================
  if p_transition = any (c_watch) then
    select string_agg(k, ', ' order by k) into v_bad
      from jsonb_object_keys(v_patch) k
     where not ((p_transition = 'reply_received' and k in ('reply_comment_id', 'lead_replied_at'))
             or (p_transition in ('watch_expired', 'reply_abandoned') and k = 'motivo'));
    if v_bad is not null then
      raise exception 'ob_li_record_engagement: a transicao % nao aceita no patch: %', p_transition, v_bad
        using errcode = '22023';
    end if;
    if p_transition in ('watch_expired', 'reply_abandoned') then
      v_motivo := coalesce(nullif(btrim(v_patch->>'motivo'), ''), 'prazo');
      if not (v_motivo = any (c_end_motives)) then
        raise exception 'ob_li_record_engagement: motivo de % invalido: % (%)',
          p_transition, v_motivo, array_to_string(c_end_motives, ', ') using errcode = '22023';
      end if;
    end if;
    if p_engagement_id is null then
      raise exception 'ob_li_record_engagement: % exige uma linha que ja existe', p_transition
        using errcode = '22023';
    end if;

    select * into v_row from public.ob_li_engagements where id = p_engagement_id for update;
    if not found then
      raise exception 'ob_li_record_engagement: engajamento % nao existe', p_engagement_id
        using errcode = '22023';
    end if;
    if v_row.action <> 'comment' or v_row.status <> 'done' or v_row.comment_id is null then
      raise exception
        'ob_li_record_engagement: % so vale para comentario done com comment_id (acao %, status %)',
        p_transition, v_row.action, v_row.status using errcode = '22023';
    end if;

    v_new := v_row;
    v_payload := case when jsonb_typeof(v_row.payload) = 'object' then v_row.payload else '{}'::jsonb end;

    case p_transition
      when 'watch_dispatched' then
        if v_row.lead_replied_at is not null or v_row.comment_gone_at is not null
           or v_row.next_watch_at is null then
          v_noop := 'acompanhamento_encerrado';
        elsif v_row.next_watch_at > v_now then
          v_noop := 'checagem_nao_devida';
        else
          select min(v_row.done_at + o) into v_new.next_watch_at
            from unnest(c_watch_offsets) o
           where v_row.done_at + o > v_now;
          if v_new.next_watch_at is null then
            -- A ULTIMA leitura: o despacho nao prova nada (pg_net, edge fora do ar, orcamento de
            -- tempo, grito de outro item). So o watch_read encerra; ate la ela volta em 1 h.
            if coalesce((v_payload->>'watch_retentativas')::int, 0) < c_watch_max_retries then
              v_new.next_watch_at := v_now + c_watch_retry_gap;
              v_payload := v_payload || jsonb_build_object(
                'watch_retentativas', coalesce((v_payload->>'watch_retentativas')::int, 0) + 1);
            else
              v_payload := v_payload || jsonb_build_object(
                'watch_encerrado', 'sem_leitura_provada', 'watch_encerrado_em', to_jsonb(v_now));
            end if;
          end if;
          v_payload := v_payload || jsonb_build_object(
            'watch_despachos',       coalesce((v_payload->>'watch_despachos')::int, 0) + 1,
            'watch_ultimo_despacho', to_jsonb(v_now));
        end if;

      when 'watch_read' then
        if v_row.lead_replied_at is not null or v_row.comment_gone_at is not null
           or coalesce(v_payload->>'watch_encerrado', '') = any (c_end_motives) then
          v_noop := 'acompanhamento_encerrado';
        else
          v_payload := v_payload || jsonb_build_object(
            'watch_leituras_provadas',      coalesce((v_payload->>'watch_leituras_provadas')::int, 0) + 1,
            'watch_ultima_leitura_provada', to_jsonb(v_now));
          -- lida DEPOIS do ultimo horario da agenda: essa leitura cobre a checagem dos 14 dias
          if not exists (select 1 from unnest(c_watch_offsets) o where v_row.done_at + o > v_now) then
            v_new.next_watch_at := null;
            v_payload := v_payload || jsonb_build_object(
              'watch_encerrado', 'agenda_cumprida', 'watch_encerrado_em', to_jsonb(v_now));
          end if;
        end if;

      when 'watch_expired' then
        if v_row.lead_replied_at is not null or v_row.comment_gone_at is not null
           or v_row.next_watch_at is null then
          v_noop := 'acompanhamento_encerrado';
        else
          v_new.next_watch_at := null;
          v_payload := v_payload || jsonb_build_object(
            'watch_encerrado', v_motivo, 'watch_encerrado_em', to_jsonb(v_now));
        end if;

      when 'reply_received' then
        if nullif(btrim(coalesce(v_patch->>'reply_comment_id', '')), '') is null then
          raise exception 'ob_li_record_engagement: reply_received exige reply_comment_id'
            using errcode = '22023';
        end if;
        if v_row.lead_replied_at is not null then
          v_noop := 'resposta_ja_registrada';
        elsif v_row.comment_gone_at is not null then
          v_noop := 'comentario_sumido';
        else
          -- o horario da resposta (Unipile), nunca antes do nosso comentario nem no futuro
          v_new.lead_replied_at := least(greatest(
            coalesce(nullif(v_patch->>'lead_replied_at', '')::timestamptz, v_now), v_row.done_at), v_now);
          v_new.reply_comment_id := btrim(v_patch->>'reply_comment_id');
          v_new.next_watch_at := null;
          v_payload := v_payload || jsonb_build_object('resposta_detectada_em', to_jsonb(v_now));
          v_event := 'li_comment_reply_received';
        end if;

      when 'reply_claim' then
        if v_row.lead_replied_at is null then
          raise exception 'ob_li_record_engagement: reply_claim sem resposta registrada (engajamento %)',
            p_engagement_id using errcode = '22023';
        end if;
        if v_row.reply_notified_at is not null then
          v_noop := 'aviso_ja_reivindicado';
        elsif v_payload ? 'aviso_abandonado' then
          v_noop := 'aviso_abandonado';
        else
          v_new.reply_notified_at := v_now;
          v_payload := v_payload || jsonb_build_object(
            'aviso_tentativas', coalesce((v_payload->>'aviso_tentativas')::int, 0) + 1);
        end if;

      when 'reply_unclaim' then
        if v_row.reply_notified_at is null then
          v_noop := 'aviso_nao_reivindicado';
        else
          v_new.reply_notified_at := null;
          v_payload := v_payload || jsonb_build_object(
            'aviso_falhas',       coalesce((v_payload->>'aviso_falhas')::int, 0) + 1,
            'aviso_ultima_falha', to_jsonb(v_now));
        end if;

      when 'reply_abandoned' then
        if v_row.lead_replied_at is null then
          raise exception 'ob_li_record_engagement: reply_abandoned sem resposta registrada (engajamento %)',
            p_engagement_id using errcode = '22023';
        end if;
        if v_row.reply_notified_at is not null then
          v_noop := 'aviso_ja_reivindicado';
        elsif v_payload ? 'aviso_abandonado' then
          v_noop := 'aviso_ja_abandonado';
        else
          v_payload := v_payload || jsonb_build_object(
            'aviso_abandonado', v_motivo, 'aviso_abandonado_em', to_jsonb(v_now));
        end if;

      when 'comment_gone' then
        if v_row.comment_gone_at is not null then
          v_noop := 'comentario_ja_sumido';
        else
          v_new.comment_gone_at := v_now;
          v_new.next_watch_at := null;
        end if;
    end case;

    if v_noop is not null then
      return jsonb_build_object('ok', true, 'engagement_id', p_engagement_id,
        'action', v_row.action, 'status', v_row.status, 'previous', v_row.status,
        'transition', p_transition, 'noop', true, 'motivo', v_noop, 'created', false,
        'patch_ignorado', v_patch <> '{}'::jsonb, 'claimed', false,
        'next_watch_at', v_row.next_watch_at, 'lead_replied_at', v_row.lead_replied_at,
        'reply_notified_at', v_row.reply_notified_at, 'comment_gone_at', v_row.comment_gone_at);
    end if;

    if char_length(v_payload::text) > 2048 then
      v_payload := jsonb_build_object('truncated', true, 'transition', p_transition)
        || coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(v_payload) e
                      where e.key = any (c_stamps)), '{}'::jsonb);
    end if;

    update public.ob_li_engagements set
      next_watch_at     = v_new.next_watch_at,
      lead_replied_at   = v_new.lead_replied_at,
      reply_comment_id  = v_new.reply_comment_id,
      reply_notified_at = v_new.reply_notified_at,
      comment_gone_at   = v_new.comment_gone_at,
      payload           = v_payload
    where id = p_engagement_id
    returning * into v_row;

    -- NAO E RESPOSTA DA CAMPANHA: nenhum leitor de ob_activities conta este evento (#130).
    -- So ids e horario; nunca o texto da resposta.
    if v_event is not null then
      insert into public.ob_activities (
        enrollment_id, lead_id, campaign_id, step_id, channel, event_type, external_id, payload)
      values (
        v_row.enrollment_id, v_row.lead_id, v_row.campaign_id, v_row.step_id,
        'linkedin', v_event, v_row.reply_comment_id,
        jsonb_strip_nulls(jsonb_build_object(
          'engagement_id',      v_row.id,
          'action',             v_row.action,
          'unipile_account_id', v_row.unipile_account_id,
          'post_id',            v_row.post_id,
          'post_url',           v_row.post_url,
          'comment_id',         v_row.comment_id,
          'reply_comment_id',   v_row.reply_comment_id,
          'lead_replied_at',    v_row.lead_replied_at)))
      returning id into v_act_id;
    end if;

    return jsonb_build_object('ok', true, 'engagement_id', v_row.id,
      'action', v_row.action, 'status', v_row.status, 'previous', v_row.status,
      'transition', p_transition, 'noop', false, 'created', false,
      'claimed', p_transition = 'reply_claim',
      'activity_id', v_act_id, 'event_type', v_event,
      'watch_until', v_row.watch_until, 'next_watch_at', v_row.next_watch_at,
      'lead_replied_at', v_row.lead_replied_at, 'reply_notified_at', v_row.reply_notified_at,
      'comment_gone_at', v_row.comment_gone_at);
  end if;

  -- =============================== MAQUINA DE ESTADOS ===========================
  select string_agg(k, ', ' order by k) into v_bad
    from jsonb_object_keys(v_patch) k
   where not (k = any (c_patchable)) and k <> 'adiamento';
  if v_bad is not null then
    if exists (select 1 from jsonb_object_keys(v_patch) k where k = any (c_watch_columns)) then
      raise exception
        'ob_li_record_engagement: as colunas de acompanhamento (%) nao entram por patch: a agenda e da transicao done, e o resto das transicoes %',
        array_to_string(c_watch_columns, ', '), array_to_string(c_watch, ', ') using errcode = '22023';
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

  -- (E) a agenda do acompanhamento nasce com o comentario publicado (RF-39) - MENOS quando a
  -- linha e HERDADA. BUG-03 / #180: `payload.achado_por` marca o `done` em que a pre-conferencia
  -- do RF-27 apenas ACHOU um comentario que a conta ja tinha feito naquele post. Esta campanha
  -- nao publicou nada. Acompanhar aquela thread faria o motor gravar li_comment_reply_received e
  -- postar no Discord "Comentario que publicamos" - as duas afirmacoes falsas - e trataria dado
  -- pessoal de terceiro por causa de um ato que nao houve. E a mesma razao da decisao 12, que
  -- faz o opt-out encerrar o acompanhamento. Decisao da Karime em 2026-09-25.
  -- Sem agenda a linha nunca e despachada pelo cron; `achado_por` no payload continua dizendo
  -- por que, e o status a marca com origem='ja_estava_no_ar'.
  -- >>> O TESTE E PELO VALOR, NAO PELA PRESENCA (C1 do review de 2026-10-01). A edge grava
  -- `achado_por` em DOIS lugares: 'pre_conferencia' (a linha herdada, acima) e 'reconcile', que
  -- e o OPOSTO - ali o POST SAIU, a pre-conferencia provada ja havia dito que a conta nao tinha
  -- comentario naquele post, e o que o reconcile acha e o NOSSO comentario. Testar a PRESENCA
  -- da chave tirava a agenda justamente do comentario de envio incerto, e RF-39 e RF-40
  -- deixavam de valer em silencio nele. Valor desconhecido = NAO herdado: so o marcador
  -- explicito da pre-conferencia encerra o acompanhamento antes de ele comecar.
  if v_target = 'done' and v_new.action = 'comment' then
    if coalesce(v_new.payload->>'achado_por', '') = 'pre_conferencia' then
      v_new.watch_until   := null;
      v_new.next_watch_at := null;
    else
      v_new.watch_until   := v_new.done_at + c_watch_offsets[array_upper(c_watch_offsets, 1)];
      v_new.next_watch_at := v_new.done_at + c_watch_offsets[1];
    end if;
  end if;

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
  -- TODOS os carimbos que a propria funcao mantem (G).
  if char_length(v_payload::text) > 2048 then
    v_payload := jsonb_build_object(
        'truncated', true, 'transition', p_transition,
        'reason', left(coalesce(v_new.reason, ''), 200))
      || coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(v_payload) e
                    where e.key = any (c_stamps) and e.value <> 'null'::jsonb), '{}'::jsonb);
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
  -- historico. A excecao prevista e a ob_campaign_health, que a 5.0 mudou (#148).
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
    'reconcile_primeira', v_row.payload->'reconcile_primeira',
    'watch_until',        v_row.watch_until,
    'next_watch_at',      v_row.next_watch_at);
end;
$fn$;
revoke all on function public.ob_li_record_engagement(uuid, text, jsonb) from public, anon, authenticated;
grant execute on function public.ob_li_record_engagement(uuid, text, jsonb) to service_role;

-- -----------------------------------------------------------------------------
-- 2) Prova (molde do #132): atributos, grants e corpo.
-- -----------------------------------------------------------------------------
do $proof$
declare
  v_bad text;
begin
  select case
           when p.oid is null then 'nao existe'
           when not p.prosecdef then 'nao e security definer'
           when p.proconfig is distinct from array['search_path=public, pg_temp'] then
             'search_path ' || coalesce(array_to_string(p.proconfig, ','), '(nulo)')
           when has_function_privilege('anon', p.oid, 'execute') then 'anon executa'
           when has_function_privilege('authenticated', p.oid, 'execute') then 'authenticated executa'
           when not has_function_privilege('service_role', p.oid, 'execute') then 'service_role nao executa'
           when md5(p.prosrc) <> '69b2823bacd9f48bd0e9de7e80f3588c' then 'corpo ' || md5(p.prosrc)
         end
    into v_bad
    from (select to_regprocedure('public.ob_li_record_engagement(uuid, text, jsonb)') as oid) r
    left join pg_proc p on p.oid = r.oid;
  if v_bad is not null then
    raise exception '039: prova falhou: %', v_bad;
  end if;
end
$proof$;
