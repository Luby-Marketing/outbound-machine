-- =============================================================================
-- ob_eng_record_action  |  Tarefa 3.0  -  escrita ATOMICA do resultado de uma acao
--
-- POR QUE UMA RPC E NAO 3 CHAMADAS supabase-js NA EDGE:
--   o CLAUDE.md exige gravar o post_id "atomicamente no sucesso da reacao" -
--   linha perdida = reacao viva no LinkedIn que ninguem consegue mais desfazer.
--   Pelo PostgREST cada tabela e um HTTP separado: se a edge grava o ledger e
--   morre antes de atualizar o contador, o estado fica torto. Aqui ledger +
--   contador do target + evento append-only saem na MESMA transacao.
--   Tambem e onde o CLAUDE.md manda a regra de negocio morar (plpgsql), com a
--   edge como adaptador fino.
--
-- Usada pela edge unipile-push (react/unreact) e, na 4.0, pela ob-eng-scan-posts
-- (outcome 'screened_out'), para nao existirem dois caminhos de escrita do ledger.
--
-- APLICADO em 2026-09-09 como ob_eng_record_action_v1 e, apos o review,
-- ob_eng_record_action_v2 (M-4 undone orfao, M-1 corrida do contador, M-3 payload
-- truncado). Este arquivo ja reflete a v2 - aplicar so ele num banco novo basta.
-- =============================================================================

