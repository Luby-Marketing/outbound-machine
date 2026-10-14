-- =============================================================================
-- ⚠️⚠️ PARCIALMENTE SUPERADO em 2026-09-25 (BUG-03 do QA). ⚠️⚠️
-- `ob_li_record_engagement` aqui e a **v4** (`19582e53...`), morta desde 25/09: o vivo e a
-- **v5**, em `037_ob_li_record_engagement_herdado.sql` (um `done` de comentario com
-- `payload.achado_por` NAO agenda o acompanhamento, e `herdado` entrou em `c_end_motives`).
-- A guarda deste arquivo recusa rodar contra o corpo vivo - NAO E REGRESSAO, nao o reaplique.
-- O que continua VALENDO aqui: `ob_li_comment_watch` (inalterada) e o restante do arquivo.
-- =============================================================================
-- 029_ob_li_comment_watch.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 6.0
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- Spec:    tasks/prd-comentarios-linkedin/techspec.md ("watch", Discord, ordem de construcao 6)
-- PRD:     RF-39 (acompanhar a thread por 14 dias), RF-40 (avisar no Discord, sem ser
--          resposta da campanha)
-- Decisao: 3 de tasks.md (o aviso leva o texto do comentario e o da resposta); 12 de tasks.md
--          (opt-out encerra o acompanhamento e o aviso pendente)
--
-- LEITURA DAS RESPOSTAS AOS COMENTARIOS. Tres partes:
--   1. li_market_config.discord_template_comment, por mercado (br e us sao canais diferentes);
--   2. ob_li_record_engagement v4 - o escritor unico (#16) ganha a agenda e as transicoes de
--      resposta. Na transicao `done` de comentario agenda a primeira leitura;
--   3. ob_li_comment_watch - a funcao do cron: escolhe as checagens devidas, reserva UMA
--      leitura por checagem (#61) e dispara a acao `watch` da edge ob-li-engage, uma
--      chamada por conta.
-- O agendamento do cron fica no 030, depois das suites.
--
-- >>> RESPOSTA AO COMENTARIO NAO E RESPOSTA DA CAMPANHA (RF-40, #35). Nada aqui chama
-- >>> ob_stop_on_reply, escreve em messages_received ou grava evento que a supressao le. O
-- >>> unico evento novo e li_comment_reply_received, fora de toda lista de leitor (#130).
--
-- >>> LGPD. O ledger guarda so ids e horarios da resposta. O texto dela nao e gravado em
-- >>> tabela nenhuma: so existe no aviso do Discord, e a retentativa do aviso rele a thread.
--
-- ESTE ARQUIVO E O ESTADO FINAL. Migrations:
--   ob_li_comment_watch_v1         (2026-09-17) - a primeira versao (escritor v3, cron v1)
--   ob_li_comment_watch_v2_review  (2026-09-17) - o arquivo inteiro de novo, com o review da 6.0:
--     M1  a ULTIMA checagem so termina com leitura PROVADA (watch_read). Ate la, cada despacho a
--         deixa devida de novo em 1 h, no maximo 2 vezes, falhe o que falhar entre o cron e a
--         edge (antes so a falha que a edge lia e gravava voltava);
--     m1  aviso pendente de comentario sumido ou de conta inativa sai sem reler; aviso que passa do
--         prazo fica carimbado (reply_abandoned), e nao some em silencio;
--     m2  o lote conta so o que SAI (sem cabeca de fila) e cada conta vai a 10 por execucao;
--     m5  o dry-run tambem confere o segredo;
--     m6  opt-out encerra o acompanhamento e o aviso pendente (decisao 12, da Karime).
--   A guarda (0) so deixa substituir um corpo conhecido das duas funcoes.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: o escritor vivo tem de ser o v2 (024), o v3 (ob_li_comment_watch_v1) ou este v4,
--    e o cron, se existir, a v1 ou esta. Patch sobre corpo que mudou por fora apagaria a
--    mudanca em silencio (#84, #132). Os atributos tambem.
-- -----------------------------------------------------------------------------
do $guard$
declare
  v_src  text;
  v_md5  text;
  v_bad  text;
begin
  select p.prosrc,
         case
           when not p.prosecdef then 'nao e security definer'
           when p.provolatile <> 'v' then 'volatilidade ' || p.provolatile::text
           when p.proconfig is distinct from array['search_path=public, pg_temp'] then
             'search_path ' || coalesce(array_to_string(p.proconfig, ','), '(nulo)')
           when pg_get_function_result(p.oid) <> 'jsonb' then 'retorno ' || pg_get_function_result(p.oid)
         end
    into v_src, v_bad
    from pg_proc p
   where p.oid = to_regprocedure('public.ob_li_record_engagement(uuid, text, jsonb)');
  if v_src is null then
    raise exception '029: ob_li_record_engagement(uuid,text,jsonb) nao existe - aplique o 019 e o 024 antes';
  end if;
  if v_bad is not null then
    raise exception '029: atributos vivos de ob_li_record_engagement divergentes (%); nada foi alterado', v_bad;
  end if;
  v_md5 := md5(btrim(regexp_replace(regexp_replace(v_src, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')));
  if v_md5 not in ('406596571bfcce14ccbf00ede5949c4f', '2d472761cceab95c13a20db4b5729e43',
                   '5b6e81ffb79d3387fecc36872d353edc') then
    raise exception '029: corpo vivo de ob_li_record_engagement divergente (md5 normalizado %), esperado o do 024 (40659657...), o da v1 desta migration (2d472761...) ou o deste arquivo', v_md5;
  end if;

  select md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')))
    into v_md5
    from pg_proc p
   where p.oid = to_regprocedure('public.ob_li_comment_watch(integer, boolean)');
  if v_md5 is not null and v_md5 not in ('4b1ad1354cec3f2f195ad8f9e73d2445', '1fe63368bdc2bc304deab412d478da94') then
    raise exception '029: ob_li_comment_watch vivo tem um corpo desconhecido (md5 normalizado %); nada foi alterado', v_md5;
  end if;
end
$guard$;

-- -----------------------------------------------------------------------------
-- 1) O template do aviso, por mercado
-- -----------------------------------------------------------------------------
-- No molde do discord_template (respostas de LinkedIn, unipile-webhook) e do
-- discord_template_email (li_market_config_discord_template_email.sql): o CANAL e o
-- discord_webhook_url do mercado, reusado; o texto e proprio, porque o existente diz "Nova
-- mensagem no LinkedIn".
--
-- Placeholders que a edge preenche: {who} {text} {sender} {campaign} {market} {company}
-- {linkedinUrl} {senderText} {postUrl}. {text} e a resposta do lead (ate 1000); {senderText}
-- e o nosso comentario (ate 500); a mensagem inteira e cortada em 1990.
--
-- Sem template no mercado, a edge usa o DEFAULT_COMMENT_NOTICE_TEMPLATE, identico ao texto
-- abaixo (a suite Node confere). Para EDITAR depois:
--   update public.li_market_config set discord_template_comment = '...' where market in ('br','us');
alter table public.li_market_config
  add column if not exists discord_template_comment text;

comment on column public.li_market_config.discord_template_comment is
  'Aviso no Discord de RESPOSTA do lead a um comentario nosso (tarefa 6.0, RF-40), postado pela edge ob-li-engage (acao watch) no discord_webhook_url deste mercado. Placeholders: {who} {text} {sender} {campaign} {market} {company} {linkedinUrl} {senderText} {postUrl}; {text} = resposta do lead, {senderText} = nosso comentario. Vazio: a edge usa o template padrao do codigo.';

update public.li_market_config
set discord_template_comment =
$tpl$🔔 Resposta a comentário no LinkedIn

Campanha: {campaign}
Sender: {sender}

Name: {who}
Company: {company}
Linkedin: {linkedinUrl}
Post: {postUrl}

💬 Resposta do lead:
{text}

📤 Comentário que publicamos:
{senderText}

Resposta a comentário não para a cadência: a campanha segue.$tpl$
where market in ('br','us')
  and (discord_template_comment is null or discord_template_comment = '');

-- -----------------------------------------------------------------------------
-- 2) Fila dos avisos pendentes (a retentativa do cron)
-- -----------------------------------------------------------------------------
-- A fila das checagens ja existe desde a 017 (idx_ob_li_eng_watch_due). Esta e a dos avisos
-- que nao sairam: resposta registrada e reply_notified_at nulo. Sao poucas linhas.
create index if not exists idx_ob_li_eng_reply_unnotified
  on public.ob_li_engagements (lead_replied_at)
  where action = 'comment' and status = 'done'
    and lead_replied_at is not null and reply_notified_at is null;

comment on column public.ob_li_engagements.watch_until is
  'RF-39: done_at + 14 dias. Escrito pelo ob_li_record_engagement na transicao done de comentario (tarefa 6.0); nenhum patch escreve.';
comment on column public.ob_li_engagements.next_watch_at is
  'Proxima leitura da thread: done_at + 2 h, 6 h, 1, 2, 4, 7, 10 e 14 dias; a ultima fica devida de novo em 1 h (no maximo 2 vezes) ate uma leitura PROVADA. Null = acompanhamento encerrado (payload.watch_encerrado diz por que: agenda_cumprida, sem_leitura_provada, prazo, opt_out; ou resposta, ou comentario sumido). So o ob_li_record_engagement escreve (watch_dispatched, watch_read, watch_expired, reply_received, comment_gone).';
comment on column public.ob_li_engagements.lead_replied_at is
  'Horario da PRIMEIRA resposta do lead ao nosso comentario (o `date` da Unipile, limitado entre done_at e o momento da leitura). LGPD: o texto da resposta nao e gravado em tabela nenhuma.';
comment on column public.ob_li_engagements.reply_notified_at is
  'Reivindicacao do aviso no Discord (reply_claim), gravada ANTES do POST e desfeita (reply_unclaim) se o Discord recusar: entrega unica (#82, #95). Aviso que nao sai no prazo ou de lead com opt-out fica nulo e carimbado em payload.aviso_abandonado (reply_abandoned).';
comment on column public.ob_li_engagements.comment_gone_at is
  'A leitura da thread achou o comentario ou o post fora do ar (404 resource_not_found / 422 invalid_post). Encerra o acompanhamento.';

-- -----------------------------------------------------------------------------
-- 3) ob_li_record_engagement v4 - O UNICO ESCRITOR DO LEDGER (#16)
-- -----------------------------------------------------------------------------
-- Tudo o que o 019 e o 024 garantem continua valendo. O que a v3/v4 acrescenta:
--
-- (E) AGENDA NA TRANSICAO done DE COMENTARIO. watch_until = done_at + 14 dias e
--     next_watch_at = done_at + 2 h. `watch_until` e `next_watch_at` SAIRAM da lista de
--     chaves do patch: a agenda e da funcao, e nenhum chamador a forja.
--
-- (F) OITO TRANSICOES DE ACOMPANHAMENTO. Nao mudam o status: valem so para COMENTARIO em
--     `done` com comment_id, e o que nao se aplica ao estado da linha e no-op com motivo
--     (a regra da transicao repetida). Quem decide QUANDO chamar e o chamador, como no resto
--     do motor; o escritor valida o estado e escreve.
--       watch_dispatched  o cron reservou a leitura da checagem devida: next_watch_at vai para
--                         o proximo horario da agenda DEPOIS de agora. Checagens que passaram
--                         juntas (fim de semana) viram UMA leitura. Sem proximo horario (era a
--                         ULTIMA), a checagem fica devida de novo em 1 h, no maximo 2 vezes, e
--                         so a leitura provada a encerra; na terceira, sem retentativa, encerra
--                         como sem_leitura_provada (review M1).
--       watch_read        a edge leu a thread INTEIRA e o lead nao respondeu: carimba a leitura
--                         provada e, se nao resta horario na agenda, encerra (agenda_cumprida).
--       watch_expired     {motivo?: prazo|opt_out} o cron desistiu: next_watch_at = null.
--       reply_received    {reply_comment_id, lead_replied_at?}: a PRIMEIRA resposta do lead.
--                         Encerra a agenda e grava li_comment_reply_received. So ids e horario.
--       reply_claim       reply_notified_at = now(), ANTES do POST ao Discord. Ja reivindicado
--                         ou abandonado = no-op, e quem recebe o no-op nao posta.
--       reply_unclaim     reply_notified_at = null: o Discord recusou esse aviso.
--       reply_abandoned   {motivo?: prazo|opt_out} o aviso nao sai mais: carimba
--                         aviso_abandonado, e o cron para de tentar (review m1, decisao 12).
--       comment_gone      comment_gone_at = now(): o comentario ou o post saiu do ar.
--
-- (G) CARIMBOS: os da agenda e do aviso entram na lista dos que o patch nao escreve e
--     nenhuma transicao apaga, e a truncagem de 2 KB preserva TODOS. watch_despachos conta o
--     que o cron DISPAROU; watch_leituras_provadas, o que a edge leu de verdade.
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
  c_end_motives constant text[] := array['prazo','opt_out'];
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

  -- (E) a agenda do acompanhamento nasce com o comentario publicado (RF-39).
  if v_target = 'done' and v_new.action = 'comment' then
    v_new.watch_until   := v_new.done_at + c_watch_offsets[array_upper(c_watch_offsets, 1)];
    v_new.next_watch_at := v_new.done_at + c_watch_offsets[1];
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

comment on function public.ob_li_record_engagement(uuid, text, jsonb) is
'Escritor UNICO do ledger ob_li_engagements (#16), inclusive na criacao da linha (p_engagement_id null -> ready|queued|skipped|discarded). Aceita so as transicoes validas da maquina de estados; transicao repetida e NO-OP (e avisa em patch_ignorado); done nunca e rebaixado (no-op, nao excecao); trunca o payload em vez de deixar o CHECK derrubar a escrita, preservando os carimbos da funcao; e grava o evento em ob_activities na MESMA transacao (li_profile_visited, li_post_liked, li_post_commented, li_comment_uncertain, li_engage_failed, li_comment_reply_received). Chave desconhecida no patch levanta excecao. IMUTAVEIS depois de criada a linha: action, campanha, matricula, passo e lead; conta e post_id so podem ser DEFINIDOS a partir de null (RF-27). Para COMENTARIO, discarded/skipped so valem antes da reserva, e uncertain so existe para comentario. v2 (tarefa 4.0): requeue com `adiamento` grava li_engage_deferred e a trava do dia; reconcile_miss conta as buscas; uncertain carimba incerto_desde. v3/v4 (tarefa 6.0 e seu review): a transicao done de comentario agenda o acompanhamento (watch_until = done_at + 14 dias, next_watch_at = done_at + 2 h), e watch_until/next_watch_at sairam do patch; oito transicoes de acompanhamento, so para comentario done com comment_id e sem mudar o status: watch_dispatched (proxima checagem da agenda +2 h, 6 h, 1, 2, 4, 7, 10, 14 dias; a ultima volta em 1 h, no maximo 2 vezes, ate uma leitura provada), watch_read (leitura provada sem resposta; depois do ultimo horario encerra como agenda_cumprida), watch_expired {motivo prazo|opt_out}, reply_received {reply_comment_id, lead_replied_at} (encerra e grava li_comment_reply_received, so ids e horario), reply_claim / reply_unclaim (entrega unica do aviso no Discord), reply_abandoned {motivo prazo|opt_out} (o aviso nao sai mais) e comment_gone. O que nao se aplica ao estado da linha e no-op com motivo.';

revoke all on function public.ob_li_record_engagement(uuid, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.ob_li_record_engagement(uuid, text, jsonb) to service_role;

-- -----------------------------------------------------------------------------
-- 4) ob_li_comment_watch - a funcao do cron
-- -----------------------------------------------------------------------------
-- Decide QUANDO ler; o escritor unico decide o que a leitura muda na agenda, e a edge le.
--
-- DUAS FILAS, nesta ordem:
--   a) AVISOS PENDENTES: resposta registrada, reply_notified_at nulo (o Discord recusou) e nao
--      abandonado. A retentativa RELE a thread (o texto nao fica guardado), e so em mercado com
--      webhook: sem canal, ler seria gastar leitura da conta a toa. Comentario sumido ou conta
--      inativa: o texto nao da mais para reler, e o aviso sai SEM ele, sem reservar leitura e sem
--      olhar a janela (review m1). 3 dias depois de a resposta ser registrada, o aviso e
--      abandonado com carimbo (reply_abandoned prazo).
--   b) CHECAGENS DEVIDAS: next_watch_at <= now(), sem resposta e com o comentario no ar.
--      Mais de 3 dias depois do watch_until, o cron desiste (watch_expired prazo): a conta passou
--      o prazo inteiro inativa, fora da janela ou sem token.
--
-- OPT-OUT (decisao 12, da Karime, 2026-09-17): lead no ob_lead_opt_out() encerra a checagem
-- (watch_expired opt_out) e abandona o aviso pendente (reply_abandoned opt_out). Nenhuma leitura
-- nova da thread e nenhum aviso com o texto de quem pediu parada.
--
-- PARA CADA ITEM QUE LE: janela DA CONTA aberta (ob_li_in_window, #54) -> no maximo 10 itens por
-- conta por execucao (= WATCH_MAX_IDS da edge) -> reserva UMA leitura (ob_li_reserve_read, #61).
-- Sem token, conta inativa ou janela fechada: a checagem continua devida, nada muda. Reservou: a
-- checagem vira watch_dispatched (a agenda avanca) e o id entra no lote da conta.
--
-- O LOTE (p_batch) CONTA SO O QUE SAI (review m2). Antes, o LIMIT contava toda linha varrida, e 49
-- checagens de um mercado fechado seguravam a checagem devida de uma conta aberta. A varredura
-- tem teto proprio (1000 por fila).
--
-- UMA CHAMADA POR CONTA ({action:"watch", engagement_ids}): as leituras da mesma conta saem em
-- sequencia dentro da edge, e nao juntas no estouro do pg_net.
--
-- NAO olha o status da campanha nem a chave li_engagement_steps: o comentario ja e publico, e
-- ler a thread nao e ato no LinkedIn. A parada deste acompanhamento e
-- cron.unschedule('ob_li_comment_watch'); a de uma conta, li_senders.active = false.
--
-- DRY-RUN (#55): a mesma classificacao, sem escrita, sem trava de linha nem consultiva, sem
-- pg_net e sem reserva. Confere o segredo, como o real. A reserva vira projecao da regra do
-- ob_li_reserve_read, ACUMULADA por conta dentro da execucao (o real consome um token por item).
-- Difere do real so com linha travada por outra transacao (o real pula, o dry-run conta) e com
-- outra execucao real em curso (o real para, o dry-run nao ve a trava).
create or replace function public.ob_li_comment_watch(
  p_batch   integer default 50,
  p_dry_run boolean default true
) returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $fn$
declare
  c_edge_url        constant text     := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage';
  -- a edge para tudo aos 140 s (WATCH_WALL_MS); o pg_net espera um pouco mais
  c_http_timeout_ms constant int      := 150000;
  c_grace           constant interval := interval '3 days';
  c_notify_window   constant interval := interval '3 days';
  -- = WATCH_MAX_IDS da edge
  c_per_account     constant int      := 10;
  -- teto de VARREDURA por fila; o lote conta so o que sai
  c_scan_max        constant int      := 1000;

  v_now     timestamptz := now();
  v_dry     boolean := coalesce(p_dry_run, true);
  v_batch   int := greatest(coalesce(p_batch, 50), 0);
  v_secret  text;
  v_secret_err text;
  v_sql     text;
  r         record;
  v_verdict text;
  v_used    jsonb := '{}'::jsonb;    -- itens no lote, por conta
  v_reads   jsonb := '{}'::jsonb;    -- leituras reservadas, por conta
  v_lotes   jsonb := '{}'::jsonb;    -- conta -> [engagement_id]
  v_lote    int := 0;
  v_n_used  int;
  v_n_read  int;
  v_no_read boolean;
  v_opt_out boolean;
  v_kind    text;
  v_res     jsonb;
  v_acc     text;
  v_ids     jsonb;
  v_c       jsonb := jsonb_build_object(
                'candidatas', 0, 'avisos', 0, 'avisos_sem_leitura', 0, 'checagens', 0,
                'expiradas', 0, 'avisos_abandonados', 0, 'opt_out', 0,
                'fora_da_janela', 0, 'limite_por_conta', 0, 'sem_token_de_leitura', 0,
                'conta_indisponivel', 0, 'aviso_sem_webhook', 0, 'nao_devida', 0, 'chamadas', 0);
begin
  -- O segredo antes de qualquer reserva, NOS DOIS MODOS: sem ele nada sai e nenhum token se
  -- gasta, e o dry-run diz isso em vez de mostrar chamadas que nao aconteceriam (review m5).
  -- Ausente e falha de leitura sao coisas diferentes, e o retorno diz qual foi.
  begin
    select s.decrypted_secret into v_secret
      from vault.decrypted_secrets s where s.name = 'LI_PUSH_SECRET' limit 1;
    if coalesce(v_secret, '') = '' then
      v_secret_err := 'secret_ausente';
    end if;
  exception when others then
    v_secret := null;
    v_secret_err := 'secret_lookup_failed:' || sqlstate;
  end;
  if v_secret_err is not null then
    if not v_dry then
      raise warning 'ob_li_comment_watch: %; nenhuma leitura reservada', v_secret_err;
    end if;
    return jsonb_build_object('ok', false, 'dry_run', v_dry, 'motivo', v_secret_err);
  end if;

  -- Duas execucoes ao mesmo tempo (cron atrasado + chamada manual) nao leem a mesma thread. O
  -- dry-run nao pega a trava: ela barraria o real por nada.
  if not v_dry and not pg_try_advisory_xact_lock(hashtext('ob_li_comment_watch')) then
    return jsonb_build_object('ok', true, 'dry_run', false, 'motivo', 'outra_execucao_em_curso');
  end if;

  for v_sql in
    select q from unnest(array[
      -- a) avisos pendentes, inclusive os vencidos (que saem abandonados, com carimbo)
      $q$select e.id, e.unipile_account_id, e.lead_id, 'aviso'::text as fila, e.watch_until, e.comment_gone_at,
                coalesce((e.payload->>'resposta_detectada_em')::timestamptz, e.lead_replied_at) as detectada_em,
                s.active, coalesce(public.ob_li_in_window(e.unipile_account_id), false) as janela,
                coalesce(btrim(mc.discord_webhook_url), '') <> '' as tem_webhook,
                s.read_tokens, s.read_tokens_max, s.read_refill_per_hour, s.read_tokens_refilled_at
           from public.ob_li_engagements e
           left join public.li_senders s on s.unipile_account_id = e.unipile_account_id
           left join public.li_market_config mc on mc.market = lower(s.market)
          where e.action = 'comment' and e.status = 'done' and e.comment_id is not null
            and e.lead_replied_at is not null and e.reply_notified_at is null
            and not (e.payload ? 'aviso_abandonado')
          order by e.lead_replied_at
          limit $2$q$,
      -- b) checagens devidas
      $q$select e.id, e.unipile_account_id, e.lead_id, 'checagem'::text as fila, e.watch_until, e.comment_gone_at,
                null::timestamptz as detectada_em,
                s.active, coalesce(public.ob_li_in_window(e.unipile_account_id), false) as janela,
                true as tem_webhook,
                s.read_tokens, s.read_tokens_max, s.read_refill_per_hour, s.read_tokens_refilled_at
           from public.ob_li_engagements e
           left join public.li_senders s on s.unipile_account_id = e.unipile_account_id
          where e.action = 'comment' and e.status = 'done' and e.comment_id is not null
            and e.lead_replied_at is null and e.comment_gone_at is null
            and e.next_watch_at is not null and e.next_watch_at <= $1
          order by e.next_watch_at
          limit $2$q$]) q
  loop
    exit when v_lote >= v_batch;
    -- a trava das linhas so no modo real; o dry-run nao segura nada
    if not v_dry then
      v_sql := v_sql || ' for update of e skip locked';
    end if;

    for r in execute v_sql using v_now, c_scan_max loop
      exit when v_lote >= v_batch;
      v_c := jsonb_set(v_c, '{candidatas}', to_jsonb((v_c->>'candidatas')::int + 1));
      v_kind := null;
      v_opt_out := exists (select 1 from public.ob_lead_opt_out(array[r.lead_id]));

      if r.fila = 'aviso' then
        if v_opt_out then
          v_kind := 'opt_out';
          if not v_dry then
            v_res := public.ob_li_record_engagement(r.id, 'reply_abandoned', '{"motivo":"opt_out"}'::jsonb);
          end if;
        elsif v_now >= r.detectada_em + c_notify_window then
          v_kind := 'avisos_abandonados';
          if not v_dry then
            v_res := public.ob_li_record_engagement(r.id, 'reply_abandoned', '{"motivo":"prazo"}'::jsonb);
          end if;
        elsif not r.tem_webhook then
          v_kind := 'aviso_sem_webhook';
        end if;
        v_no_read := r.comment_gone_at is not null or r.active is not true;
      else
        if v_opt_out then
          v_kind := 'opt_out';
          if not v_dry then
            v_res := public.ob_li_record_engagement(r.id, 'watch_expired', '{"motivo":"opt_out"}'::jsonb);
          end if;
        elsif v_now >= r.watch_until + c_grace then
          v_kind := 'expiradas';
          if not v_dry then
            v_res := public.ob_li_record_engagement(r.id, 'watch_expired', '{"motivo":"prazo"}'::jsonb);
          end if;
        end if;
        v_no_read := false;
      end if;
      if v_kind is not null then
        v_c := jsonb_set(v_c, array[v_kind], to_jsonb((v_c->>v_kind)::int + 1));
        continue;
      end if;

      if not v_no_read and not r.janela then
        v_c := jsonb_set(v_c, '{fora_da_janela}', to_jsonb((v_c->>'fora_da_janela')::int + 1));
        continue;
      end if;

      v_n_used := coalesce((v_used->>r.unipile_account_id)::int, 0);
      if v_n_used >= c_per_account then
        v_c := jsonb_set(v_c, '{limite_por_conta}', to_jsonb((v_c->>'limite_por_conta')::int + 1));
        continue;
      end if;

      v_n_read := coalesce((v_reads->>r.unipile_account_id)::int, 0);
      if v_no_read then
        v_verdict := 'ok';
      elsif v_dry then
        -- a regra do ob_li_reserve_read, sem escrever, descontando o que esta execucao ja reservou
        v_verdict := case
                       when r.active is null then 'not_found'
                       when not r.active then 'inactive'
                       when least(coalesce(r.read_tokens_max, 20),
                                  coalesce(r.read_tokens, 0)
                                  + extract(epoch from (v_now - coalesce(r.read_tokens_refilled_at, v_now)))
                                    * coalesce(r.read_refill_per_hour, 60) / 3600.0) - v_n_read >= 1 then 'ok'
                       else 'interval'
                     end;
      else
        v_verdict := public.ob_li_reserve_read(r.unipile_account_id);
      end if;

      if v_verdict = 'interval' then
        -- #61: falta de token se resolve em minutos; a checagem continua devida.
        v_c := jsonb_set(v_c, '{sem_token_de_leitura}', to_jsonb((v_c->>'sem_token_de_leitura')::int + 1));
        continue;
      elsif v_verdict <> 'ok' then
        v_c := jsonb_set(v_c, '{conta_indisponivel}', to_jsonb((v_c->>'conta_indisponivel')::int + 1));
        continue;
      end if;

      v_used := jsonb_set(v_used, array[r.unipile_account_id], to_jsonb(v_n_used + 1));
      if not v_no_read then
        v_reads := jsonb_set(v_reads, array[r.unipile_account_id], to_jsonb(v_n_read + 1));
      end if;

      if r.fila = 'checagem' and not v_dry then
        v_res := public.ob_li_record_engagement(r.id, 'watch_dispatched', '{}'::jsonb);
        if (v_res->>'noop')::boolean then
          -- nao acontece com a linha travada; se acontecer, a leitura reservada nao e usada
          v_c := jsonb_set(v_c, '{nao_devida}', to_jsonb((v_c->>'nao_devida')::int + 1));
          continue;
        end if;
      end if;

      v_lotes := jsonb_set(v_lotes, array[r.unipile_account_id],
                           coalesce(v_lotes->r.unipile_account_id, '[]'::jsonb) || to_jsonb(r.id::text));
      v_lote := v_lote + 1;
      v_kind := case when r.fila = 'checagem' then 'checagens'
                     when v_no_read then 'avisos_sem_leitura'
                     else 'avisos' end;
      v_c := jsonb_set(v_c, array[v_kind], to_jsonb((v_c->>v_kind)::int + 1));
    end loop;
  end loop;

  -- uma chamada por conta
  for v_acc, v_ids in select key, value from jsonb_each(v_lotes) loop
    if not v_dry then
      perform net.http_post(
        url                  := c_edge_url,
        body                 := jsonb_build_object('action', 'watch', 'engagement_ids', v_ids),
        params               := '{}'::jsonb,
        headers              := jsonb_build_object('Content-Type', 'application/json', 'x-li-secret', v_secret),
        timeout_milliseconds := c_http_timeout_ms);
    end if;
    v_c := jsonb_set(v_c, '{chamadas}', to_jsonb((v_c->>'chamadas')::int + 1));
  end loop;

  return jsonb_build_object('ok', true, 'dry_run', v_dry) || v_c;
end;
$fn$;

comment on function public.ob_li_comment_watch(integer, boolean) is
'Cron do acompanhamento das respostas aos comentarios (tarefa 6.0, RF-39/RF-40), agendado como ob_li_comment_watch em 37 * * * *. Duas filas: avisos pendentes (resposta registrada, Discord recusou; retentativa rele a thread, so em mercado com webhook; comentario sumido ou conta inativa saem sem reler; 3 dias depois da resposta o aviso e abandonado com carimbo) e checagens devidas (next_watch_at <= now(); desiste com watch_expired 3 dias depois do watch_until). Opt-out do lead (ob_lead_opt_out) encerra a checagem e abandona o aviso, sem ler (decisao 12). Por item que le: janela DA conta aberta, no maximo 10 por conta por execucao, e UMA leitura reservada (ob_li_reserve_read); sem token, conta inativa ou janela fechada mantem a checagem devida. O lote (p_batch) conta so o que sai. Checagem reservada vira watch_dispatched e entra no lote da conta; uma chamada por conta a edge ob-li-engage {action:"watch", engagement_ids}. Nao olha status de campanha nem a chave: ler a thread nao e ato no LinkedIn. Devolve os contadores. Dry-run: mesma classificacao e mesma conferencia do segredo, sem escrita, sem trava, sem pg_net e sem reserva (projecao acumulada por conta). Parada: cron.unschedule(''ob_li_comment_watch'').';

revoke all on function public.ob_li_comment_watch(integer, boolean) from public, anon, authenticated;
grant execute on function public.ob_li_comment_watch(integer, boolean) to service_role;

-- -----------------------------------------------------------------------------
-- 5) Prova, depois dos grants (molde do #132): atributos, grants, corpos e template.
-- -----------------------------------------------------------------------------
do $proof$
declare
  v_fn  text;
  v_bad text;
  v_md5 text;
begin
  foreach v_fn in array array['public.ob_li_record_engagement(uuid, text, jsonb)',
                              'public.ob_li_comment_watch(integer, boolean)'] loop
    select case
             when p.oid is null then 'nao existe'
             when not p.prosecdef then 'nao e security definer'
             when p.provolatile <> 'v' then 'volatilidade ' || p.provolatile::text
             when p.proconfig is distinct from array['search_path=public, pg_temp'] then
               'search_path ' || coalesce(array_to_string(p.proconfig, ','), '(nulo)')
             when has_function_privilege('anon', p.oid, 'execute') then 'anon executa'
             when has_function_privilege('authenticated', p.oid, 'execute') then 'authenticated executa'
             when not has_function_privilege('service_role', p.oid, 'execute') then 'service_role nao executa'
           end
      into v_bad
      from (select to_regprocedure(v_fn) as oid) r
      left join pg_proc p on p.oid = r.oid;
    if v_bad is not null then
      raise exception '029: prova falhou em %: %', v_fn, v_bad;
    end if;
  end loop;

  select md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')))
    into v_md5 from pg_proc p
   where p.oid = to_regprocedure('public.ob_li_record_engagement(uuid, text, jsonb)');
  if v_md5 is distinct from '5b6e81ffb79d3387fecc36872d353edc' then
    raise exception '029: prova falhou: o escritor aplicado nao e o deste arquivo (md5 normalizado %)', v_md5;
  end if;
  select md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')))
    into v_md5 from pg_proc p
   where p.oid = to_regprocedure('public.ob_li_comment_watch(integer, boolean)');
  if v_md5 is distinct from '1fe63368bdc2bc304deab412d478da94' then
    raise exception '029: prova falhou: ob_li_comment_watch aplicada nao e a deste arquivo (md5 normalizado %)', v_md5;
  end if;

  select string_agg(market, ',' order by market) into v_bad
    from public.li_market_config
   where market in ('br','us')
     and (discord_template_comment is null
          or discord_template_comment not like '%{text}%'
          or discord_template_comment not like '%{senderText}%'
          or discord_template_comment not like '%{postUrl}%');
  if v_bad is not null then
    raise exception '029: prova falhou: template de aviso ausente ou incompleto em %', v_bad;
  end if;
end
$proof$;
