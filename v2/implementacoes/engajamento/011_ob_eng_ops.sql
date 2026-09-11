-- =============================================================================
-- ob_eng_ops  |  Tarefa 7.0  -  RPCs de operação: parar, editar e status
--
-- As RPCs que a skill /engajamento (9.0) chama por baixo. Elas SÃO a API: não há
-- tier de serviço e não há UI — quem fala com o usuário é a skill, e ela só sabe
-- o que estes retornos contam. Por isso todo retorno é jsonb com chaves em pt-BR,
-- no molde do ob_eng_load_targets, e toda recusa vem com `motivo` legível em vez
-- de estourar: recusa é situação de NEGÓCIO e a skill precisa explicá-la. A única
-- exceção é rotina inexistente, que é engano do chamador (22023), como na 5.0.
--
-- O que esta tarefa NÃO entrega, e não por esquecimento:
--
--   ob_eng_undo NÃO EXISTE e não pode existir. O RF-11 saiu do escopo do v1 em
--   2026-09-09 (contrato #15): a instância Unipile do motor não tem rota de
--   remoção de reação — onze formas testadas contra uma curtida real. Marcar
--   'undone' sem confirmação do provedor seria MENTIRA no ledger: 'undone' tem de
--   significar "saiu do LinkedIn", nunca "pedimos que saísse". O status 'undone' e
--   a coluna undone_at ficam reservados no banco, e nada aqui os escreve. O
--   substituto é o bloco `detalhe_por_lead` do ob_eng_status: a lista exata de
--   post_url para remoção MANUAL no LinkedIn.
--
-- Nenhuma delas chama a edge de alerta — só gravam o evento de ciclo de vida em
-- ob_alert_log, exatamente como a 6.0 fez no contrato #49. O modo de evento da
-- ob-engine-alert é entrega da 8.0; depender de um endpoint que ainda não existe
-- enfileiraria 404 a cada gesto do usuário.
--
-- Aplicado em 2026-09-10. Testes: 011_ob_eng_ops.test.sql (rodam no próprio banco).
-- =============================================================================


-- =============================================================================
-- ob_eng_lifecycle_log — o registro de ciclo de vida, em UM lugar só
-- =============================================================================
-- Uma função e não quatro cópias do mesmo insert, pela lição do contrato #53: duas
-- cópias do mesmo critério divergem com o tempo. A forma é a que a 6.0 fixou —
-- transition='fired' (one-shot; open/recover são do reconcile, que é a outra
-- faixa), severity='info', alert_key='eng_lifecycle:<evento>:<routine_id>'.
--
-- CONTRATO PARA A 8.0: os eventos gravados aqui são `activated`, `paused`,
-- `stopped` e `edited`; o `completed` continua vindo do ob_eng_tick (RF-13). Os
-- quatro da lista da 8.3 (iniciar/pausar/parar/encerrar) são, nesta ordem,
-- activated/paused/stopped/completed. O `edited` é AUDITORIA e sai em toda edição
-- — postá-lo no Discord viraria spam a cada ajuste de duração. A 8.0 tem de
-- decidir isso EXPLICITAMENTE (a lição do contrato #33), não por omissão de um
-- `like 'eng_lifecycle:%'` que varre tudo.
--
-- ██ ATENÇÃO (2026-09-10): A DEFINIÇÃO ABAIXO ESTÁ SUPERSEDED PELA 8.0. ██
-- A 8.0 decidiu (não posta `edited`), DROPOU esta assinatura de 4 parâmetros e criou
-- uma de 5 — `p_source`, com default — que também avisa a edge `ob-engine-alert` por
-- pg_net. Reaplicar ESTE bloco isoladamente recria a sobrecarga de 4 parâmetros, e a
-- partir daí as cinco chamadas de 4 argumentos deste arquivo falham em runtime com
-- `function ob_eng_lifecycle_log(...) is not unique` — erro de RESOLUÇÃO, não de
-- sintaxe, então ele só aparece quando alguém pausa ou ativa uma rotina de verdade.
-- Se precisar reaplicar este arquivo, reaplique `012_ob_eng_alerts.sql` em seguida e
-- confira que sobrou só a versão de 5 parâmetros:
--   select pg_get_function_identity_arguments(oid) from pg_proc
--    where proname = 'ob_eng_lifecycle_log';
create or replace function public.ob_eng_lifecycle_log(
  p_routine_id uuid,
  p_evento     text,
  p_titulo     text,
  p_detalhe    text
) returns void
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
begin
  insert into public.ob_alert_log (transition, alert_key, severity, title, detail, source)
  values ('fired', 'eng_lifecycle:' || p_evento || ':' || p_routine_id::text, 'info',
          p_titulo, p_detalhe, 'ob_eng_ops');
end;
$fn$;

comment on function public.ob_eng_lifecycle_log(uuid, text, text, text) is
  'Grava um evento one-shot de ciclo de vida de rotina de engajamento em ob_alert_log '
  '(transition=fired, severity=info, alert_key=eng_lifecycle:<evento>:<routine_id>), no '
  'molde que o ob_eng_tick fixou no contrato #49. Eventos: activated, paused, stopped, '
  'edited (o completed vem do tick). NAO chama a edge de alerta - isso e entrega da 8.0.';

revoke all on function public.ob_eng_lifecycle_log(uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.ob_eng_lifecycle_log(uuid, text, text, text) to service_role;


-- =============================================================================
-- ob_eng_stop — parar a rotina (RF-10)
-- =============================================================================
-- Interrompe APENAS ações futuras. Não desfaz nada, não apaga nada, não toca no
-- ledger — e isso não é omissão, é o requisito: as reações já feitas permanecem
-- públicas e o v1 não tem como removê-las (contrato #15). É por isso que o retorno
-- carrega `reacoes_no_ar`: sem esse número a skill deixa o usuário deduzir que
-- parar reverte alguma coisa, que é exatamente o que o PRD proíbe.
--
-- Dois gestos, um estado cada, porque são decisões de negócio diferentes:
--
--   pausar   -> status='paused'    reversível (ob_eng_activate volta). É a parada
--                                  de emergência do CLAUDE.md, e o DEFAULT, pela
--                                  regra do contrato #47: argumento omitido tem de
--                                  ser o inerte, e o inerte aqui é o reversível.
--   encerrar -> status='completed' definitivo — o "parar/remover" do RF-10. A carga
--                                  de alvos passa a recusar (contrato #40) e o
--                                  caminho de volta é editar a duração.
--
-- O alert_key distingue os dois do `eng_lifecycle:completed:` que o tick escreve:
-- "o usuário parou" e "chegou ao fim do prazo" são fatos diferentes, e um relatório
-- que os confunde mente sobre o que aconteceu.
--
-- Os ALVOS não são tocados, de propósito. Marcá-los 'stopped' destruiria a
-- informação de quem estava ativo e tornaria o pause irreversível na prática — e o
-- tick já é escopado em rotina 'active' (contrato #58), então pausar já é silêncio
-- total sem precisar mexer em alvo nenhum.
create or replace function public.ob_eng_stop(
  p_routine_id uuid,
  p_dry_run    boolean default true,
  p_mode       text    default 'pausar'   -- #47: o omitido é o reversível
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  v_r           record;
  v_novo        text;
  v_reacted     int;
  v_leads_react int;
  v_alvos       int;
  v_em_voo      int;
  v_aplicou     boolean := false;
  v_avisos      jsonb   := '[]'::jsonb;
begin
  if p_mode is null or p_mode not in ('pausar', 'encerrar') then
    raise exception 'ob_eng_stop: p_mode invalido: % (use pausar ou encerrar)', p_mode
      using errcode = '22023';
  end if;

  -- for no key update só no real: o dry-run não escreve NADA (contrato #55) e não
  -- deve nem segurar a linha de uma rotina viva.
  if p_dry_run then
    select * into v_r from public.ob_eng_routines where id = p_routine_id;
  else
    select * into v_r from public.ob_eng_routines where id = p_routine_id for no key update;
  end if;

  if v_r.id is null then
    raise exception 'ob_eng_stop: rotina inexistente: %', p_routine_id
      using errcode = '22023';
  end if;

  v_novo := case p_mode when 'pausar' then 'paused' else 'completed' end;

  -- O número que a skill NÃO PODE esconder.
  select count(*)::int, count(distinct lead_id)::int
    into v_reacted, v_leads_react
    from public.ob_eng_actions
   where routine_id = p_routine_id and status = 'reacted';

  select count(*)::int into v_alvos
    from public.ob_eng_targets where routine_id = p_routine_id and status = 'active';

  -- O gotcha do pg_net virado em número: o que o tick já enfileirou DRENA depois do
  -- pause — a última linha de defesa é o unipile-push, que reconfere status antes de
  -- tocar o LinkedIn. Não dá para cancelar daqui, mas dá para dizer quantos alvos
  -- foram travados dentro da janela de reclaim (15 min), que é o melhor proxy de
  -- "disparo em voo". Dizer "parou" sem isso seria prometer um silêncio instantâneo
  -- que o motor não tem.
  select count(*)::int into v_em_voo
    from public.ob_eng_targets
   where routine_id = p_routine_id
     and locked_at is not null
     and locked_at > now() - interval '15 minutes';

  -- Já está no estado pedido: no-op idempotente, sem evento duplicado.
  if v_r.status = v_novo then
    return jsonb_build_object(
      'ok', true, 'dry_run', p_dry_run, 'aplicou', false, 'ja_estava', true,
      'modo', p_mode, 'routine_id', p_routine_id, 'routine_name', v_r.name,
      'status_antes', v_r.status, 'status_depois', v_r.status,
      'alvos_ativos', v_alvos,
      'reacoes_no_ar', v_reacted, 'leads_com_reacao', v_leads_react,
      'disparos_possivelmente_em_voo', v_em_voo,
      'reversivel', (v_novo = 'paused'),
      'remocao_manual', jsonb_build_object(
        'total', v_reacted,
        'observacao', 'Parar nao remove reacao nenhuma. A lista de publicacoes para '
                   || 'remover a mao esta em ob_eng_status -> detalhe_por_lead.'),
      'avisos', v_avisos);
  end if;

  -- Pausar uma rotina já encerrada não faz sentido: 'completed' é terminal e
  -- 'paused' sugeriria que ela pode voltar sozinha. Recusa com motivo.
  if v_r.status = 'completed' and p_mode = 'pausar' then
    return jsonb_build_object(
      'ok', false, 'motivo', 'rotina_encerrada', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'routine_name', v_r.name,
      'status_antes', v_r.status,
      'reacoes_no_ar', v_reacted, 'leads_com_reacao', v_leads_react,
      'sugestao', 'A rotina ja esta encerrada - nao ha acao futura para interromper.');
  end if;

  if not p_dry_run then
    -- o `and status = v_r.status` não é redundante: é ele que impede dois gestos
    -- concorrentes de gravarem dois eventos para a mesma transição (a mesma guarda
    -- que o tick usa no encerramento, contrato #49).
    update public.ob_eng_routines
       set status = v_novo, updated_at = now()
     where id = p_routine_id and status = v_r.status;
    v_aplicou := found;

    if v_aplicou then
      perform public.ob_eng_lifecycle_log(
        p_routine_id,
        case p_mode when 'pausar' then 'paused' else 'stopped' end,
        case p_mode when 'pausar' then 'Rotina de engajamento pausada'
                    else 'Rotina de engajamento parada pelo usuario' end,
        format('A rotina "%s" foi %s. %s reacao(oes) permanecem no ar - parar nao remove nada.',
               v_r.name,
               case p_mode when 'pausar' then 'pausada' else 'parada definitivamente' end,
               v_reacted));
    end if;
  end if;

  if v_em_voo > 0 then
    v_avisos := v_avisos || to_jsonb('disparos_ja_enfileirados_podem_drenar'::text);
  end if;
  if v_reacted > 0 then
    v_avisos := v_avisos || to_jsonb('reacoes_permanecem_no_ar'::text);
  end if;

  return jsonb_build_object(
    'ok',            true,
    'dry_run',       p_dry_run,
    'aplicou',       v_aplicou,
    'ja_estava',     false,
    'modo',          p_mode,
    'routine_id',    p_routine_id,
    'routine_name',  v_r.name,
    'status_antes',  v_r.status,
    'status_depois', case when p_dry_run or v_aplicou then v_novo else v_r.status end,
    'alvos_ativos',  v_alvos,
    -- RF-10, a parte que a interface é obrigada a dizer com todas as letras:
    'reacoes_no_ar',    v_reacted,
    'leads_com_reacao', v_leads_react,
    'disparos_possivelmente_em_voo', v_em_voo,
    'reversivel',    (v_novo = 'paused'),
    'remocao_manual', jsonb_build_object(
      'total', v_reacted,
      'observacao', 'Parar interrompe so o que ainda nao aconteceu. As reacoes ja '
                 || 'feitas continuam publicas e o v1 nao as remove: a lista para '
                 || 'remocao manual esta em ob_eng_status -> detalhe_por_lead.'),
    'avisos',        v_avisos);
end;
$fn$;

comment on function public.ob_eng_stop(uuid, boolean, text) is
  'Para uma rotina de engajamento (RF-10): p_mode=pausar (paused, reversivel - o default '
  'e a parada de emergencia) ou encerrar (completed, definitivo). Interrompe APENAS acoes '
  'futuras: nao toca no ledger nem nos alvos, e o retorno traz reacoes_no_ar porque parar '
  'NAO desfaz nada (contrato #15). Idempotente; dry-run nao escreve. Grava evento de ciclo '
  'de vida em ob_alert_log.';

revoke all on function public.ob_eng_stop(uuid, boolean, text)
  from public, anon, authenticated;
grant execute on function public.ob_eng_stop(uuid, boolean, text) to service_role;


-- =============================================================================
-- ob_eng_activate — ligar a rotina (o gesto de ativação, RF-16)
-- =============================================================================
-- POR QUE ELA ESTÁ AQUI, se o enunciado da 7.0 fala em parar/editar/status: sem
-- ela o `pausar` do ob_eng_stop é porta de mão única — a skill teria de dar UPDATE
-- cru numa tabela, que é justamente o que "as RPCs são a API" proíbe — e o evento
-- `iniciar` que a 8.3 vai postar não teria emissor. É a mesma máquina de estados
-- do stop, e as duas metades têm de nascer juntas.
--
-- Ativar é O gesto perigoso do subsistema: é ele que faz o tick começar a produzir
-- reações públicas e permanentes. Por isso o dry-run devolve o RESUMO DE SEGURANÇA
-- inteiro do RF-16 — inclusive `capacidade`, que responde ao item que a 5.0 deixou
-- em aberto: dizer "5.000 alvos" sem dizer que 2 contas x 80/dia x 7 dias úteis
-- alcançam ~1.120 pessoas é prometer alcance que a rotina não tem.
--
-- Três recusas, todas por motivo legível:
--   sem_conta_disponivel  nenhuma conta da rotina está viva e com cota
--   sem_alvo              rotina sem lead ativo — ativar seria no-op silencioso com
--                         cara de sucesso, a mesma armadilha do contrato #40
--   duracao_vencida       ends_at já passou; o próximo tick encerraria na hora.
--                         Vale para 'paused' E para 'completed', e é o que torna
--                         "estender a duração e reativar" um caminho real em vez de
--                         um círculo: com ends_at no futuro, uma rotina 'completed'
--                         PODE voltar.
create or replace function public.ob_eng_activate(
  p_routine_id uuid,
  p_dry_run    boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  v_r         record;
  v_starts    timestamptz;
  v_ends      timestamptz;
  v_alvos     int;
  v_contas    int;
  v_fora      jsonb;
  v_pool      jsonb;
  v_cap_total bigint;
  v_exaurir   int;
  v_reviver   int;
  v_no_teto   int;
  v_aplicou   boolean := false;
  v_avisos    jsonb   := '[]'::jsonb;
begin
  if p_dry_run then
    select * into v_r from public.ob_eng_routines where id = p_routine_id;
  else
    select * into v_r from public.ob_eng_routines where id = p_routine_id for no key update;
  end if;

  if v_r.id is null then
    raise exception 'ob_eng_activate: rotina inexistente: %', p_routine_id
      using errcode = '22023';
  end if;

  -- starts_at nasce agora se ainda não existe; ends_at é DERIVADO (contrato #6), o
  -- trigger recalcula no update. Aqui só projetamos, para poder recusar antes.
  v_starts := coalesce(v_r.starts_at, now());
  v_ends   := v_starts + make_interval(days => v_r.duration_days);

  -- BUG-06: os alvos que CONTAM são os que a rotina terá depois de ligada. O teto
  -- por lead é aplicado no ato de ligar (abaixo), pela MESMA função da FASE 2 do
  -- tick. Contar só `active` deixava uma rotina parada com todos no teto sem saída:
  -- subir o teto não os traz de volta (quem traz é o tick, que só varre rotina
  -- ACTIVE), e a recusa sem_alvo fechava o círculo.
  select s.exauridos, s.revividos into v_exaurir, v_reviver
    from public.ob_eng_targets_cap_sweep(array[p_routine_id], true) s;

  select (count(*) filter (where status = 'active'))::int,
         (count(*) filter (where status = 'exhausted'))::int
    into v_alvos, v_no_teto
    from public.ob_eng_targets where routine_id = p_routine_id;
  v_alvos   := v_alvos   - v_exaurir + v_reviver;
  v_no_teto := v_no_teto + v_exaurir - v_reviver;

  -- O POOL é o mesmo do ob_eng_load_targets: na rotina, viva no li_senders e com
  -- cota de reação. Repetir o predicado aqui é deliberado e barato — o que não pode
  -- é DIVERGIR, e a asserção de equivalência da suíte é o alarme.
  select count(*)::int,
         jsonb_agg(jsonb_build_object(
           'unipile_account_id', ea.unipile_account_id,
           'display_name',       s.display_name,
           'market',             lower(s.market),
           'daily_react_cap',    coalesce(s.daily_react_cap, 80))
           order by s.display_name nulls last, ea.unipile_account_id)
    into v_contas, v_pool
    from public.ob_eng_accounts ea
    join public.li_senders s on s.unipile_account_id = ea.unipile_account_id
   where ea.routine_id = p_routine_id
     and ea.is_active and s.active
     and coalesce(s.daily_react_cap, 80) > 0;

  select jsonb_agg(jsonb_build_object(
           'unipile_account_id', ea.unipile_account_id,
           'display_name',       s.display_name,
           'daily_react_cap',    s.daily_react_cap,
           'motivo', case when not ea.is_active              then 'removida_da_rotina'
                          when not coalesce(s.active, false) then 'desconectada'
                          else 'sem_cota_de_reacao' end)
         order by ea.unipile_account_id)
    into v_fora
    from public.ob_eng_accounts ea
    left join public.li_senders s on s.unipile_account_id = ea.unipile_account_id
   where ea.routine_id = p_routine_id
     and (not ea.is_active
          or not coalesce(s.active, false)
          or coalesce(s.daily_react_cap, 80) = 0);

  -- CAPACIDADE (o item aberto da 5.0). Teto diário x dias em que a janela DA CONTA
  -- abre entre agora e o fim — o fuso e os dias vêm da conta, nunca da rotina
  -- (contrato #54). Se ends_at já passou, o generate_series devolve zero linhas e a
  -- capacidade é 0, que é a resposta certa.
  -- m3 do review da 7.0: a estimativa errava para CIMA, e esse e o lado errado -
  -- ela existe para NAO prometer alcance que a rotina nao tem. Intervalo semiaberto
  -- e desconto do que a conta ja gastou hoje (mesma regra do contrato #67).
  select coalesce(sum(greatest(
           coalesce(s.daily_react_cap, 80)::bigint * gd.dias
           - greatest(coalesce(u.usado_hoje, 0),
                      case when s.react_reserved_on
                                = (now() at time zone coalesce(mc.business_tz,'America/New_York'))::date
                           then coalesce(s.react_reserved_count, 0) else 0 end)::bigint, 0)), 0)
    into v_cap_total
    from public.ob_eng_accounts ea
    join public.li_senders s on s.unipile_account_id = ea.unipile_account_id
    left join public.li_market_config mc on mc.market = lower(s.market)
    cross join lateral (
      select count(*)::int as dias
        from generate_series(
               (now()  at time zone coalesce(mc.business_tz, 'America/New_York'))::date::timestamp,
               -- semiaberto: o ultimo dia da rotina nao e um dia inteiro de cota
               (v_ends at time zone coalesce(mc.business_tz, 'America/New_York'))::date::timestamp
                 - interval '1 day',
               interval '1 day') d
       where coalesce(mc.days_mon_fri, true) = false
          or extract(isodow from d) between 1 and 5
    ) gd
    left join lateral (
      select count(*)::int as usado_hoje
        from public.ob_eng_actions y
       where y.unipile_account_id = s.unipile_account_id
         and y.status in ('reacted', 'undone') and y.reacted_at is not null
         and (y.reacted_at at time zone coalesce(mc.business_tz, 'America/New_York'))::date
           = (now()       at time zone coalesce(mc.business_tz, 'America/New_York'))::date
    ) u on true
   where ea.routine_id = p_routine_id
     and ea.is_active and s.active
     and coalesce(s.daily_react_cap, 80) > 0;

  if v_r.status = 'active' then
    return jsonb_build_object(
      'ok', true, 'dry_run', p_dry_run, 'aplicou', false, 'ja_estava', true,
      'routine_id', p_routine_id, 'routine_name', v_r.name,
      'status_antes', v_r.status, 'status_depois', v_r.status,
      'alvos_ativos', v_alvos, 'contas_disponiveis', v_contas,
      'starts_at', v_r.starts_at, 'ends_at', v_r.ends_at,
      'avisos', v_avisos);
  end if;

  if v_contas = 0 then
    return jsonb_build_object(
      'ok', false, 'motivo', 'sem_conta_disponivel', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'routine_name', v_r.name, 'status_antes', v_r.status,
      'contas_disponiveis', 0, 'contas_fora', coalesce(v_fora, '[]'::jsonb),
      'sugestao', 'Nenhuma conta da rotina esta conectada e com cota de reacao hoje.');
  end if;

  if v_alvos = 0 then
    -- Contrato #40 um nível acima: ativar rotina sem alvo é sucesso de mentira.
    -- BUG-06: e dizer POR QUÊ. "Carregue alvos" para quem já recebeu tudo manda o
    -- usuário para uma carga que não reativa ninguém (#42).
    return jsonb_build_object(
      'ok', false, 'motivo', 'sem_alvo', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'routine_name', v_r.name, 'status_antes', v_r.status,
      'alvos_ativos', 0,
      'alvos_no_teto', v_no_teto,
      'sugestao', case when v_no_teto > 0
        then 'Todos os leads da rotina ja receberam o maximo de reacoes por lead - aumente o teto por lead ou crie outra rotina.'
        else 'A rotina nao tem nenhum lead ativo - carregue alvos antes de ativar.' end);
  end if;

  if v_ends <= now() then
    return jsonb_build_object(
      'ok', false, 'motivo', 'duracao_vencida', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'routine_name', v_r.name, 'status_antes', v_r.status,
      'starts_at', v_starts, 'ends_at', v_ends,
      'sugestao', 'O prazo desta rotina ja terminou - aumente a duracao antes de ativar.');
  end if;

  if not p_dry_run then
    update public.ob_eng_routines
       set status = 'active', starts_at = v_starts, updated_at = now()
     where id = p_routine_id and status = v_r.status;
    v_aplicou := found;

    if v_aplicou then
      -- BUG-06: o teto por lead vale no ato de ligar, com a regra do tick. Fica
      -- depois de todas as recusas e só roda se a ativação aplicou: recusa não escreve.
      perform public.ob_eng_targets_cap_sweep(array[p_routine_id], false);

      -- reler: o ends_at é escrito pelo TRIGGER, não por nós (contrato #6).
      select ends_at into v_ends from public.ob_eng_routines where id = p_routine_id;
      perform public.ob_eng_lifecycle_log(
        p_routine_id, 'activated', 'Rotina de engajamento ativada',
        format('A rotina "%s" foi ativada: %s lead(s), %s conta(s), reacao %s, ate %s.',
               v_r.name, v_alvos, v_contas, v_r.reaction_type,
               to_char(v_ends, 'YYYY-MM-DD HH24:MI')));
    end if;
  end if;

  if v_fora is not null then
    v_avisos := v_avisos || to_jsonb('contas_fora_do_rodizio'::text);
  end if;
  if v_cap_total < v_alvos then
    -- o aviso que impede prometer alcance que a rotina não tem
    v_avisos := v_avisos || to_jsonb('capacidade_menor_que_alvos'::text);
  end if;

  return jsonb_build_object(
    'ok',            true,
    'dry_run',       p_dry_run,
    'aplicou',       v_aplicou,
    'ja_estava',     false,
    'routine_id',    p_routine_id,
    'routine_name',  v_r.name,
    'status_antes',  v_r.status,
    'status_depois', case when p_dry_run or v_aplicou then 'active' else v_r.status end,
    -- RESUMO DE SEGURANÇA (RF-16) — é isto que a skill mostra antes do "sim".
    'resumo', jsonb_build_object(
      'alvos_ativos',          v_alvos,
      'contas',                coalesce(v_pool, '[]'::jsonb),
      'contas_fora',           coalesce(v_fora, '[]'::jsonb),
      'reacao',                v_r.reaction_type,
      'duracao_dias',          v_r.duration_days,
      'starts_at',             v_starts,
      'ends_at',               v_ends,
      'mercado_rotina',        v_r.market,
      'triagem_ia',            v_r.screen_enabled,
      'max_por_lead',          v_r.max_per_lead,
      'max_por_lead_por_dia',  v_r.max_per_lead_per_day,
      -- A frase que o RF-16 exige e que nenhuma tela pode omitir.
      'irreversivel',          true,
      'aviso_irreversibilidade',
        'As reacoes sao publicas e permanentes: o v1 nao consegue desfaze-las pela '
        || 'integracao. So sera possivel remove-las a mao, no LinkedIn.'),
    'capacidade', jsonb_build_object(
      'reacoes_possiveis_ate_o_fim', v_cap_total,
      'alvos_alcancaveis_estimado',  least(v_alvos::bigint, v_cap_total),
      'observacao', 'Estimativa por teto diario x dias uteis da janela de cada conta. '
                 || 'Supoe que todo lead tenha post elegivel - o alcance real e menor.'),
    'avisos', v_avisos);
end;
$fn$;

comment on function public.ob_eng_activate(uuid, boolean) is
  'Ativa uma rotina de engajamento e devolve o resumo de seguranca do RF-16 (alvos, contas '
  'e tetos, reacao, duracao, janela, triagem, capacidade estimada e o aviso de que a reacao '
  'e irreversivel). Recusa com motivo: sem_conta_disponivel, sem_alvo (com alvos_no_teto), '
  'duracao_vencida. Uma rotina completed volta a ativa se a duracao tiver sido estendida. Ao '
  'ligar, aplica o teto por lead pela mesma regra do tick (ob_eng_targets_cap_sweep, BUG-06). '
  'Idempotente; dry-run nao escreve. Grava evento de ciclo de vida em ob_alert_log.';

revoke all on function public.ob_eng_activate(uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.ob_eng_activate(uuid, boolean) to service_role;


-- =============================================================================
-- ob_eng_edit_routine — duração, reação, tetos e triagem (RF-12)
-- =============================================================================
-- Todo parâmetro NULL = não mexe. As edições valem DAQUI PRA FRENTE e não alteram
-- o que já foi feito: o ledger é histórico e trocar a reação não reescreve linha
-- nenhuma dele.
--
-- O ramo que parece detalhe e é a coisa mais importante desta função: LIGAR a
-- triagem numa rotina em andamento. O contrato #65 já garante que o tick reconfere
-- `screen_enabled`, então um candidato enfileirado com a triagem desligada
-- (screen_safe=null, screen_source='disabled') deixa de ser elegível na hora. Mas
-- ele ficaria elegível NUNCA MAIS: com veredito gravado, a varredura seguinte o
-- trata como já avaliado e ele congela — a mesma família de bug dos contratos #25
-- e #28. Por isso ligar a triagem APAGA os vereditos que nasceram com ela
-- desligada, devolvendo esses posts para o LLM na próxima varredura. Falha
-- fechada: até serem reavaliados eles não são candidatos.
create or replace function public.ob_eng_edit_routine(
  p_routine_id           uuid,
  p_duration_days        int     default null,
  p_reaction_type        text    default null,
  p_max_per_lead         int     default null,
  p_max_per_lead_per_day int     default null,
  p_screen_enabled       boolean default null,
  p_dry_run              boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  c_reacoes constant text[] := array['linkedin_like','linkedin_celebrate','linkedin_support',
                                     'linkedin_love','linkedin_insightful','linkedin_funny'];
  v_r        record;
  v_dur      int;
  v_reac     text;
  v_mpl      int;
  v_mpld     int;
  v_screen   boolean;
  v_ends_new timestamptz;
  v_ligou    boolean;
  v_retri    int := 0;
  v_exaurir  int := 0;
  v_voltar   int := 0;
  v_mudou    jsonb := '{}'::jsonb;
  v_aplicou  boolean := false;
  v_avisos   jsonb := '[]'::jsonb;
begin
  if p_dry_run then
    select * into v_r from public.ob_eng_routines where id = p_routine_id;
  else
    select * into v_r from public.ob_eng_routines where id = p_routine_id for no key update;
  end if;

  if v_r.id is null then
    raise exception 'ob_eng_edit_routine: rotina inexistente: %', p_routine_id
      using errcode = '22023';
  end if;

  -- valores efetivos depois da edição
  v_dur    := coalesce(p_duration_days,        v_r.duration_days);
  v_reac   := coalesce(p_reaction_type,        v_r.reaction_type);
  v_mpl    := coalesce(p_max_per_lead,         v_r.max_per_lead);
  v_mpld   := coalesce(p_max_per_lead_per_day, v_r.max_per_lead_per_day);
  v_screen := coalesce(p_screen_enabled,       v_r.screen_enabled);

  -- As validações são as MESMAS dos CHECKs da tabela, feitas antes para devolver
  -- motivo legível em vez de um 23514 que a skill teria de traduzir na marra.
  if v_dur <= 0 then
    return jsonb_build_object('ok', false, 'motivo', 'duracao_invalida', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'valor', v_dur,
      'sugestao', 'A duracao tem de ser de pelo menos 1 dia.');
  end if;

  if not (v_reac = any (c_reacoes)) then
    return jsonb_build_object('ok', false, 'motivo', 'reacao_invalida', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'valor', v_reac,
      'aceitas', to_jsonb(c_reacoes),
      'sugestao', 'Escolha uma das reacoes suportadas pelo LinkedIn.');
  end if;

  -- Os dois tetos são validados JUNTOS: o CHECK é composto
  -- (max_per_lead_per_day <= max_per_lead), então mexer só num deles pode quebrar o
  -- par mesmo com cada valor sendo válido sozinho.
  if v_mpl <= 0 or v_mpld <= 0 or v_mpld > v_mpl then
    return jsonb_build_object('ok', false, 'motivo', 'teto_invalido', 'dry_run', p_dry_run,
      'routine_id', p_routine_id,
      'max_por_lead', v_mpl, 'max_por_lead_por_dia', v_mpld,
      'sugestao', 'O teto por dia tem de ser maior que zero e nao pode passar do teto total.');
  end if;

  v_ends_new := case when v_r.starts_at is null then null
                     else v_r.starts_at + make_interval(days => v_dur) end;

  -- Efeitos colaterais que o usuário precisa ver ANTES de confirmar.
  v_ligou := (v_screen and not v_r.screen_enabled);

  if v_ligou then
    select count(*)::int into v_retri
      from public.ob_eng_post_candidates
     where routine_id = p_routine_id and screen_source = 'disabled';
  end if;

  -- Baixar o teto exaure alvos; subir ressuscita. Quem aplica é a FASE 2 do tick
  -- (contrato #59) ou a ativação (BUG-06), pela MESMA função que aqui só projeta,
  -- com o teto novo ainda não gravado.
  select s.exauridos, s.revividos into v_exaurir, v_voltar
    from public.ob_eng_targets_cap_sweep(array[p_routine_id], true, v_mpl) s;

  if p_duration_days is not null and p_duration_days is distinct from v_r.duration_days then
    v_mudou := v_mudou || jsonb_build_object('duracao_dias',
                 jsonb_build_object('de', v_r.duration_days, 'para', v_dur));
  end if;
  if p_reaction_type is not null and p_reaction_type is distinct from v_r.reaction_type then
    v_mudou := v_mudou || jsonb_build_object('reacao',
                 jsonb_build_object('de', v_r.reaction_type, 'para', v_reac));
  end if;
  if p_max_per_lead is not null and p_max_per_lead is distinct from v_r.max_per_lead then
    v_mudou := v_mudou || jsonb_build_object('max_por_lead',
                 jsonb_build_object('de', v_r.max_per_lead, 'para', v_mpl));
  end if;
  if p_max_per_lead_per_day is not null
     and p_max_per_lead_per_day is distinct from v_r.max_per_lead_per_day then
    v_mudou := v_mudou || jsonb_build_object('max_por_lead_por_dia',
                 jsonb_build_object('de', v_r.max_per_lead_per_day, 'para', v_mpld));
  end if;
  if p_screen_enabled is not null and p_screen_enabled is distinct from v_r.screen_enabled then
    v_mudou := v_mudou || jsonb_build_object('triagem_ia',
                 jsonb_build_object('de', v_r.screen_enabled, 'para', v_screen));
  end if;

  if v_mudou = '{}'::jsonb then
    return jsonb_build_object(
      'ok', true, 'dry_run', p_dry_run, 'aplicou', false, 'sem_mudanca', true,
      'routine_id', p_routine_id, 'routine_name', v_r.name,
      'routine_status', v_r.status, 'mudancas', v_mudou);
  end if;

  if not p_dry_run then
    update public.ob_eng_routines
       set duration_days        = v_dur,
           reaction_type        = v_reac,
           max_per_lead         = v_mpl,
           max_per_lead_per_day = v_mpld,
           screen_enabled       = v_screen,
           updated_at           = now()
     where id = p_routine_id;
    v_aplicou := found;

    -- ends_at é derivado — reler em vez de supor (contrato #6).
    select ends_at into v_ends_new from public.ob_eng_routines where id = p_routine_id;

    -- Ligar a triagem: devolver ao LLM o que foi enfileirado sem barreira nenhuma.
    -- Sem isto, ligar a triagem no meio da rotina congelaria esses posts para
    -- sempre (nunca reavaliados, nunca candidatos) - a familia de bug dos #25/#28.
    if v_ligou and v_retri > 0 then
      update public.ob_eng_post_candidates
         set screen_safe = null, screen_reason = null, screened_at = null,
             screen_model = null, screen_source = null, updated_at = now()
       where routine_id = p_routine_id and screen_source = 'disabled';
    end if;

    perform public.ob_eng_lifecycle_log(
      p_routine_id, 'edited', 'Rotina de engajamento editada',
      format('A rotina "%s" foi editada: %s', v_r.name, v_mudou::text));
  end if;

  if v_ligou and v_retri > 0 then
    v_avisos := v_avisos || to_jsonb('candidatos_voltam_para_triagem'::text);
  end if;
  if not v_screen and v_r.screen_enabled then
    -- Desligar a triagem tira a ÚNICA barreira antes de um ato publico e permanente.
    v_avisos := v_avisos || to_jsonb('triagem_desligada_sem_barreira'::text);
  end if;
  if v_ends_new is not null and v_ends_new <= now() and v_r.status = 'active' then
    v_avisos := v_avisos || to_jsonb('duracao_vencida_encerra_no_proximo_ciclo'::text);
  end if;
  if v_r.status = 'active' then
    v_avisos := v_avisos || to_jsonb('rotina_no_ar_vale_no_proximo_ciclo'::text);
  end if;
  if v_voltar > 0 and v_r.status <> 'active' then
    -- BUG-06: numa rotina parada ninguém volta agora (o tick só varre rotina ACTIVE).
    -- Voltam quando ela for religada, porque a ativação aplica o teto novo.
    v_avisos := v_avisos || to_jsonb('alvos_voltam_quando_religar'::text);
  end if;

  return jsonb_build_object(
    'ok',             true,
    'dry_run',        p_dry_run,
    'aplicou',        v_aplicou,
    'sem_mudanca',    false,
    'routine_id',     p_routine_id,
    'routine_name',   v_r.name,
    'routine_status', v_r.status,
    'mudancas',       v_mudou,
    'ends_at_antes',  v_r.ends_at,
    'ends_at_depois', v_ends_new,
    'efeitos', jsonb_build_object(
      'candidatos_para_retriagem',  v_retri,
      'alvos_que_serao_exauridos',  v_exaurir,
      'alvos_que_voltam_a_ativos',  v_voltar,
      'observacao', 'Exaurir e ressuscitar alvo e trabalho do motor: numa rotina no ar, na '
                 || 'proxima passada; numa rotina parada, quando ela for religada. Aqui e so a projecao.'),
    'avisos', v_avisos);
end;
$fn$;

comment on function public.ob_eng_edit_routine(uuid, int, text, int, int, boolean, boolean) is
  'Edita uma rotina de engajamento em andamento (RF-12): duracao (recalcula ends_at pelo '
  'trigger), reacao, tetos por lead e triagem por IA. Parametro NULL = nao mexe; as mudancas '
  'valem daqui pra frente e nao alteram o ledger. LIGAR a triagem apaga os vereditos gravados '
  'com ela desligada, para que a varredura seguinte os reavalie - senao esses posts ficariam '
  'congelados para sempre. Dry-run nao escreve.';

revoke all on function public.ob_eng_edit_routine(uuid, int, text, int, int, boolean, boolean)
  from public, anon, authenticated;
grant execute on function public.ob_eng_edit_routine(uuid, int, text, int, int, boolean, boolean)
  to service_role;


-- =============================================================================
-- ob_eng_edit_accounts — adicionar e remover contas (RF-12)
-- =============================================================================
-- Remover conta é MUDANÇA DE STATUS, nunca DELETE: o ledger e os alvos apontam para
-- ob_eng_accounts por FK composta e o contrato #2 é explícito — apagar tem de
-- falhar, e deve mesmo. `is_active=false` + `removed_at` é o gesto.
--
-- Depois de remover, os leads daquela conta ficam órfãos e o RF-06 ("uma conta fixa
-- por lead") só continua verdadeiro se alguém os reatribuir. Quem faz isso é o
-- ob_eng_load_targets, chamado com '{}' — contrato #37. Não existe uma segunda RPC
-- de redistribuição, e não deve existir: ela repetiria o critério de distribuição e
-- divergiria dele com o tempo.
--
-- Adicionar conta NÃO remaneja lead nenhum. Isso é o RF-06 outra vez: a conta do
-- lead só muda quando o usuário tira a conta da rotina. A conta nova entra no pool
-- e recebe os PRÓXIMOS leads.
create or replace function public.ob_eng_edit_accounts(
  p_routine_id uuid,
  p_add        text[] default '{}'::text[],
  p_remove     text[] default '{}'::text[],
  p_dry_run    boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  v_r          record;
  v_add        text[] := coalesce(p_add,    '{}'::text[]);
  v_rem        text[] := coalesce(p_remove, '{}'::text[]);
  v_inexist    jsonb;
  v_conflito   text[];
  v_pool_depois int;
  v_alvos      int;
  v_orfaos     int := 0;
  v_add_n      int := 0;
  v_rem_n      int := 0;
  v_redis      jsonb := null;
  v_avisos     jsonb := '[]'::jsonb;
begin
  if p_dry_run then
    select * into v_r from public.ob_eng_routines where id = p_routine_id;
  else
    select * into v_r from public.ob_eng_routines where id = p_routine_id for no key update;
  end if;

  if v_r.id is null then
    raise exception 'ob_eng_edit_accounts: rotina inexistente: %', p_routine_id
      using errcode = '22023';
  end if;

  if cardinality(v_add) = 0 and cardinality(v_rem) = 0 then
    return jsonb_build_object(
      'ok', true, 'dry_run', p_dry_run, 'aplicou', false, 'sem_mudanca', true,
      'routine_id', p_routine_id, 'routine_name', v_r.name,
      'adicionadas', 0, 'removidas', 0);
  end if;

  -- A mesma conta nos dois lados é engano do chamador com resultado ambíguo:
  -- recusar é melhor que escolher uma ordem e o usuário descobrir depois qual foi.
  select array_agg(x) into v_conflito
    from unnest(v_add) x where x = any (v_rem);
  if v_conflito is not null then
    return jsonb_build_object(
      'ok', false, 'motivo', 'conta_em_add_e_remove', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'contas', to_jsonb(v_conflito),
      'sugestao', 'A mesma conta esta na lista de adicionar e na de remover.');
  end if;

  select jsonb_agg(x order by x) into v_inexist
    from unnest(v_add) x
   where not exists (select 1 from public.li_senders s where s.unipile_account_id = x);
  if v_inexist is not null then
    return jsonb_build_object(
      'ok', false, 'motivo', 'conta_inexistente', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'contas', v_inexist,
      'sugestao', 'Essas contas nao existem na lista de remetentes do LinkedIn.');
  end if;

  select count(*)::int into v_alvos
    from public.ob_eng_targets where routine_id = p_routine_id and status = 'active';

  -- Quantas contas sobram no POOL depois da edição (mesmo predicado do
  -- ob_eng_load_targets: na rotina, viva e com cota).
  select count(*)::int into v_pool_depois
    from public.li_senders s
   where s.active
     and coalesce(s.daily_react_cap, 80) > 0
     and s.unipile_account_id <> all (v_rem)
     and (
       s.unipile_account_id = any (v_add)
       or exists (select 1 from public.ob_eng_accounts ea
                   where ea.routine_id = p_routine_id
                     and ea.unipile_account_id = s.unipile_account_id
                     and ea.is_active)
     );

  -- Órfãos: alvo ATIVO numa conta que sai. É a mesma definição do contrato #36 —
  -- órfão é quem o USUÁRIO desligou, nunca quem o provedor derrubou.
  if cardinality(v_rem) > 0 then
    select count(*)::int into v_orfaos
      from public.ob_eng_targets t
     where t.routine_id = p_routine_id
       and t.status = 'active'
       and t.assigned_account_id = any (v_rem);
  end if;

  -- Tirar a última conta com alvo ativo deixaria os leads apontando para uma conta
  -- fora da rotina, sem nenhum lugar para onde ir: o load_targets devolveria
  -- sem_conta_disponivel e os órfãos ficariam pendurados em silêncio.
  if v_pool_depois = 0 and v_alvos > 0 then
    return jsonb_build_object(
      'ok', false, 'motivo', 'sem_conta_restante', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'routine_name', v_r.name,
      'alvos_ativos', v_alvos, 'orfaos_previstos', v_orfaos,
      'sugestao', 'A rotina ficaria sem nenhuma conta para reagir. Adicione outra conta '
               || 'antes de remover esta, ou pare a rotina.');
  end if;

  -- M3 do review da 7.0: rotina 'completed' RECUSA a carga (contrato #40), entao
  -- a redistribuicao nao roda e os orfaos ficariam 'active' apontando para uma
  -- conta que acabou de sair da rotina. Isso NAO e inerte: nem o tick nem a edge
  -- conferem ob_eng_accounts.is_active - os dois so olham li_senders.active e o
  -- assigned_account_id. Bastaria estender a duracao e reativar, que e o caminho
  -- que o contrato #70 abre como LEGITIMO, para os candidatos ja enfileirados
  -- dispararem pela conta que o usuario removeu de proposito.
  if v_r.status = 'completed' and v_orfaos > 0 then
    return jsonb_build_object(
      'ok', false, 'motivo', 'rotina_encerrada_com_orfaos', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'routine_name', v_r.name,
      'routine_status', v_r.status, 'leads_a_redistribuir', v_orfaos,
      'sugestao', 'A rotina esta encerrada e os leads desta conta nao teriam para onde ir. '
               || 'Estenda a duracao e reative antes de remover a conta.');
  end if;

  if not p_dry_run then
    if cardinality(v_add) > 0 then
      -- o `where not ea.is_active` do do-update não é enfeite: sem ele o row_count
      -- contaria também as contas que já estavam na rotina, e o número do real
      -- deixaria de bater com o do dry-run — que é o número que o usuário confirma
      -- (contrato #38).
      insert into public.ob_eng_accounts as ea (routine_id, unipile_account_id, is_active)
      select p_routine_id, x, true from unnest(v_add) x
      on conflict (routine_id, unipile_account_id)
        do update set is_active = true, removed_at = null
         where not ea.is_active;
      get diagnostics v_add_n = row_count;
    end if;

    if cardinality(v_rem) > 0 then
      -- Contrato #2: status, nunca DELETE.
      update public.ob_eng_accounts
         set is_active = false, removed_at = now()
       where routine_id = p_routine_id
         and unipile_account_id = any (v_rem)
         and is_active;
      get diagnostics v_rem_n = row_count;

      -- Contrato #37: quem redistribui é o load_targets, em toda chamada.
      if v_rem_n > 0 then
        v_redis := public.ob_eng_load_targets(p_routine_id, '{}'::uuid[], false);
      end if;
    end if;

    -- M2 do review da 7.0: esta era a UNICA das tres edicoes sem rastro - e logo
    -- a que tem efeito colateral em massa (redistribuir N leads). O contrato #74
    -- ja prometia o evento para "os tres ob_eng_edit_*", e a 8.0 vai ler o
    -- ob_alert_log acreditando nele.
    if v_add_n > 0 or v_rem_n > 0 then
      perform public.ob_eng_lifecycle_log(
        p_routine_id, 'edited', 'Contas da rotina de engajamento alteradas',
        format('A rotina "%s" teve %s conta(s) adicionada(s) e %s removida(s); %s lead(s) redistribuido(s).',
               v_r.name, v_add_n, v_rem_n, v_orfaos));
    end if;
  else
    select count(*)::int into v_add_n
      from unnest(v_add) x
     where not exists (select 1 from public.ob_eng_accounts ea
                        where ea.routine_id = p_routine_id
                          and ea.unipile_account_id = x and ea.is_active);
    select count(*)::int into v_rem_n
      from unnest(v_rem) x
     where exists (select 1 from public.ob_eng_accounts ea
                    where ea.routine_id = p_routine_id
                      and ea.unipile_account_id = x and ea.is_active);
  end if;

  -- Conta que entra mas não vai reagir: entra mesmo assim (fica visível como
  -- contas_fora), mas o usuário precisa saber - senão ele "adiciona uma conta" e
  -- nada muda.
  if exists (select 1 from unnest(v_add) x
              join public.li_senders s on s.unipile_account_id = x
             where not s.active or coalesce(s.daily_react_cap, 80) = 0) then
    v_avisos := v_avisos || to_jsonb('conta_adicionada_sem_cota_ou_desconectada'::text);
  end if;
  -- A redistribuição pode ter RECUSADO (rotina encerrada, sem conta no pool). Sem
  -- este aviso o retorno diria ok:true com os órfãos ainda pendurados na conta que
  -- acabou de sair — e a skill anunciaria um sucesso que não houve.
  if v_redis is not null and coalesce((v_redis->>'ok')::boolean, true) = false then
    v_avisos := v_avisos || to_jsonb(('redistribuicao_recusada:'
                                      || coalesce(v_redis->>'motivo', '?'))::text);
  end if;
  -- so anuncia a redistribuicao se ela REALMENTE rodou: antes este aviso saia
  -- junto de 'redistribuicao_recusada' e a skill renderizaria os dois.
  if v_orfaos > 0 and (v_redis is null or coalesce((v_redis->>'ok')::boolean, true)) then
    v_avisos := v_avisos || to_jsonb('leads_redistribuidos'::text);
  end if;
  if v_r.status = 'active' then
    v_avisos := v_avisos || to_jsonb('rotina_no_ar_vale_no_proximo_ciclo'::text);
  end if;

  return jsonb_build_object(
    'ok',             true,
    'dry_run',        p_dry_run,
    'aplicou',        (not p_dry_run and (v_add_n > 0 or v_rem_n > 0)),
    'sem_mudanca',    false,
    'routine_id',     p_routine_id,
    'routine_name',   v_r.name,
    'routine_status', v_r.status,
    'adicionadas',    v_add_n,
    'removidas',      v_rem_n,
    'contas_no_pool_depois', v_pool_depois,
    -- No dry-run o número é a projeção pelo MESMO predicado de órfão que o real
    -- usa; a distribuição por conta só é calculada no momento de aplicar, porque
    -- ela depende da carga GLOBAL das contas naquele instante (contrato #43).
    'leads_a_redistribuir', v_orfaos,
    'redistribuicao', coalesce(v_redis, 'null'::jsonb),
    'avisos', v_avisos);
end;
$fn$;

comment on function public.ob_eng_edit_accounts(uuid, text[], text[], boolean) is
  'Adiciona e remove contas de uma rotina de engajamento (RF-12). Remover e mudanca de status '
  '(is_active=false + removed_at), nunca DELETE - contrato #2. Depois de remover, chama '
  'ob_eng_load_targets(rotina, {}, false) para redistribuir os orfaos (contrato #37). '
  'Adicionar NAO remaneja lead nenhum: a conta do lead so muda quando o usuario tira a conta '
  '(RF-06). Recusa deixar a rotina sem conta enquanto houver alvo ativo. Dry-run nao escreve.';

revoke all on function public.ob_eng_edit_accounts(uuid, text[], text[], boolean)
  from public, anon, authenticated;
grant execute on function public.ob_eng_edit_accounts(uuid, text[], text[], boolean) to service_role;


-- =============================================================================
-- ob_eng_edit_leads — adicionar e remover leads (RF-12)
-- =============================================================================
-- Remover lead = alvo vira 'stopped'. É o gesto DO USUÁRIO, e é por isso que ele
-- tem status próprio: 'skipped' é a supressão automática do RF-09 que o tick
-- aplica (contrato #53), e confundir os dois faria o relatório dizer "a máquina
-- pulou" onde foi a pessoa que tirou.
--
-- Adicionar tem uma sutileza que o contrato #42 documenta e esta função é a única
-- que pode resolver: o ob_eng_load_targets NÃO ressuscita alvo parado — recarregar
-- um lead removido conta ele em `ja_no_alvo` e deixa como está, senão "adicionar
-- leads" desfaria em silêncio um "remover leads" anterior. Aqui o pedido é
-- EXPLÍCITO ("adicione este lead"), então revivemos — e só então chamamos a carga.
--
-- Mas o revive é seletivo, e a assimetria é deliberada:
--   stopped     -> volta      foi o usuário que tirou; é ele que está pedindo de volta
--   skipped     -> NÃO volta  supressão do RF-09 (empresa bloqueada / opt-out / já
--                             respondeu). O RF-09 é incondicional e não tem rota de
--                             "ignorar" (contrato #41). Reviver aqui seria uma porta
--                             dos fundos para reagir em quem pediu para parar — e a
--                             reação é pública e permanente.
--   no_profile  -> NÃO volta  o provedor não resolveu a URL; reviver sem corrigir a
--                             URL só repete a falha na próxima varredura.
--   exhausted   -> não é reviver: já atingiu o teto. Quem o traz de volta é subir
--                             max_per_lead, e disso cuida o tick (contrato #59).
create or replace function public.ob_eng_edit_leads(
  p_routine_id uuid,
  p_add        uuid[] default '{}'::uuid[],
  p_remove     uuid[] default '{}'::uuid[],
  p_dry_run    boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  v_r         record;
  v_add       uuid[] := coalesce(p_add,    '{}'::uuid[]);
  v_rem       uuid[] := coalesce(p_remove, '{}'::uuid[]);
  v_conflito  uuid[];
  v_rem_n     int := 0;
  v_rem_nf    int := 0;
  v_rev_n     int := 0;
  v_naorev    jsonb;
  v_naorem    jsonb;
  v_carga     jsonb := null;
  v_reacoes   int := 0;
  v_avisos    jsonb := '[]'::jsonb;
begin
  if p_dry_run then
    select * into v_r from public.ob_eng_routines where id = p_routine_id;
  else
    select * into v_r from public.ob_eng_routines where id = p_routine_id for no key update;
  end if;

  if v_r.id is null then
    raise exception 'ob_eng_edit_leads: rotina inexistente: %', p_routine_id
      using errcode = '22023';
  end if;

  if cardinality(v_add) = 0 and cardinality(v_rem) = 0 then
    return jsonb_build_object(
      'ok', true, 'dry_run', p_dry_run, 'aplicou', false, 'sem_mudanca', true,
      'routine_id', p_routine_id, 'routine_name', v_r.name,
      'removidos', 0, 'reativados', 0);
  end if;

  select array_agg(x) into v_conflito
    from unnest(v_add) x where x = any (v_rem);
  if v_conflito is not null then
    return jsonb_build_object(
      'ok', false, 'motivo', 'lead_em_add_e_remove', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'leads', to_jsonb(v_conflito),
      'sugestao', 'O mesmo lead esta na lista de adicionar e na de remover.');
  end if;

  -- ------------------------------------------------------------------- REMOVER
  if cardinality(v_rem) > 0 then
    -- Quantas reações essas pessoas JÁ receberam. Remover não desfaz nada
    -- (contrato #15) e a skill tem de dizer o número, igual ao parar.
    select count(*)::int into v_reacoes
      from public.ob_eng_actions a
     where a.routine_id = p_routine_id and a.status = 'reacted'
       and a.lead_id = any (v_rem);

    select count(*)::int into v_rem_nf
      from unnest(v_rem) x
     where not exists (select 1 from public.ob_eng_targets t
                        where t.routine_id = p_routine_id and t.lead_id = x);

    -- M1 do review da 7.0: remover so tira quem estava PARTICIPANDO. Antes o
    -- update pegava qualquer status <> 'stopped' e engolia 'skipped'/'no_profile';
    -- o revive, que so olha 'stopped', devolvia o lead a 'active' COM O
    -- error_reason APAGADO. Era porta dos fundos para o RF-09, que e
    -- INCONDICIONAL e nao tem rota de "ignorar" (contratos #41 e #72): bastava
    -- remover e adicionar de volta para lavar um opt-out. O tick reconferia a
    -- supressao antes de curtir (contrato #53) e evitava o ato publico, mas
    -- defesa em profundidade nao e desculpa para o buraco - e 'no_profile' nem
    -- backstop tinha.
    select jsonb_agg(jsonb_build_object(
             'lead_id', t.lead_id, 'status', t.status,
             'motivo', case t.status
                         when 'skipped'    then 'suprimido_rf09'
                         when 'no_profile' then 'perfil_nao_encontrado'
                         else t.status end,
             'error_reason', t.error_reason)
           order by t.lead_id)
      into v_naorem
      from public.ob_eng_targets t
     where t.routine_id = p_routine_id
       and t.lead_id = any (v_rem)
       and t.status in ('skipped', 'no_profile');

    if p_dry_run then
      select count(*)::int into v_rem_n
        from public.ob_eng_targets t
       where t.routine_id = p_routine_id and t.lead_id = any (v_rem)
         and t.status in ('active', 'exhausted');
    else
      -- locked_at volta a null: o alvo sai da rotina agora, e deixar o lock preso
      -- só faria o reclaim de 15 min esperar por nada.
      update public.ob_eng_targets
         set status = 'stopped', locked_at = null, updated_at = now()
       where routine_id = p_routine_id and lead_id = any (v_rem)
         and status in ('active', 'exhausted');
      get diagnostics v_rem_n = row_count;
    end if;
  end if;

  -- ----------------------------------------------------------------- ADICIONAR
  if cardinality(v_add) > 0 then
    -- O que NÃO vai ser revivido, e por quê. Devolver isso é o que impede a skill
    -- de dizer "adicionei" para um lead que continua fora - e o motivo importa: o
    -- usuario precisa saber que foi supressao, nao falha.
    select jsonb_agg(jsonb_build_object(
             'lead_id', t.lead_id, 'status', t.status,
             'motivo', case t.status
                         when 'skipped'    then 'suprimido_rf09'
                         when 'no_profile' then 'perfil_nao_encontrado'
                         when 'exhausted'  then 'teto_por_lead_atingido'
                         else t.status end,
             'error_reason', t.error_reason)
           order by t.lead_id)
      into v_naorev
      from public.ob_eng_targets t
     where t.routine_id = p_routine_id
       and t.lead_id = any (v_add)
       and t.status in ('skipped', 'no_profile', 'exhausted');

    if p_dry_run then
      select count(*)::int into v_rev_n
        from public.ob_eng_targets t
       where t.routine_id = p_routine_id and t.lead_id = any (v_add)
         and t.status = 'stopped';
    else
      -- Revive só o que o usuário tinha parado. O destino não é sempre 'active':
      -- um alvo que já bateu o teto volta como 'exhausted', que é a verdade — e o
      -- tick concorda com ela (contrato #59), em vez de mostrar 'active' por 10
      -- minutos até a próxima passada corrigir.
      update public.ob_eng_targets t
         set status = case when t.reactions_done >= v_r.max_per_lead
                           then 'exhausted' else 'active' end,
             error_reason = null,
             next_poll_at = now(),
             locked_at    = null,
             updated_at   = now()
       where t.routine_id = p_routine_id and t.lead_id = any (v_add)
         and t.status = 'stopped';
      get diagnostics v_rev_n = row_count;
    end if;

    -- A carga entra DEPOIS do revive, e não antes, por causa do contrato #37: o
    -- filtro de órfão é status='active', então um alvo revivido numa conta já
    -- removida da rotina só é reatribuído se a carga rodar depois dele. Chamar na
    -- ordem inversa devolveria o lead apontando para fora da rotina.
    v_carga := public.ob_eng_load_targets(p_routine_id, v_add, p_dry_run);
  end if;

  if not p_dry_run and (v_rem_n > 0 or v_rev_n > 0
                        or coalesce((v_carga->>'criados')::int, 0) > 0) then
    perform public.ob_eng_lifecycle_log(
      p_routine_id, 'edited', 'Leads da rotina de engajamento alterados',
      format('A rotina "%s" teve %s lead(s) removido(s), %s reativado(s) e %s novo(s).',
             v_r.name, v_rem_n, v_rev_n, coalesce((v_carga->>'criados')::int, 0)));
  end if;

  -- A carga pode ter RECUSADO (rotina encerrada, sem conta disponível). Sem este
  -- aviso o retorno diria ok:true com zero lead adicionado e a skill anunciaria um
  -- sucesso que não houve.
  if v_carga is not null and coalesce((v_carga->>'ok')::boolean, true) = false then
    v_avisos := v_avisos || to_jsonb(('carga_recusada:' || coalesce(v_carga->>'motivo', '?'))::text);
  end if;
  if v_reacoes > 0 then
    v_avisos := v_avisos || to_jsonb('reacoes_dos_removidos_permanecem_no_ar'::text);
  end if;
  if v_naorem is not null then
    v_avisos := v_avisos || to_jsonb('leads_nao_removidos'::text);
  end if;
  if v_naorev is not null then
    v_avisos := v_avisos || to_jsonb('leads_nao_reativados'::text);
  end if;
  if v_r.status = 'active' then
    v_avisos := v_avisos || to_jsonb('rotina_no_ar_dispara_no_proximo_ciclo'::text);
  end if;

  return jsonb_build_object(
    'ok',             true,
    'dry_run',        p_dry_run,
    'aplicou',        (not p_dry_run and (v_rem_n > 0 or v_rev_n > 0
                                         or coalesce((v_carga->>'criados')::int, 0) > 0)),
    'sem_mudanca',    false,
    'routine_id',     p_routine_id,
    'routine_name',   v_r.name,
    'routine_status', v_r.status,
    'removidos',            v_rem_n,
    'remover_nao_no_alvo',  v_rem_nf,
    -- quem ja estava fora por supressao ou falta de perfil: NAO vira 'stopped',
    -- para nao poder ser ressuscitado depois como se fosse gesto do usuario
    'nao_removidos',        coalesce(v_naorem, '[]'::jsonb),
    'reativados',           v_rev_n,
    'nao_reativados',       coalesce(v_naorev, '[]'::jsonb),
    -- o retorno inteiro da carga: é dele que sai o resumo de supressão do RF-16
    -- (empresas bloqueadas, opt-out, já respondeu, sem LinkedIn, duplicados).
    'carga',                coalesce(v_carga, 'null'::jsonb),
    'reacoes_dos_removidos_no_ar', v_reacoes,
    'avisos',               v_avisos);
end;
$fn$;

comment on function public.ob_eng_edit_leads(uuid, uuid[], uuid[], boolean) is
  'Adiciona e remove leads de uma rotina de engajamento (RF-12). Remover marca o alvo como '
  'stopped (o gesto do usuario, distinto do skipped que a supressao automatica usa) e nao '
  'desfaz reacao nenhuma. Adicionar revive alvo stopped - o unico caminho que ressuscita, ja '
  'que o ob_eng_load_targets nao o faz (contrato #42) - e NAO revive skipped (RF-09 e '
  'incondicional) nem no_profile; depois chama ob_eng_load_targets para os leads novos e para '
  'redistribuir. Dry-run nao escreve.';

revoke all on function public.ob_eng_edit_leads(uuid, uuid[], uuid[], boolean)
  from public, anon, authenticated;
grant execute on function public.ob_eng_edit_leads(uuid, uuid[], uuid[], boolean) to service_role;


-- =============================================================================
-- ob_eng_status — os quatro blocos do RF-14
-- =============================================================================
-- SECURITY DEFINER não é zelo: é o contrato #10. A view ob_eng_health é
-- security_invoker e li_senders/li_market_config estão com RLS ligada e ZERO
-- policy — fora do service_role o cap e o uso viriam null e o fuso cairia no
-- fallback de Nova York, ou seja, o relatório mentiria em silêncio.
--
-- O bloco `detalhe_por_lead` é o que substituiu o RF-11: sem rota de remoção
-- (contrato #15), ele é a ÚNICA lista do que existe para descurtir à mão. Por isso
-- ele carrega post_url (é por ele que uma pessoa abre o post), reacted_at e a conta
-- que reagiu — descurtir só funciona pela conta que curtiu.
--
-- p_lead_limit existe para a tela e default NULL = SEM LIMITE, porque a lista
-- completa é obrigação: uma rotina com N reações tem de devolver as N URLs. Quando
-- o limite corta, `detalhe_truncado` vem true — um relatório que corta em silêncio
-- viraria uma lista de remoção incompleta, e o que sobrar fica público para sempre.
create or replace function public.ob_eng_status(
  p_routine_id uuid,
  p_lead_id    uuid default null,   -- um lead só (o pedido de "desfazer" da 9.3b)
  p_lead_limit int  default null    -- null = lista completa
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  v_r          record;
  v_h          record;
  v_detalhe    jsonb;
  v_det_n      int;
  v_leads_ok   int;
  v_reacted    int;
  v_sem_url    int;
  v_falhas24   int;
  v_sentinelas jsonb;
  v_contas     jsonb;
  v_cand       int;
  v_ult_falha  jsonb;
  v_motor      jsonb := 'null'::jsonb;
begin
  select * into v_r from public.ob_eng_routines where id = p_routine_id;
  if v_r.id is null then
    raise exception 'ob_eng_status: rotina inexistente: %', p_routine_id
      using errcode = '22023';
  end if;

  select * into v_h from public.ob_eng_health where routine_id = p_routine_id;

  select count(*)::int, count(distinct lead_id)::int
    into v_reacted, v_leads_ok
    from public.ob_eng_actions
   where routine_id = p_routine_id and status = 'reacted';

  -- Se isto for > 0 o ledger voltou a gravar sem URL: o endereco entregue acima
  -- esta sendo DERIVADO do post_id, nao registrado. E o alarme do bug que o
  -- review da 7.0 achou no corpo que o tick manda para a edge.
  select count(*)::int into v_sem_url
    from public.ob_eng_actions
   where routine_id = p_routine_id and status = 'reacted' and post_url is null;

  -- ------------------------------------------------------------------ BLOCO 3
  -- Detalhe por lead = a LISTA DE REMOÇÃO MANUAL. Só entram leads com pelo menos
  -- uma reação: o bloco é a lista do que existe para remover, e encher com quem
  -- não recebeu nada diluiria justamente isso. Quem não recebeu está contado no
  -- bloco de progresso.
  with react as (
    select a.lead_id, a.target_id,
           jsonb_agg(jsonb_build_object(
             -- COALESCE RETROATIVO (review da 7.0): conserta tambem as linhas que o
             -- tick gravou sem URL antes do fix. post_id e NOT NULL e tem
             -- CHECK (post_id like 'urn:li:%'), e este e o formato canonico do endereco
             -- de um post no LinkedIn. A lista de remocao manual NAO pode ter item sem
             -- endereco: sem ele a curtida fica publica e ilocalizavel (contrato #1).
             'post_url',  coalesce(a.post_url,
                             'https://www.linkedin.com/feed/update/' || a.post_id || '/'),
             'post_id',    a.post_id,
             'reagiu_em',  a.reacted_at,
             'reacao',     a.reaction_type,
             'conta',      a.unipile_account_id,
             -- QUEM CURTIU, PELO NOME (review da 9.0). So a conta que reagiu consegue
             -- descurtir, e o usuario nao pode ver o unipile_account_id - entao sem o
             -- nome AQUI a lista de remocao manual nao e acionavel. O nome sai do
             -- LEDGER (a.unipile_account_id), nunca do alvo: `assigned_account_id` e a
             -- conta de HOJE, e uma redistribuicao (ob_eng_edit_accounts, #76) a troca.
             -- Depois disso o nome do alvo mandaria descurtir pelo perfil ERRADO, e a
             -- curtida ficaria publica para sempre com uma instrucao que nao funciona.
             'conta_nome', sr.display_name,
             'resumo',     a.post_summary)
             order by a.reacted_at) as reacoes,
           count(*)::int as total
      from public.ob_eng_actions a
      left join public.li_senders sr on sr.unipile_account_id = a.unipile_account_id
     where a.routine_id = p_routine_id
       and a.status = 'reacted'
       and (p_lead_id is null or a.lead_id = p_lead_id)
     group by a.lead_id, a.target_id
  ), lista as (
    select r.lead_id,
           nullif(trim(coalesce(l.first_name, '') || ' ' || coalesce(l.last_name, '')), '') as nome,
           jsonb_build_object(
             'lead_id',      r.lead_id,
             'nome',         nullif(trim(coalesce(l.first_name, '') || ' '
                                      || coalesce(l.last_name, '')), ''),
             'empresa',      l.company,
             'cargo',        l.title,
             'linkedin_url', l.linkedin_url,
             -- NOME EXPLICITO (review da 9.0): esta e a conta ATRIBUIDA hoje, que nao
             -- e necessariamente a que curtiu. Chamar isto de `conta_nome` convidava a
             -- skill a imprimi-lo como "perfil que curtiu" - e depois de uma
             -- redistribuicao isso e falso. Quem curtiu vive em publicacoes[].conta_nome.
             'conta_atribuida',      t.assigned_account_id,
             'conta_atribuida_nome', s.display_name,
             'status_alvo',  t.status,
             'total_reacoes', r.total,
             'publicacoes',  r.reacoes) as obj
      from react r
      join public.ob_leads l on l.id = r.lead_id
      left join public.ob_eng_targets t on t.id = r.target_id
      left join public.li_senders s on s.unipile_account_id = t.assigned_account_id
     order by 2 nulls last, 1
     limit p_lead_limit
  )
  select coalesce(jsonb_agg(lista.obj order by lista.nome nulls last, lista.lead_id), '[]'::jsonb),
         count(*)::int
    into v_detalhe, v_det_n
    from lista;

  -- ------------------------------------------------------------------ BLOCO 4
  -- Falhas: a view conta o ledger, que é reescrito no retry (contrato #11) — um
  -- 'failed' que virou 'reacted' some de lá. O número honesto de histórico vem do
  -- log append-only. Os dois são reportados, com nomes que dizem o que cada um é.
  select count(*)::int into v_falhas24
    from public.ob_eng_events
   where routine_id = p_routine_id
     and event_type = 'li_react_failed'
     and created_at > now() - interval '24 hours';

  select jsonb_agg(jsonb_build_object('motivo', er, 'leads', n) order by n desc, er)
    into v_sentinelas
    from (select coalesce(error_reason, 'sem_erro') as er, count(*)::int as n
            from public.ob_eng_targets
           where routine_id = p_routine_id and error_reason is not null
           group by 1) q;

  select jsonb_agg(jsonb_build_object(
           'post_url', a.post_url, 'lead_id', a.lead_id,
           'motivo', a.error_reason, 'quando', a.updated_at)
         order by a.updated_at desc)
    into v_ult_falha
    from (select * from public.ob_eng_actions
           where routine_id = p_routine_id and status = 'failed'
           order by updated_at desc limit 5) a;

  select count(*)::int into v_cand
    from public.ob_eng_post_candidates where routine_id = p_routine_id;

  -- Contas: a view já traz cap/usado/reservado/restante (contrato #67). O que ela
  -- não traz e o painel precisa é se a conta está DENTRO da janela agora e se o
  -- balde de leitura foi semeado — sem read_tokens a conta nunca varre (contrato
  -- #61) e a rotina fica parada sem nenhum erro aparecendo.
  select jsonb_agg(
           u || jsonb_build_object(
             -- 'em_janela' sozinho e so o relogio, e dizia "sim" para conta
             -- DESCONECTADA. Quem responde "essa conta pode reagir agora?" e o par.
             'janela_horaria_aberta', public.ob_li_in_window(u->>'account'),
             'pode_agir_agora', (coalesce((u->>'sender_active')::boolean, false)
                                  and public.ob_li_in_window(u->>'account')
                                  and coalesce((u->>'left_today')::int, 0) > 0),
             'sem_balde_de_leitura',
               (select s.read_tokens is null from public.li_senders s
                 where s.unipile_account_id = u->>'account'))
           order by u->>'display_name')
    into v_contas
    from jsonb_array_elements(coalesce(v_h.accounts_usage, '[]'::jsonb)) u;

  -- O motor está andando? É a primeira pergunta quando "nada aconteceu", e sem ela
  -- a resposta honesta seria um encolher de ombros. Envelopado: se o cron não for
  -- legível daqui, o status inteiro não pode cair por causa disso.
  begin
    select jsonb_build_object(
             'ultima_execucao', d.start_time,
             'resultado',       d.status,
             'mensagem',        d.return_message)
      into v_motor
      from cron.job j
      join cron.job_run_details d on d.jobid = j.jobid
     where j.jobname = 'ob_eng_tick'
     order by d.start_time desc
     limit 1;
  exception when others then
    v_motor := 'null'::jsonb;
  end;

  return jsonb_build_object(
    'ok',           true,
    'routine_id',   p_routine_id,
    'routine_name', v_r.name,
    'status',       v_r.status,
    'gerado_em',    now(),

    -- BLOCO 1 — progresso e tempo restante
    'progresso', jsonb_build_object(
      'status',            v_r.status,
      'starts_at',         v_r.starts_at,
      'ends_at',           v_r.ends_at,
      'duracao_dias',      v_r.duration_days,
      'dias_restantes',    v_h.days_left,
      'decorrido_pct',     v_h.elapsed_pct,
      'fuso_da_rotina',    v_h.business_tz,
      'alvos_total',       coalesce(v_h.targets_total, 0),
      'alvos_ativos',      coalesce(v_h.targets_active, 0),
      'alvos_parados',     coalesce(v_h.targets_stopped, 0),
      'alvos_exauridos',   coalesce(v_h.targets_exhausted, 0),
      'alvos_sem_perfil',  coalesce(v_h.targets_no_profile, 0),
      'alvos_suprimidos',  coalesce(v_h.targets_skipped, 0),
      'cobertura_pct',     v_h.coverage_pct,
      'cobertura_alcancavel_pct', v_h.coverage_reachable_pct,
      'leads_sem_reacao',  greatest(coalesce(v_h.targets_total, 0) - v_leads_ok, 0)),

    -- BLOCO 2 — volume
    'volume', jsonb_build_object(
      'reacoes',            v_reacted,
      'reacoes_hoje',       coalesce(v_h.reactions_today, 0),
      'reacoes_por_dia',    v_h.reactions_per_day,
      'leads_alcancados',   v_leads_ok,
      'posts_reprovados_na_triagem', coalesce(v_h.posts_screened_out, 0),
      'posts_avaliados',    v_cand,
      'primeira_reacao',    v_h.first_reacted_at,
      'ultima_reacao',      v_h.last_reacted_at),

    -- BLOCO 3 — detalhe por lead = LISTA DE REMOÇÃO MANUAL (substitui o RF-11)
    'detalhe_por_lead', v_detalhe,
    -- p_lead_id filtra a lista inteira, entao comparar com o total da rotina
    -- acusava truncamento onde nada foi cortado - e essa e a chamada da 9.3b.
    'detalhe_truncado', (p_lead_id is null and p_lead_limit is not null
                          and v_det_n < v_leads_ok),
    'remocao_manual', jsonb_build_object(
      'total_no_ar',      v_reacted,
      'leads_com_reacao', v_leads_ok,
      'listados',         v_det_n,
      'sem_url_no_ledger', v_sem_url,
      'como', 'Nao existe desfazer automatico no v1: o LinkedIn, pelo nosso provedor, '
           || 'nao permite remover a reacao por integracao. A remocao e manual, post a '
           || 'post, PELA CONTA QUE REAGIU (publicacoes[].conta_nome, que vem do '
           || 'registro - nao a conta atribuida hoje). Faca isso ANTES de apagar o lead: '
           || 'depois da exclusao o endereco do post se perde e a curtida continua publica.'),

    -- BLOCO 4 — erros e saúde
    'saude', jsonb_build_object(
      'reacoes_com_falha_agora', coalesce(v_h.reactions_failed, 0),
      'falhas_24h',              v_falhas24,
      'taxa_falha_pct',          v_h.failure_pct,
      'leads_sem_post',          coalesce(v_h.leads_no_post, 0),
      'sentinelas',              coalesce(v_sentinelas, '[]'::jsonb),
      'ultimas_falhas',          coalesce(v_ult_falha, '[]'::jsonb),
      'contas_total',            coalesce(v_h.accounts_total, 0),
      'contas_na_rotina',        coalesce(v_h.accounts_active, 0),
      'contas',                  coalesce(v_contas, '[]'::jsonb),
      'observacao_taxa_falha',
        'reacoes_com_falha_agora e taxa_falha_pct leem o registro atual, que e reescrito '
     || 'quando uma reacao e retentada com sucesso; falhas_24h vem do log append-only e '
     || 'e o numero honesto de historico.'),

    'motor', coalesce(v_motor, 'null'::jsonb));
end;
$fn$;

comment on function public.ob_eng_status(uuid, uuid, int) is
  'Relatorio de uma rotina de engajamento nos quatro blocos do RF-14: progresso/tempo '
  'restante, volume, detalhe por lead e erros/saude. O detalhe por lead e a LISTA DE REMOCAO '
  'MANUAL que substituiu o RF-11 (post_url + quando + a conta que reagiu, agrupados por '
  'lead); p_lead_limit default NULL devolve a lista completa e p_lead_id filtra um lead so. '
  'O nome da conta que curtiu vem do LEDGER em publicacoes[].conta_nome; o do lead '
  '(conta_atribuida_nome) e a conta de hoje e muda numa redistribuicao - nao use aquele '
  'para instruir remocao manual. SECURITY DEFINER porque ob_eng_health e security_invoker '
  'sobre tabelas com RLS e zero policy (contrato #10).';

revoke all on function public.ob_eng_status(uuid, uuid, int)
  from public, anon, authenticated;
grant execute on function public.ob_eng_status(uuid, uuid, int) to service_role;


-- =============================================================================
-- ob_eng_create_routine — criar a rotina (RF-01)
-- =============================================================================
-- Entrou DEPOIS do review, que apontou a assimetria: o contrato #70 justificou
-- puxar o `ob_eng_activate` para a 7.0 com "sem ela a skill teria de dar UPDATE
-- cru, que e o que 'as RPCs sao a API' proibe" — e o mesmo argumento vale inteiro
-- para o INSERT. Sem esta funcao as validacoes (reacao, tetos, mercado, contas)
-- chegariam na skill como 23514/23503 crus, para ela traduzir na marra a um
-- usuario nao-tecnico.
--
-- A rotina NASCE `paused`, sempre — nao ha parametro para criar ativa. E o
-- nao-negociavel do CLAUDE.md ("build paused, activate last"): ativar e o gesto
-- que comeca a produzir reacoes publicas e permanentes, e tem de ser um ato
-- separado, com o resumo de seguranca do RF-16 na frente (ob_eng_activate).
-- `starts_at` fica NULL pelo mesmo motivo — quem o carimba e a ativacao, e o
-- `ends_at` e derivado por trigger (contrato #6).
--
-- NAO grava evento de ciclo de vida, de proposito: rotina pausada e inerte, o
-- evento que importa e o `activated`, e quem/quando criou ja esta em
-- `created_by`/`created_at`. Manter a tabela do contrato #74 como esta evita que a
-- 8.0 poste no Discord a cada rascunho.
create or replace function public.ob_eng_create_routine(
  p_name                 text,
  p_market               text    default 'us',
  p_reaction_type        text    default 'linkedin_like',
  p_duration_days        int     default 7,
  p_accounts             text[]  default '{}'::text[],
  p_max_per_lead         int     default 3,
  p_max_per_lead_per_day int     default 1,
  p_screen_enabled       boolean default true,
  p_backfill_recent      int     default 1,
  p_source_campaign_id   uuid    default null,
  p_created_by           text    default null,
  p_dry_run              boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  c_reacoes constant text[] := array['linkedin_like','linkedin_celebrate','linkedin_support',
                                     'linkedin_love','linkedin_insightful','linkedin_funny'];
  v_nome     text;
  v_market   text;
  v_contas   text[];
  v_mc       record;
  v_inexist  jsonb;
  v_pool     jsonb;
  v_fora     jsonb;
  v_pool_n   int := 0;
  v_id       uuid;
  v_avisos   jsonb := '[]'::jsonb;
begin
  v_nome   := btrim(coalesce(p_name, ''));
  v_market := lower(btrim(coalesce(p_market, '')));
  -- dedup preservando o que o usuario mandou; conta repetida na lista nao e erro
  v_contas := array(select distinct x from unnest(coalesce(p_accounts, '{}'::text[])) x
                     where btrim(coalesce(x,'')) <> '');

  if v_nome = '' then
    return jsonb_build_object('ok', false, 'motivo', 'nome_vazio', 'dry_run', p_dry_run,
      'sugestao', 'A rotina precisa de um nome para voce encontra-la depois.');
  end if;

  -- A skill resolve rotina por NOME. Dois objetos vivos com o mesmo nome fazem
  -- "status do engajamento X" virar pergunta ambigua — e a resposta errada aqui e
  -- um relatorio sobre a rotina errada. Nome de rotina ja ENCERRADA e reutilizavel.
  if exists (select 1 from public.ob_eng_routines r
              where lower(btrim(r.name)) = lower(v_nome) and r.status <> 'completed') then
    return jsonb_build_object('ok', false, 'motivo', 'nome_duplicado', 'dry_run', p_dry_run,
      'nome', v_nome,
      'sugestao', 'Ja existe uma rotina em andamento com esse nome. Escolha outro nome '
               || 'ou edite a que ja existe.');
  end if;

  -- market tem FK para li_market_config (contrato #7). Sem esta guarda o erro
  -- chegaria na skill como 23503.
  select * into v_mc from public.li_market_config where market = v_market;
  if v_mc.market is null then
    return jsonb_build_object('ok', false, 'motivo', 'mercado_invalido', 'dry_run', p_dry_run,
      'valor', v_market,
      'aceitos', coalesce((select jsonb_agg(m.market order by m.market)
                             from public.li_market_config m), '[]'::jsonb),
      'sugestao', 'Esse mercado nao tem janela de horario configurada.');
  end if;

  if not (coalesce(p_reaction_type, '') = any (c_reacoes)) then
    return jsonb_build_object('ok', false, 'motivo', 'reacao_invalida', 'dry_run', p_dry_run,
      'valor', p_reaction_type, 'aceitas', to_jsonb(c_reacoes),
      'sugestao', 'Escolha uma das reacoes suportadas pelo LinkedIn.');
  end if;

  if coalesce(p_duration_days, 0) <= 0 then
    return jsonb_build_object('ok', false, 'motivo', 'duracao_invalida', 'dry_run', p_dry_run,
      'valor', p_duration_days,
      'sugestao', 'A duracao tem de ser de pelo menos 1 dia.');
  end if;

  -- os dois tetos, juntos: o CHECK e composto (contrato do schema da 2.0)
  if coalesce(p_max_per_lead, 0) <= 0 or coalesce(p_max_per_lead_per_day, 0) <= 0
     or p_max_per_lead_per_day > p_max_per_lead then
    return jsonb_build_object('ok', false, 'motivo', 'teto_invalido', 'dry_run', p_dry_run,
      'max_por_lead', p_max_per_lead, 'max_por_lead_por_dia', p_max_per_lead_per_day,
      'sugestao', 'O teto por dia tem de ser maior que zero e nao pode passar do teto total.');
  end if;

  if coalesce(p_backfill_recent, -1) < 0 then
    return jsonb_build_object('ok', false, 'motivo', 'backfill_invalido', 'dry_run', p_dry_run,
      'valor', p_backfill_recent,
      'sugestao', 'O numero de publicacoes antigas a considerar nao pode ser negativo.');
  end if;

  if p_source_campaign_id is not null
     and not exists (select 1 from public.ob_campaigns c where c.id = p_source_campaign_id) then
    return jsonb_build_object('ok', false, 'motivo', 'campanha_inexistente', 'dry_run', p_dry_run,
      'source_campaign_id', p_source_campaign_id,
      'sugestao', 'A campanha de origem informada nao existe.');
  end if;

  -- Rotina sem conta nao pode ser ativada (ob_eng_activate devolve
  -- sem_conta_disponivel), entao criar uma seria fabricar um objeto inutil — a
  -- mesma familia do contrato #40. O RF-01 ja pede as contas na criacao.
  if cardinality(v_contas) = 0 then
    return jsonb_build_object('ok', false, 'motivo', 'sem_conta', 'dry_run', p_dry_run,
      'sugestao', 'Escolha pelo menos uma conta do LinkedIn para a rotina reagir.');
  end if;

  select jsonb_agg(x order by x) into v_inexist
    from unnest(v_contas) x
   where not exists (select 1 from public.li_senders s where s.unipile_account_id = x);
  if v_inexist is not null then
    return jsonb_build_object('ok', false, 'motivo', 'conta_inexistente', 'dry_run', p_dry_run,
      'contas', v_inexist,
      'sugestao', 'Essas contas nao existem na lista de remetentes do LinkedIn.');
  end if;

  -- POOL x FORA: o mesmo predicado do ob_eng_load_targets e do ob_eng_activate.
  select count(*)::int,
         jsonb_agg(jsonb_build_object(
           'unipile_account_id', s.unipile_account_id, 'display_name', s.display_name,
           'market', lower(s.market), 'daily_react_cap', coalesce(s.daily_react_cap, 80))
           order by s.display_name nulls last, s.unipile_account_id)
    into v_pool_n, v_pool
    from public.li_senders s
   where s.unipile_account_id = any (v_contas)
     and s.active and coalesce(s.daily_react_cap, 80) > 0;

  select jsonb_agg(jsonb_build_object(
           'unipile_account_id', s.unipile_account_id, 'display_name', s.display_name,
           'daily_react_cap', s.daily_react_cap,
           'motivo', case when not coalesce(s.active, false) then 'desconectada'
                          else 'sem_cota_de_reacao' end)
         order by s.unipile_account_id)
    into v_fora
    from public.li_senders s
   where s.unipile_account_id = any (v_contas)
     and (not coalesce(s.active, false) or coalesce(s.daily_react_cap, 80) = 0);

  -- A JANELA e o fuso vem da CONTA, nunca da rotina (contratos #21 e #54). Uma
  -- rotina 'br' operada por conta 'us' reage em horario de Nova York, e o usuario
  -- tem de saber disso ANTES — e a Fase 0 que a 9.0 precisa.
  if exists (select 1 from public.li_senders s
              where s.unipile_account_id = any (v_contas)
                and lower(s.market) is distinct from v_market) then
    v_avisos := v_avisos || to_jsonb('contas_de_outro_mercado'::text);
  end if;
  if v_fora is not null then
    v_avisos := v_avisos || to_jsonb('conta_sem_cota_ou_desconectada'::text);
  end if;
  if not coalesce(v_mc.active, false) then
    v_avisos := v_avisos || to_jsonb('mercado_com_janela_inativa'::text);
  end if;
  if not p_screen_enabled then
    -- desligar a triagem tira a UNICA barreira antes de um ato publico e permanente
    v_avisos := v_avisos || to_jsonb('triagem_desligada_sem_barreira'::text);
  end if;

  if not p_dry_run then
    -- status NAO e parametro: nasce paused, sempre. starts_at fica NULL — quem o
    -- carimba e o ob_eng_activate, e o ends_at e derivado por trigger (contrato #6).
    insert into public.ob_eng_routines (
      name, status, market, reaction_type, duration_days, starts_at,
      screen_enabled, max_per_lead, max_per_lead_per_day, backfill_recent,
      source_campaign_id, created_by)
    values (v_nome, 'paused', v_market, p_reaction_type, p_duration_days, null,
            p_screen_enabled, p_max_per_lead, p_max_per_lead_per_day, p_backfill_recent,
            p_source_campaign_id, p_created_by)
    returning id into v_id;

    insert into public.ob_eng_accounts (routine_id, unipile_account_id, is_active)
    select v_id, x, true from unnest(v_contas) x;
  end if;

  return jsonb_build_object(
    'ok',             true,
    'dry_run',        p_dry_run,
    'aplicou',        (not p_dry_run),
    'routine_id',     v_id,
    'routine_name',   v_nome,
    'routine_status', 'paused',
    'configuracao', jsonb_build_object(
      'mercado',              v_market,
      'fuso',                 v_mc.business_tz,
      'janela',               format('%s:00-%s:00%s', v_mc.hour_start, v_mc.hour_end,
                                     case when v_mc.days_mon_fri then ' seg-sex' else '' end),
      'reacao',               p_reaction_type,
      'duracao_dias',         p_duration_days,
      'triagem_ia',           p_screen_enabled,
      'max_por_lead',         p_max_per_lead,
      'max_por_lead_por_dia', p_max_per_lead_per_day,
      'backfill_recente',     p_backfill_recent,
      'source_campaign_id',   p_source_campaign_id),
    'contas',         coalesce(v_pool, '[]'::jsonb),
    'contas_no_pool', v_pool_n,
    'contas_fora',    coalesce(v_fora, '[]'::jsonb),
    -- a rotina nasce inerte de proposito; o proximo passo NAO e automatico
    'proximo_passo',  'A rotina foi criada PAUSADA e nao faz nada ainda. Carregue os leads '
                   || 'e depois ative: a ativacao mostra o resumo de seguranca e e ela que '
                   || 'comeca a produzir reacoes publicas e permanentes.',
    'avisos',         v_avisos);
end;
$fn$;

comment on function public.ob_eng_create_routine(text, text, text, int, text[], int, int, boolean, int, uuid, text, boolean) is
  'Cria uma rotina de engajamento (RF-01), SEMPRE com status paused e starts_at nulo: ativar e '
  'ato separado (ob_eng_activate), porque e ele que comeca a produzir reacoes publicas e '
  'permanentes. Valida nome, mercado, reacao, tetos, backfill, campanha de origem e contas '
  'devolvendo motivo legivel em vez de 23514/23503, e recusa nome duplicado de rotina viva '
  '(a skill resolve rotina por nome). Avisa quando a conta e de outro mercado - a janela vem '
  'da CONTA (#21/#54). Nao grava evento de ciclo de vida: rotina pausada e inerte. Dry-run '
  'nao escreve.';

revoke all on function public.ob_eng_create_routine(text, text, text, int, text[], int, int, boolean, int, uuid, text, boolean)
  from public, anon, authenticated;
grant execute on function public.ob_eng_create_routine(text, text, text, int, text[], int, int, boolean, int, uuid, text, boolean)
  to service_role;