create or replace function public.ob_eng_record_action(
  p_routine_id     uuid,
  p_target_id      uuid,
  p_lead_id        uuid,
  p_account_id     text,
  p_post_id        text,
  p_outcome        text,                       -- reacted | undone | failed | screened_out
  p_reaction_type  text    default null,
  p_post_url       text    default null,
  p_post_summary   text    default null,
  p_error_reason   text    default null,       -- detalhe tecnico, vai no ledger
  p_target_error   text    default null,       -- sentinela p/ ob_eng_targets.error_reason
  p_screen_safe    boolean default null,
  p_screen_reason  text    default null,
  p_payload        jsonb   default '{}'::jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_now      timestamptz := now();
  v_tz       text;
  v_prev     text;
  v_id       uuid;
  v_status   text;
  v_counted  boolean := false;
  v_event    text;
  v_event_id uuid;
  v_payload  jsonb;
  v_done     int;
begin
  if p_outcome not in ('reacted','undone','failed','screened_out') then
    raise exception 'ob_eng_record_action: p_outcome invalido: %', p_outcome
      using errcode = '22023';
  end if;

  -- Fuso do mercado DA CONTA (nao o da rotina): o teto do Unipile e por conta.
  -- Mesmo criterio de ob_eng_health.accounts_usage e de ob_li_budget.
  select coalesce(mc.business_tz, 'America/New_York') into v_tz
    from public.li_senders s
    left join public.li_market_config mc on mc.market = lower(s.market)
   where s.unipile_account_id = p_account_id;
  v_tz := coalesce(v_tz, 'America/New_York');

  select status into v_prev
    from public.ob_eng_actions
   where target_id = p_target_id and post_id = p_post_id;

  -- M-4: desfazer e REVERSAO - so existe sobre uma reacao registrada. Sem esta
  -- guarda um 'undone' orfao fabricava reacted_at: consumia daily_react_cap de uma
  -- conta viva (a view conta reacted+undone) e bloqueava o react daquele post para
  -- sempre. A invariante mora AQUI porque o contrato #16 declara esta RPC como o
  -- unico caminho de escrita do ledger - a 4.0/6.0 herdam a garantia.
  if p_outcome = 'undone' and v_prev is null then
    raise exception 'ob_eng_record_action: undone sem reacao registrada (target=%, post=%)',
      p_target_id, p_post_id using errcode = '22023';
  end if;

  -- ---------------------------------------------------------------------------
  -- Ledger. UPSERT, nunca INSERT puro: o UNIQUE(target_id,post_id) e o guarda de
  -- idempotencia, entao revarrer/re-tentar o mesmo post atualiza a linha.
  -- ---------------------------------------------------------------------------
  insert into public.ob_eng_actions as a (
    routine_id, target_id, lead_id, unipile_account_id, post_id, post_url,
    post_summary, reaction_type, status, screen_safe, screen_reason,
    reacted_at, undone_at, error_reason
  ) values (
    p_routine_id, p_target_id, p_lead_id, p_account_id, p_post_id, p_post_url,
    p_post_summary, p_reaction_type, p_outcome, p_screen_safe, p_screen_reason,
    case when p_outcome in ('reacted','undone') then v_now end,
    case when p_outcome = 'undone' then v_now end,
    case when p_outcome in ('reacted','undone') then null else p_error_reason end
  )
  on conflict (target_id, post_id) do update set
    -- NUNCA rebaixar uma reacao viva. Um 'failed' que chegue depois de 'reacted'
    -- apagaria a unica prova de que existe curtida a desfazer no LinkedIn.
    status = case
               when a.status in ('reacted','undone') and p_outcome in ('failed','screened_out')
                 then a.status
               else p_outcome
             end,
    -- preserva o instante original da reacao (o CHECK exige reacted_at em
    -- 'undone', e o teto diario conta por reacted_at - re-carimbar mudaria o dia)
    reacted_at = coalesce(a.reacted_at,
                          case when p_outcome in ('reacted','undone') then v_now end),
    undone_at  = case when p_outcome = 'undone' then coalesce(a.undone_at, v_now)
                      else a.undone_at end,
    -- sucesso limpa o erro anterior; falha nao apaga detalhe ja gravado
    error_reason = case when p_outcome in ('reacted','undone') then null
                        else coalesce(p_error_reason, a.error_reason) end,
    unipile_account_id = coalesce(p_account_id,    a.unipile_account_id),
    reaction_type      = coalesce(p_reaction_type, a.reaction_type),
    post_url           = coalesce(p_post_url,      a.post_url),
    post_summary       = coalesce(p_post_summary,  a.post_summary),
    screen_safe        = coalesce(p_screen_safe,   a.screen_safe),
    screen_reason      = coalesce(p_screen_reason, a.screen_reason)
  returning a.id, a.status into v_id, v_status;

  -- Conta a reacao no teto por lead so na TRANSICAO para 'reacted'. Re-tentar o
  -- mesmo post nao pode inflar reactions_done (o teto por lead do RF-05 e sobre
  -- posts distintos, nao sobre tentativas).
  v_counted := (p_outcome = 'reacted' and (v_prev is null or v_prev not in ('reacted','undone')));

  -- ---------------------------------------------------------------------------
  -- Target: contador, dia da ultima reacao e sentinela de erro.
  --
  -- M-1: o contador e DERIVADO do ledger, nao incrementado. Incrementar a partir do
  -- SELECT de v_prev era corrida: em READ COMMITTED duas chamadas concorrentes para o
  -- mesmo post liam "sem linha", o UNIQUE colapsava o ledger em 1 linha, e ambas
  -- somavam 1 - o teto por lead (RF-05) esgotava antes da hora. Contar depois do
  -- upsert e exato: as transacoes ja se serializaram na linha do ledger.
  -- ---------------------------------------------------------------------------
  select count(*) into v_done
    from public.ob_eng_actions x
   where x.target_id = p_target_id and x.status in ('reacted','undone');

  update public.ob_eng_targets t set
    reactions_done  = v_done,
    last_reacted_on = case when p_outcome = 'reacted'
                             then (v_now at time zone v_tz)::date
                           else t.last_reacted_on end,
    -- RF-15 + contrato #4 do README: sucesso LIMPA a sentinela. Sem isto o lead
    -- que estava 'no_posts' e voltou a publicar fica em leads_no_post para sempre.
    error_reason    = case when p_outcome in ('reacted','undone') then null
                           when p_target_error is not null       then p_target_error
                           else t.error_reason end
  where t.id = p_target_id;

  -- ---------------------------------------------------------------------------
  -- Evento append-only. E a UNICA fonte historica de falha: o ledger acima e
  -- reescrito no retry, entao um 'failed' que vira 'reacted' some de la.
  -- ---------------------------------------------------------------------------
  v_event := case p_outcome
               when 'reacted'      then 'li_post_reacted'
               when 'undone'       then 'li_reaction_undone'
               when 'failed'       then 'li_react_failed'
               when 'screened_out' then 'li_post_screened'
             end;

  -- M-3: o log NUNCA pode derrubar o ledger. Se o payload estourar o CHECK de 2048
  -- da 004, a transacao inteira abortaria e a linha do ledger sumiria - um CHECK de
  -- LOGGING destruindo a prova da reacao. Trunca; o CHECK fica so como rede contra
  -- INSERT direto na tabela.
  v_payload := coalesce(p_payload, '{}'::jsonb)
    || jsonb_strip_nulls(jsonb_build_object(
         'outcome',       p_outcome,
         'reaction_type', p_reaction_type,
         'error_reason',  p_error_reason,
         'counted',       v_counted));
  if char_length(v_payload::text) > 2048 then
    v_payload := jsonb_build_object(
      'outcome', p_outcome, 'truncated', true,
      'error_reason', left(coalesce(p_error_reason,''), 200));
  end if;

  insert into public.ob_eng_events (
    routine_id, target_id, lead_id, action_id, unipile_account_id,
    event_type, post_id, payload
  ) values (
    p_routine_id, p_target_id, p_lead_id, v_id, p_account_id,
    v_event, p_post_id, v_payload
  )
  returning id into v_event_id;

  return jsonb_build_object(
    'ok',            true,
    'action_id',     v_id,
    'status',        v_status,
    'counted',       v_counted,
    'reactions_done', v_done,
    'event_id',      v_event_id,
    'previous',      v_prev,
    'business_tz',   v_tz);
end;
$$;

comment on function public.ob_eng_record_action is
  'Grava ATOMICAMENTE o resultado de uma acao de engajamento: upsert no ledger '
  'ob_eng_actions + contador/sentinela do target + evento append-only em '
  'ob_eng_events. Caminho UNICO de escrita do ledger (edge unipile-push react/unreact; '
  'ob-eng-scan-posts com screened_out). Invariantes: nunca rebaixa reacted/undone para '
  'failed; recusa undone sem reacao registrada; reactions_done e derivado do ledger '
  '(imune a corrida); payload do evento e truncado em vez de abortar a transacao.';

-- SECURITY DEFINER que escreve no ledger: so o service_role (as edges) chama.
revoke all on function public.ob_eng_record_action(
  uuid, uuid, uuid, text, text, text, text, text, text, text, text, boolean, text, jsonb
) from public, anon, authenticated;

grant execute on function public.ob_eng_record_action(
  uuid, uuid, uuid, text, text, text, text, text, text, text, text, boolean, text, jsonb
) to service_role;
