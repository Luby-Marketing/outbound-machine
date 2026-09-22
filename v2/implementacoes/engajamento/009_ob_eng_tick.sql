-- =============================================================================
-- 009_ob_eng_tick.sql — Tarefa 6.0
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- O MOTOR RECORRENTE do subsistema de engajamento. Quatro funcoes:
--
--   ob_eng_lead_suppression(uuid[])  -> quem NAO pode ser engajado, e por que
--   ob_eng_targets_cap_sweep(...)    -> o teto TOTAL por lead, num lugar so (BUG-06)
--   ob_eng_post_min_posted_at(conta) -> o corte de ano vigente, num lugar so
--   ob_eng_tick(dry_run, batch, skip_window) -> a varredura recorrente
--
-- O tick faz, nesta ordem:
--   1. encerra rotina que passou de ends_at            (RF-13) + evento de ciclo de vida
--   2. exaure/ressuscita alvo pelo teto TOTAL do lead   (RF-05)
--   3. monta o orcamento de reacao por conta            (RF-07, teto GLOBAL por conta)
--   4. escolhe o lote de reacao (fila da 4.0) e o lote de varredura
--   5. reaplica supressao em runtime nos DOIS lotes     (RF-09, defensivo)
--   6. dispara react  -> unipile-push      (pg_net)
--   7. dispara scan   -> ob-eng-scan-posts (pg_net)
--
-- >>> A REGRA QUE MANDA NESTE ARQUIVO
-- O RF-11 saiu do escopo do v1: esta instancia da Unipile NAO TEM rota de remocao
-- de reacao (contrato #15). Toda reacao que sair daqui e PUBLICA e PERMANENTE.
-- Por isso todo teto abaixo e limite de DANO, nao so protecao da conta, e toda
-- duvida se resolve para o lado de NAO disparar. Nunca suba um teto nem acelere o
-- tick para um teste passar mais rapido.
--
-- >>> POR QUE O EVENTO DE CICLO DE VIDA NAO VAI PARA ob_eng_events
-- Porque nao cabe: ob_eng_events.target_id e lead_id sao NOT NULL e o CHECK de
-- event_type so tem os quatro valores de REACAO. Uma rotina encerrada nao tem
-- alvo nem lead — e exatamente a armadilha do ob_activities (contrato #20), uma
-- tabela abaixo. O encerramento vai para ob_alert_log com transition='fired',
-- que e o padrao one-shot que ob_bounce_watch e ob_bounce_guard ja usam (o
-- open/recover e do reconcile, que e outra faixa). A 8.0 le dali.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) ob_eng_lead_suppression — RF-09 em runtime
-- -----------------------------------------------------------------------------
-- >>> CORPO SUPERADO em 2026-09-16 (tarefa 3.0 de prd-comentarios-linkedin). O
-- corpo vivo e a referencia da conferencia arquivo = banco (#111) passaram a ser
-- os de 022_ob_eng_lead_suppression_opt_out.sql: o predicado de opt-out (a coluna
-- opt_out da base, a CTE sup e a CTE parou) virou uma chamada a ob_lead_opt_out
-- (021), o dono unico das quatro fontes. Bloqueio, resposta, prioridade, assinatura
-- e grants nao mudaram, e o resultado e o mesmo para todo lead (suite 022). Este
-- corpo fica como registro do que a 6.0 aplicou. Banco novo: este arquivo, depois
-- a 021, depois a 022.
--
-- Os MESMOS predicados que a 5.0 aplica na carga (contrato #35), reaplicados no
-- tick porque o mundo muda entre carregar e reagir: a pessoa responde, pede
-- descadastro, ou a empresa dela entra na lista de bloqueio depois do load.
--
-- POR QUE E UMA FUNCAO SEPARADA, E NAO UMA COPIA DENTRO DO TICK
-- Duas copias do mesmo criterio divergem — foi assim que o opt-out da 5.0 ficou
-- com uma fonte contra tres de "ja respondeu" e 6 pessoas reais passariam. Aqui
-- ha UM lugar so, e a suite da 6.0 guarda a fronteira: a asercao 77 roda o MESMO
-- lote pela ob_eng_load_targets (dry-run) e por esta funcao e exige contagem
-- igual nos tres motivos; as asercoes 55-58 e 72-76 exercitam cada uma das sete
-- fontes sozinha, com os booleanos de ob_leads em false. Mexeu em um lado, tem
-- de mexer no outro — e a suite avisa.
--
-- A 5.0 NAO foi refatorada para chamar esta funcao de proposito: la o CTE `base`
-- e materializado uma vez e serve a SEIS finalidades (bloqueio, opt-out,
-- resposta, bounce, sem-linkedin e o dedup por pessoa), sobre lotes de dezenas de
-- milhares de leads. Trocar aquilo por uma chamada de funcao recalcularia base e
-- pioraria o plano do caminho quente sem remover nenhuma duplicacao real.
create or replace function public.ob_eng_lead_suppression(p_lead_ids uuid[])
returns table (lead_id uuid, motivo text)
language sql
stable
security definer
set search_path to 'public'
as $$
  with base as (
    select l.id,
           (l.do_not_contact or l.unsubscribed) as opt_out,
           nullif(lower(btrim(l.email)), '') as email_norm,
           public.norm_domain(split_part(lower(btrim(l.email)), '@', 2)) as email_dom,
           public.norm_name(l.company) as comp_norm
      from public.ob_leads l
     where l.id = any(p_lead_ids)
  ),
  bc as (
    -- NUNCA use a coluna gerada block_company.name_norm: ela e NULL sempre que a
    -- empresa tem dominio (52 de 54), entao o nivel "provavel" nunca casaria e a
    -- consulta devolveria zero PARECENDO que ninguem esta bloqueado.
    select public.norm_name(company_name) as nome_norm, domain_norm
      from public.block_company where blocked
  ),
  bloq as (
    -- os dois niveis da secao 4 de bloqueio-empresas.md: com e-mail casa por
    -- DOMINIO (certeza), sem e-mail casa por NOME (provavel).
    select b.id as lead_id from base b join bc on bc.domain_norm = b.email_dom
     where b.email_norm is not null
    union
    select b.id from base b join bc on bc.nome_norm = b.comp_norm
     where b.email_norm is null
  ),
  sup as (
    select value, reason from public.ob_suppression where type = 'email'
  ),
  parou as (
    -- QUATRO fontes (contrato #35). Os booleanos de ob_leads nao sao preenchidos
    -- sempre. 'bounce' NAO entra: e-mail morto nao e recusa de contato (#45).
    select b.id as lead_id from base b where b.opt_out
    union
    select b.id from base b join public.ob_enrollments en on en.lead_id = b.id
     where en.status in ('unsubscribed', 'do_not_contact')
    union
    select b.id from base b join public.ob_activities ac on ac.lead_id = b.id
     where ac.event_type in ('enrollment_stopped_unsubscribe', 'enrollment_stopped_complaint')
    union
    select b.id from base b join sup on sup.value = b.email_norm
     where sup.reason in ('unsubscribe', 'complaint', 'manual')
  ),
  respondeu as (
    -- TRES fontes (contrato #35). messages_received.lead_id e TEXT e boa parte
    -- das linhas nem e uuid: o cast tem de ser b.id::text, nunca m.lead_id::uuid,
    -- que estoura com 22P02 (contrato #34).
    select b.id as lead_id
      from base b join public.ob_activities ac on ac.lead_id = b.id
     where ac.event_type in ('enrollment_stopped_reply', 'reply_received_no_stop')
    union
    select b.id
      from base b join public.ob_enrollments en on en.lead_id = b.id
     where en.status = 'replied'
    union
    select b.id
      from base b join public.messages_received m on m.lead_id = b.id::text
     where coalesce(m.reply_type, '') not in ('auto_reply', 'bounce_report')
  )
  -- mesma prioridade da 5.0 (contrato #41): bloqueio > opt-out > respondeu.
  select b.id,
         case when bl.lead_id is not null then 'empresa_bloqueada'
              when pa.lead_id is not null then 'opt_out'
              else 'ja_respondeu'
         end
    from base b
    left join bloq      bl on bl.lead_id = b.id
    left join parou     pa on pa.lead_id = b.id
    left join respondeu rp on rp.lead_id = b.id
   where bl.lead_id is not null or pa.lead_id is not null or rp.lead_id is not null;
$$;

comment on function public.ob_eng_lead_suppression(uuid[]) is
'RF-09 em runtime: dado um lote de leads, devolve quem NAO pode ser engajado e por que (prioridade empresa_bloqueada > opt_out > ja_respondeu). Mesmos predicados da carga da 5.0 (contrato #35), num lugar so. GUARDA CONTRA DIVERGENCIA: a asercao 77 da suite da 6.0 roda o MESMO lote pela ob_eng_load_targets (dry-run) e por esta funcao e exige contagem igual nos tres motivos; as asercoes 55-58 e 72-76 exercitam cada uma das sete fontes sozinha, com os booleanos de ob_leads em false. Mexeu em um lado, tem de mexer no outro.';

revoke all on function public.ob_eng_lead_suppression(uuid[]) from public, anon, authenticated;
grant execute on function public.ob_eng_lead_suppression(uuid[]) to service_role;

-- -----------------------------------------------------------------------------
-- 1b) ob_eng_targets_cap_sweep — o teto TOTAL por lead, num lugar so  (BUG-06)
-- -----------------------------------------------------------------------------
-- Exaurir (active e reactions_done >= max_per_lead) e ressuscitar (exhausted e
-- reactions_done < max_per_lead). Ate o BUG-06 (QA de 2026-09-11) essa regra tinha
-- tres donos: a FASE 2 do tick (dry e real), a projecao do ob_eng_edit_routine e,
-- por omissao, o ob_eng_activate, que contava so `active` e nunca ressuscitava.
-- Como o tick so varre rotina ACTIVE, uma rotina PAUSADA com todos os alvos no teto
-- ficava sem saida: subir o teto prometia "voltam a ativos", religar recusava
-- sem_alvo, e a carga nao ressuscita ninguem (#42). A licao do #53 outra vez: um
-- predicado, uma funcao, e quem precisa dele chama.
--
-- p_max_per_lead so existe para PROJETAR um teto ainda nao gravado (a edicao simula
-- antes de aplicar). Em modo real e recusado: aplicar com um teto diferente do da
-- rotina gravaria um estado que a rotina nao tem.
--
-- Quem escolhe as rotinas e o chamador. O tick passa as ACTIVE — pausar continua
-- significando que o motor nao escreve nada daquela rotina (RF-10) — e a ativacao
-- passa a propria rotina, no ato de liga-la.
create or replace function public.ob_eng_targets_cap_sweep(
  p_routine_ids  uuid[],
  p_dry_run      boolean default true,
  p_max_per_lead integer default null
) returns table (exauridos integer, revividos integer)
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
begin
  if not p_dry_run and p_max_per_lead is not null then
    raise exception 'ob_eng_targets_cap_sweep: p_max_per_lead so vale em dry-run (projecao)'
      using errcode = '22023';
  end if;

  if p_dry_run then
    return query
    select (count(*) filter (where t.status = 'active'
                               and t.reactions_done >= coalesce(p_max_per_lead, r.max_per_lead)))::int,
           (count(*) filter (where t.status = 'exhausted'
                               and t.reactions_done <  coalesce(p_max_per_lead, r.max_per_lead)))::int
      from public.ob_eng_targets t
      join public.ob_eng_routines r on r.id = t.routine_id
     where t.routine_id = any (coalesce(p_routine_ids, '{}'::uuid[]));
    return;
  end if;

  -- exaurir ANTES de ressuscitar, a ordem que a FASE 2 sempre teve
  with x as (
    update public.ob_eng_targets t set status = 'exhausted', updated_at = now()
      from public.ob_eng_routines r
     where r.id = t.routine_id
       and t.routine_id = any (coalesce(p_routine_ids, '{}'::uuid[]))
       and t.status = 'active' and t.reactions_done >= r.max_per_lead
    returning 1
  ) select count(*)::int into exauridos from x;

  with x as (
    update public.ob_eng_targets t set status = 'active', updated_at = now()
      from public.ob_eng_routines r
     where r.id = t.routine_id
       and t.routine_id = any (coalesce(p_routine_ids, '{}'::uuid[]))
       and t.status = 'exhausted' and t.reactions_done < r.max_per_lead
    returning 1
  ) select count(*)::int into revividos from x;

  return next;
end;
$fn$;

comment on function public.ob_eng_targets_cap_sweep(uuid[], boolean, integer) is
'Teto TOTAL por lead (RF-05), num lugar so (BUG-06): exaure alvo active com reactions_done >= max_per_lead e ressuscita exhausted com reactions_done < max_per_lead, nas rotinas passadas. Dry-run so conta, e aceita p_max_per_lead para projetar um teto ainda nao gravado. Chamada pela FASE 2 do ob_eng_tick (rotinas active), pela projecao do ob_eng_edit_routine e pelo ob_eng_activate no ato de ligar.';

revoke all on function public.ob_eng_targets_cap_sweep(uuid[], boolean, integer) from public, anon, authenticated;
grant execute on function public.ob_eng_targets_cap_sweep(uuid[], boolean, integer) to service_role;

-- -----------------------------------------------------------------------------
-- 1c) ob_eng_post_min_posted_at — a trava de ANO VIGENTE, num lugar so
-- -----------------------------------------------------------------------------
-- Decisao da Karime em 2026-09-11, depois do primeiro dia da piloto: a rotina curtiu
-- posts de marco e de junho, e o candidato de uma terceira pessoa era de 2024. Regra:
-- so e elegivel post publicado a partir de 1o de janeiro do ano corrente. "Publicacoes
-- antigas" (backfill_recent) continua valendo, mas so dentro do ano.
--
-- O ano e o do fuso da CONTA que reage (a mesma escolha do #54 para a janela e o teto
-- do dia), com o fallback do tick (America/New_York) para conta sem mercado. A
-- diferenca so aparece nas horas em volta da meia-noite de 31/12.
--
-- DOIS consumidores, UM dono (licao do #53): a edge ob-eng-scan-posts pede o corte
-- antes de listar posts e nao grava candidato de ano anterior (nem gasta triagem com
-- ele); o ob_eng_tick aplica o mesmo corte no lote de reacao, que e o que cobre a
-- virada do ano (candidato de dezembro que nao saiu ate 31/12) e o candidato gravado
-- antes de a trava existir.
create or replace function public.ob_eng_post_min_posted_at(p_account_id text)
returns timestamptz
language sql
stable
security definer
set search_path = public, pg_temp
as $fn$
  select date_trunc('year', now() at time zone z.tz) at time zone z.tz
    from (select coalesce(
                   (select mc.business_tz
                      from public.li_senders s
                      join public.li_market_config mc on mc.market = lower(s.market)
                     where s.unipile_account_id = p_account_id),
                   'America/New_York') as tz) z;
$fn$;

comment on function public.ob_eng_post_min_posted_at(text) is
'Trava de ANO VIGENTE (2026-09-11): devolve 1o de janeiro do ano corrente, meia-noite no fuso do mercado da conta (fallback America/New_York). Post publicado antes disso, ou sem data, nao e elegivel para reacao. Um dono so: chamada pela edge ob-eng-scan-posts antes de listar posts e pelo lote de reacao do ob_eng_tick.';

revoke all on function public.ob_eng_post_min_posted_at(text) from public, anon, authenticated;
grant execute on function public.ob_eng_post_min_posted_at(text) to service_role;

-- -----------------------------------------------------------------------------
-- 2) ob_eng_tick — o motor recorrente  (v3: teto DURO por reserva)
-- -----------------------------------------------------------------------------
-- Tarefa 6.0 — ob_eng_tick v3: o teto por conta virou DURO (M-1 do review).
--
-- C-1  a varredura nao tinha teto por conta. Agora reserva no balde de LEITURA do
--      motor (ob_li_reserve_read / li_senders.read_tokens), o mesmo que a
--      ob-profile-insights usa. Sem isso, 50 varreduras por tick na mesma conta,
--      6 ticks/hora, cada uma com 1 lookup + ate 3 paginas de posts.
-- C-2  reacao 'failed' era retentada para sempre, a cada ~20 min, e — com
--      max_per_lead_per_day=1 — consumia a vaga do dia, deixando o lead com ZERO
--      reacao permanentemente. Agora ha classe de erro, backoff e desistencia.
-- M-1  pg_try_advisory_xact_lock (v2) FECHOU os ticks sobrepostos, mas nao os
--      SEQUENCIAIS: o orcamento saia do ledger, que a edge escreve depois, entao
--      dois ticks a 10 min de distancia com o pg_net atrasado liam o mesmo numero.
--      A v3 RESERVA no ato do disparo (ob_eng_reserve_react) — o teto deixou de ser
--      contado e passou a ser duro. O advisory lock continua, para o caso sobreposto.
-- M-4  screen_enabled reconferido: ligar a triagem no meio nao pode deixar passar
--      candidato enfileirado sem triagem.
-- N-1  starts_at no futuro passa a ser respeitado.
-- N-3  routines_completed conta transicao, nao tentativa.
-- N-4  done_today passa a contar 'reacted'+'undone', igual ao orcamento da conta.
-- N-5  retorno antecipado quando nao ha conta em janela (o comentario dizia que
--      fora da janela "so roda os sweeps"; agora e verdade).
create or replace function public.ob_eng_tick(
  p_dry_run     boolean default true,
  p_batch_size  integer default 50,
  p_skip_window boolean default false
) returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  -- Reclaim por IDADE (contrato #22): a varredura destrava sozinha nas saidas com
  -- alvo conhecido, mas as guardas que rodam antes de ler o corpo (405/403/401/500/
  -- 400) nao tem target_id, e uma edge que morre no meio (timeout, deploy, OOM) nao
  -- roda linha nenhuma. Sem isto o alvo fica travado para sempre.
  c_reclaim   constant interval := interval '15 minutes';
  -- C-2: espera entre tentativas de um post que falhou, e prazo depois do qual
  -- desistimos dele. 2h e o mesmo backoff transitorio que a ob-eng-scan-posts usa.
  c_retry_wait constant interval := interval '2 hours';
  c_retry_give_up constant interval := interval '24 hours';

  v_base    text := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1';
  v_anon    text := 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InBidmpzaXhscW51emNucWFoYnh1Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NTg3MjgyMTAsImV4cCI6MjA3NDMwNDIxMH0.Mr5ACCfDeHwq5eQln3SkF8mA3RlyJkGnRVlzv6J28oE';
  v_secret  text;
  v_headers jsonb;
  v_body    jsonb;

  r  record;
  v_left      int; v_burst int; v_fired_tick int; v_inwin boolean;
  v_read_left int; v_reserve text; v_reserve_react text; v_claimed boolean;
  v_tick_cnt  int;
  v_tz        text; v_hstart int; v_next timestamptz;

  v_completed  int := 0;
  v_exhausted  int := 0;
  v_revived    int := 0;
  v_suppressed int := 0;
  v_react      int := 0;
  v_scan       int := 0;
  v_skip_cap   int := 0;
  v_skip_burst int := 0;
  v_skip_win   int := 0;
  v_skip_sup   int := 0;
  v_skip_read  int := 0;
  v_deferred   int := 0;
  v_lock_busy  int := 0;
begin
  if p_batch_size is null or p_batch_size <= 0 then p_batch_size := 50; end if;

  -- M-1: o pg_cron NAO pula uma execucao quando a anterior ainda esta rodando, e o
  -- orcamento por conta e lido do ledger (que a edge escreve depois, de forma
  -- assincrona). Dois ticks sobrepostos leriam o mesmo react_left e cada um
  -- dispararia ate o burst. O lock e de TRANSACAO: solta sozinho no commit, entao
  -- nao existe caminho em que fique preso.
  if not pg_try_advisory_xact_lock(hashtext('ob_eng_tick')) then
    return jsonb_build_object('ok', true, 'skipped', 'tick_em_andamento',
                              'dry_run', p_dry_run);
  end if;

  select decrypted_secret into v_secret
    from vault.decrypted_secrets where name = 'LI_PUSH_SECRET' limit 1;

  -- ===========================================================================
  -- FASE 1 — RF-13: encerrar rotina que passou da duracao
  -- ===========================================================================
  for r in
    select id, name, ends_at from public.ob_eng_routines
     where status = 'active' and ends_at is not null and now() >= ends_at
     order by ends_at
  loop
    if p_dry_run then
      v_completed := v_completed + 1;
    else
      -- o `and status='active'` nao e redundante: e ele que impede dois ticks
      -- concorrentes de gravarem dois eventos de encerramento para a mesma rotina.
      update public.ob_eng_routines set status = 'completed', updated_at = now()
       where id = r.id and status = 'active';
      if found then
        -- N-3: contar aqui dentro. Contar antes do update faria o contador reportar
        -- uma transicao que outro tick fez.
        v_completed := v_completed + 1;
        -- 8.0: aqui havia um INSERT proprio em ob_alert_log (contrato #49), o que
        -- fazia deste o segundo escritor da mesma linha. Agora passa pelo
        -- ob_eng_lifecycle_log: grava a MESMA linha e, como o evento `completed` e
        -- notificavel, avisa a edge ob-engine-alert - o encerramento por duracao
        -- (RF-13) chega ao Discord como os outros tres gestos, sem codigo novo aqui.
        perform public.ob_eng_lifecycle_log(
          r.id, 'completed', 'Rotina de engajamento encerrada',
          format('A rotina "%s" chegou ao fim da duracao (%s) e foi encerrada automaticamente.',
                 r.name, to_char(r.ends_at, 'YYYY-MM-DD HH24:MI')),
          'ob_eng_tick');
      end if;
    end if;
  end loop;

  -- ===========================================================================
  -- FASE 2 — teto TOTAL por lead (RF-05): exaurir e ressuscitar
  -- ===========================================================================
  -- Ressuscitar parece zelo excessivo e nao e: max_per_lead e editavel, e sem este
  -- ramo um alvo exaurido no teto 3 continuaria parado para sempre depois de o
  -- usuario subir o teto para 5 — sem nenhuma sentinela dizendo por que. So mexe em
  -- 'exhausted'; 'stopped', 'no_profile' e 'skipped' nao voltam sozinhos.
  --
  -- Todo sweep e escopado em rotina ACTIVE: pausar tem de significar que o tick nao
  -- escreve NADA daquela rotina (RF-10, parada de emergencia).
  --
  -- BUG-06: a regra mora em ob_eng_targets_cap_sweep, a MESMA que a ativacao aplica
  -- ao ligar uma rotina parada. Aqui o escopo continua sendo so as rotinas active.
  select s.exauridos, s.revividos into v_exhausted, v_revived
    from public.ob_eng_targets_cap_sweep(
           array(select id from public.ob_eng_routines where status = 'active'),
           p_dry_run) s;

  -- ===========================================================================
  -- FASE 3 — orcamento por conta: reacao (RF-07) e LEITURA (C-1)
  -- ===========================================================================
  -- REACAO: o teto e POR CONTA e GLOBAL — soma TODAS as rotinas, no fuso do mercado
  -- DA CONTA (contratos #5 e #43), o mesmo criterio do accounts_usage da view
  -- ob_eng_health.
  --
  -- LEITURA: `read_left` e o balde de leitura do motor (li_senders.read_tokens,
  -- padrao 20 de burst e 60/h), a MESMA formula do ob_li_reserve_read. Varrer e uma
  -- leitura na conta de uma pessoa real que tambem manda convite em campanha viva;
  -- sem isto o unico limite da varredura era o p_batch_size, que e global.
  -- Isto NAO contraria o contrato #5: ele diz que REAGIR nao consome os baldes — e
  -- nao consome. Quem consome e a VARREDURA, que e leitura de verdade.
  --
  -- A janela tambem vem da conta, nao da rotina (contrato #21): e a conta que decide
  -- o DIA, porque e assim que a ob_eng_record_action grava last_reacted_on.
  drop table if exists tmp_eng_budget;
  create temp table tmp_eng_budget on commit drop as
  select s.unipile_account_id as account_id,
         coalesce(mc.business_tz, 'America/New_York') as tz,
         coalesce(mc.hour_start, 9) as hour_start,
         -- M-1: a folga desconta o MAIOR entre o ledger de hoje e as reservas de
         -- hoje. So o ledger subestimava (a edge escreve depois); so a reserva
         -- perderia reacao gravada por fora do tick. O maior dos dois nunca mente
         -- para menos. Esta e a projecao LOCAL, que mantem o dry-run honesto — a
         -- autoridade e a ob_eng_reserve_react, chamada no disparo.
         greatest(coalesce(s.daily_react_cap, 0)
                  - greatest(coalesce(u.used_today, 0),
                             case when s.react_reserved_on
                                     = (now() at time zone coalesce(mc.business_tz,'America/New_York'))::date
                                  then s.react_reserved_count else 0 end), 0) as react_left,
         floor(least(coalesce(s.read_tokens_max, 20),
                     coalesce(s.read_tokens, 0)
                     + extract(epoch from (now() - coalesce(s.read_tokens_refilled_at, now())))
                       * coalesce(s.read_refill_per_hour, 60) / 3600.0))::int as read_left,
         coalesce(s.burst_per_tick, 3) as burst,
         0 as fired_tick,
         coalesce(public.ob_li_in_window(s.unipile_account_id), false) as in_window
    from public.li_senders s
    left join public.li_market_config mc on mc.market = lower(s.market)
    left join lateral (
      select count(*)::int as used_today
        from public.ob_eng_actions y
       where y.unipile_account_id = s.unipile_account_id
         and y.status in ('reacted', 'undone')
         and y.reacted_at is not null
         and (y.reacted_at at time zone coalesce(mc.business_tz, 'America/New_York'))::date
           = (now()        at time zone coalesce(mc.business_tz, 'America/New_York'))::date
    ) u on true
   -- li_senders.active E conferido aqui, e isso NAO contraria o contrato #32: aquele
   -- diz que a VARREDURA nao confere (o corte fica no ultimo ponto antes do LinkedIn,
   -- o unipile-push) e que a 6.0 nao deve SUPOR que ela filtrou.
   where s.active;
  create unique index on tmp_eng_budget (account_id);

  -- N-5: fora da janela nao ha o que fazer alem dos sweeps acima. Sair aqui evita
  -- montar dois lotes e rodar a supressao (que faz join em ob_activities,
  -- ob_enrollments, messages_received, ob_suppression e block_company) ~90 vezes por
  -- dia para nada. Antes o comentario prometia isso e o codigo nao cumpria.
  if not p_skip_window and not exists (select 1 from tmp_eng_budget b where b.in_window) then
    -- devolve o MESMO conjunto de chaves do caminho completo, so que zerado. Um
    -- retorno com menos chaves obrigaria todo chamador (7.0, 9.0) a tratar null, e a
    -- primeira vez que alguem esquecesse daria erro so de madrugada.
    return jsonb_build_object(
      'ok',                  true,
      'dry_run',             p_dry_run,
      'batch_size',          p_batch_size,
      'skip_window',         p_skip_window,
      'fora_da_janela',      true,
      'routines_completed',  v_completed,
      'targets_exhausted',   v_exhausted,
      'targets_revived',     v_revived,
      'targets_suppressed',  0,
      'react_fired',         0,
      'scan_fired',          0,
      'skipped_cap',         0,
      'skipped_burst',       0,
      'skipped_window',      0,
      'skipped_suppressed',  0,
      'skipped_read_tokens', 0,
      'deferred_cap',        0,
      'lock_busy',           0,
      'push_secret_present', (v_secret is not null));
  end if;

  -- ===========================================================================
  -- FASE 4 — os dois lotes
  -- ===========================================================================
  -- LOTE DE REACAO: a fila da 4.0. O nucleo e o contrato #21; o que foi acrescentado
  -- e filtro A MAIS: conta viva, lock livre, reclaim, starts_at e a politica de
  -- retentativa.
  --   - `screen_safe = true or not screen_enabled` (M-4) em vez do `is not false`
  --     original: `null` so deveria existir com triagem desligada, mas isso era uma
  --     invariante da EDGE, que vive em outro repositorio. Se o usuario LIGAR a
  --     triagem numa rotina em andamento (7.0), todo candidato enfileirado antes
  --     passaria sem a unica barreira que existe antes de um ato permanente.
  --   - C-2, a politica de retentativa. 'failed' continua voltando para a fila, mas:
  --     erro que a edge classificou como PERMANENTE (`[permanent]`) ou post que sumiu
  --     (`[post_not_found]`) nao volta nunca; o resto espera 2h entre tentativas e e
  --     abandonado depois de 24h. Sem isso um post apagado era retentado a cada ~20
  --     min para sempre e — com max_per_lead_per_day = 1 — consumia a vaga do dia
  --     toda vez, deixando o lead com ZERO reacao permanentemente e sem sentinela.
  --   - a ordem poe o NUNCA TENTADO na frente do que ja falhou, pelo mesmo motivo.
  drop table if exists tmp_eng_react;
  create temp table tmp_eng_react on commit drop as
  select * from (
    select c.id as cand_id, c.routine_id, c.target_id, c.lead_id,
           -- post_url viaja junto ate a edge de proposito (achado do review da 7.0):
           -- sem ele o ledger grava post_url NULL e a LISTA DE REMOCAO MANUAL do
           -- RF-14 — a unica contrapartida de ter tirado o RF-11 do escopo — nasce
           -- sem endereco nenhum. Contrato #1: "grave tambem post_url; e por ele que
           -- uma pessoa abre o post e descurta".
           c.post_id, c.post_url, c.posted_at,
           t.assigned_account_id as account_id,
           t.reactions_done,
           r2.reaction_type, r2.max_per_lead, r2.max_per_lead_per_day,
           (led.status is null) as nunca_tentado,
           -- N-4: 'reacted'+'undone', a MESMA regra do orcamento da conta (FASE 3).
           -- Antes esta contava so 'reacted'. Como 'undone' e inalcancavel no v1 as
           -- duas davam no mesmo, mas eram duas regras lendo a mesma realidade.
           (select count(*)
              from public.ob_eng_actions a2
             where a2.target_id = t.id and a2.status in ('reacted', 'undone')
               and a2.reacted_at is not null
               and (a2.reacted_at at time zone coalesce(mc.business_tz, 'America/New_York'))::date
                 = (now()        at time zone coalesce(mc.business_tz, 'America/New_York'))::date
           ) as done_today
      from public.ob_eng_post_candidates c
      join public.ob_eng_targets   t  on t.id = c.target_id
      join public.ob_eng_routines  r2 on r2.id = c.routine_id
      join public.li_senders       s  on s.unipile_account_id = t.assigned_account_id
      left join public.li_market_config mc on mc.market = lower(s.market)
      left join public.ob_eng_actions led
             on led.target_id = c.target_id and led.post_id = c.post_id
     where r2.status = 'active'
       and t.status  = 'active'
       and s.active
       and (r2.starts_at is null or now() >= r2.starts_at)
       and (t.locked_at is null or t.locked_at < now() - c_reclaim)
       and t.reactions_done < r2.max_per_lead
       and (c.screen_safe = true or r2.screen_enabled = false)
       -- Trava de ANO VIGENTE (2026-09-11): so post publicado a partir de 1o de janeiro,
       -- no fuso da conta. A edge ja nao grava candidato de ano anterior; esta clausula
       -- cobre a virada do ano e o candidato gravado antes da trava. posted_at NULL nao
       -- passa (comparar com NULL nao e verdadeiro): sem data, nao da para provar o ano.
       -- Dono do corte: ob_eng_post_min_posted_at, o mesmo que a edge chama.
       and c.posted_at >= public.ob_eng_post_min_posted_at(t.assigned_account_id)
       and (
             led.status is null
          or (led.status = 'failed'
              and coalesce(led.error_reason, '') not like '%[post_not_found]%'
              and coalesce(led.error_reason, '') not like '%[permanent]%'
              and led.updated_at < now() - c_retry_wait
              and led.created_at > now() - c_retry_give_up)
           )
  ) q
   where q.done_today < q.max_per_lead_per_day
   order by q.nunca_tentado desc, q.posted_at desc nulls last
   limit p_batch_size;

  -- LOTE DE VARREDURA: quem esta devido a um poll.
  -- O next_poll_at nasce now() para TODOS na carga da 5.0 (nao ha jitter la), entao
  -- no primeiro tick depois de um load de 5.000 alvos todos estao devidos de uma vez.
  -- Quem dimensiona isso e o p_batch_size E, desde o review, o balde de leitura da
  -- conta (C-1) — que e o limite que protege a conta de verdade.
  drop table if exists tmp_eng_poll;
  create temp table tmp_eng_poll on commit drop as
  select t.id as target_id, t.routine_id, t.lead_id,
         t.assigned_account_id as account_id, t.next_poll_at
    from public.ob_eng_targets t
    join public.ob_eng_routines r2 on r2.id = t.routine_id
    join public.li_senders      s  on s.unipile_account_id = t.assigned_account_id
   where r2.status = 'active'
     and t.status  = 'active'
     and s.active
     and (r2.starts_at is null or now() >= r2.starts_at)
     and t.reactions_done < r2.max_per_lead
     and t.next_poll_at <= now()
     and (t.locked_at is null or t.locked_at < now() - c_reclaim)
   order by t.next_poll_at
   limit p_batch_size;

  -- ===========================================================================
  -- FASE 5 — RF-09 em runtime, sobre os DOIS lotes
  -- ===========================================================================
  -- A checagem gasta uma consulta so e cobre exatamente os alvos sobre os quais este
  -- tick pode AGIR — que e o que importa: o que precisa estar suprimido nao e a linha
  -- da tabela, e o ato publico.
  drop table if exists tmp_eng_supp;
  create temp table tmp_eng_supp on commit drop as
  select lead_id, motivo from public.ob_eng_lead_suppression(
    array(select lead_id from tmp_eng_react union select lead_id from tmp_eng_poll)
  );
  create unique index on tmp_eng_supp (lead_id);

  select count(*)::int into v_suppressed from tmp_eng_supp;

  if not p_dry_run and v_suppressed > 0 then
    -- 'skipped', nao 'stopped': 'stopped' e o gesto do USUARIO (RF-10, tarefa 7.0).
    -- A sentinela usa o escape err:% do CHECK — os tres literais reservados
    -- (no_posts, profile_not_found, account_unavailable) sao da varredura.
    update public.ob_eng_targets t
       set status = 'skipped',
           error_reason = left('err:' || sp.motivo, 200),
           locked_at = null,
           updated_at = now()
      from tmp_eng_supp sp
     where t.lead_id = sp.lead_id
       and t.status = 'active'
       and t.id in (select target_id from tmp_eng_react
                    union select target_id from tmp_eng_poll);
  end if;

  -- ===========================================================================
  -- FASE 6 — disparar as reacoes
  -- ===========================================================================
  -- tmp_eng_tickcnt conta o que ESTE tick ja disparou por alvo. Sem ele, um lead com
  -- 5 candidatos e max_per_lead_per_day=1 receberia 5 curtidas: o done_today foi
  -- medido UMA vez, na montagem do lote, e o ledger so e escrito quando a edge
  -- responde — depois deste laco terminar.
  drop table if exists tmp_eng_tickcnt;
  create temp table tmp_eng_tickcnt (target_id uuid primary key, n int not null) on commit drop;

  for r in select * from tmp_eng_react order by nunca_tentado desc, posted_at desc nulls last loop

    if exists (select 1 from tmp_eng_supp x where x.lead_id = r.lead_id) then
      v_skip_sup := v_skip_sup + 1; continue;
    end if;

    select b.react_left, b.burst, b.fired_tick, b.in_window
      into v_left, v_burst, v_fired_tick, v_inwin
      from tmp_eng_budget b where b.account_id = r.account_id;

    -- RF-08. Fora da janela o tick e no-op nos DOIS modos: em dry-run tambem, para o
    -- numero que o usuario le ser o numero que o real faria (contrato #38).
    if not coalesce(v_inwin, false) and not p_skip_window then
      v_skip_win := v_skip_win + 1; continue;
    end if;

    -- RF-07: bateu o teto do dia, ADIA — o candidato fica na fila e o alvo continua
    -- active. Nada se perde; so nao sai hoje.
    if coalesce(v_left, 0) <= 0 then v_skip_cap := v_skip_cap + 1; continue; end if;

    if coalesce(v_fired_tick, 0) >= coalesce(v_burst, 3) then
      v_skip_burst := v_skip_burst + 1; continue;
    end if;

    select coalesce(k.n, 0) into v_tick_cnt from tmp_eng_tickcnt k where k.target_id = r.target_id;
    v_tick_cnt := coalesce(v_tick_cnt, 0);
    if r.reactions_done + v_tick_cnt >= r.max_per_lead          then continue; end if;
    if r.done_today     + v_tick_cnt >= r.max_per_lead_per_day  then continue; end if;

    if not p_dry_run then
      -- Trava o alvo na PRIMEIRA reacao dele neste tick. Nas seguintes o lock ja e
      -- nosso — reivindicar de novo daria "not found" e perderia a segunda reacao de
      -- um lead com max_per_lead_per_day > 1.
      --
      -- Quem solta este lock e o reclaim de 15 min, nao o unipile-push: aquela edge
      -- nao escreve em ob_eng_targets.locked_at (so a varredura escreve).
      v_claimed := false;
      if v_tick_cnt = 0 then
        update public.ob_eng_targets
           set locked_at = now(), updated_at = now()
         where id = r.target_id
           and (locked_at is null or locked_at < now() - c_reclaim);
        if not found then v_lock_busy := v_lock_busy + 1; continue; end if;
        v_claimed := true;
      end if;

      -- M-1: A RESERVA. Daqui para baixo a cota do dia ja esta debitada, mesmo que a
      -- edge demore a escrever o ledger — que era exatamente a janela pela qual dois
      -- ticks sequenciais estouravam o teto.
      v_reserve_react := public.ob_eng_reserve_react(r.account_id);
      if v_reserve_react is distinct from 'ok' then
        -- devolve o lock que ACABAMOS de tomar. Se o lock ja era nosso (2a reacao do
        -- mesmo lead neste tick), deixa como esta: quem o solta e o reclaim.
        if v_claimed then
          update public.ob_eng_targets set locked_at = null, updated_at = now()
           where id = r.target_id;
        end if;
        v_skip_cap := v_skip_cap + 1;
        -- e zera a folga LOCAL da conta: se a reserva recusou, os proximos candidatos
        -- dela neste mesmo tick nao tem por que tentar de novo.
        update tmp_eng_budget set react_left = 0 where account_id = r.account_id;
        continue;
      end if;

      v_headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || v_anon,
        'x-li-secret', coalesce(v_secret, ''));
      v_body := jsonb_build_object(
        'action',        'react',
        'routine_id',    r.routine_id,
        'target_id',     r.target_id,
        'lead_id',       r.lead_id,
        'account_id',    r.account_id,
        'post_id',       r.post_id,
        -- a edge le body.post_url e repassa para ob_eng_record_action; sem esta
        -- linha ela recebia undefined e gravava NULL (review da 7.0).
        'post_url',      r.post_url,
        'reaction_type', r.reaction_type);
      perform net.http_post(v_base || '/unipile-push', v_body, '{}'::jsonb, v_headers, 25000);
    end if;

    update tmp_eng_budget set react_left = react_left - 1, fired_tick = fired_tick + 1
     where account_id = r.account_id;
    insert into tmp_eng_tickcnt (target_id, n) values (r.target_id, 1)
      on conflict (target_id) do update set n = tmp_eng_tickcnt.n + 1;
    v_react := v_react + 1;
  end loop;

  -- ===========================================================================
  -- FASE 7 — disparar as varreduras
  -- ===========================================================================
  for r in select * from tmp_eng_poll order by next_poll_at loop

    if exists (select 1 from tmp_eng_supp x where x.lead_id = r.lead_id) then
      v_skip_sup := v_skip_sup + 1; continue;
    end if;

    -- alvo que ja reagiu neste tick esta com o nosso lock e ja teve o dia dele.
    if exists (select 1 from tmp_eng_tickcnt k where k.target_id = r.target_id) then
      continue;
    end if;

    select b.react_left, b.read_left, b.in_window, b.tz, b.hour_start
      into v_left, v_read_left, v_inwin, v_tz, v_hstart
      from tmp_eng_budget b where b.account_id = r.account_id;

    if not coalesce(v_inwin, false) and not p_skip_window then
      v_skip_win := v_skip_win + 1; continue;
    end if;

    -- Conta sem cota de REACAO hoje: nao adianta varrer. Varrer custa leitura da
    -- mesma conta que manda convite em campanha viva, e o candidato encontrado nao
    -- poderia ser usado hoje. Adia para a abertura da janela de amanha, com jitter de
    -- ate 59 min (RF-07: adia, nao perde).
    if coalesce(v_left, 0) <= 0 then
      v_deferred := v_deferred + 1;
      if not p_dry_run then
        v_next := (((now() at time zone v_tz)::date + 1) + make_interval(hours => v_hstart))
                    at time zone v_tz
                  + make_interval(mins => (random() * 59)::int);
        update public.ob_eng_targets set next_poll_at = v_next, updated_at = now()
         where id = r.target_id;
      end if;
      continue;
    end if;

    -- C-1: o balde de LEITURA da conta. Aqui NAO adiamos o next_poll_at: o alvo
    -- continua devido e volta no proximo tick, quando o balde tiver refeito (60/h).
    -- Adiar para amanha por falta de token seria punir o lead por um limite de ritmo
    -- que se resolve em um minuto.
    if coalesce(v_read_left, 0) <= 0 then
      v_skip_read := v_skip_read + 1; continue;
    end if;

    if not p_dry_run then
      -- A reserva de verdade e esta, no balde compartilhado do motor (a
      -- ob-profile-insights bebe do mesmo). O read_left acima e a projecao local que
      -- mantem o dry-run honesto; esta chamada e a autoridade, e pode recusar se
      -- outro processo gastou os tokens entre a FASE 3 e agora.
      v_reserve := public.ob_li_reserve_read(r.account_id);
      if v_reserve is distinct from 'ok' then
        v_skip_read := v_skip_read + 1; continue;
      end if;

      update public.ob_eng_targets
         set locked_at = now(), updated_at = now()
       where id = r.target_id
         and (locked_at is null or locked_at < now() - c_reclaim);
      if not found then v_lock_busy := v_lock_busy + 1; continue; end if;

      -- A edge resolve conta e linkedin_url por conta propria (de
      -- ob_eng_targets.assigned_account_id e de ob_leads) — o corpo NAO os carrega, de
      -- proposito. Ela tambem solta o locked_at em toda saida com alvo conhecido e
      -- reagenda o next_poll_at (20-24h no sucesso, 2h no erro transitorio).
      v_headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || v_anon,
        'x-li-secret', coalesce(v_secret, ''));
      v_body := jsonb_build_object(
        'routine_id', r.routine_id,
        'target_id',  r.target_id,
        'lead_id',    r.lead_id);
      perform net.http_post(v_base || '/ob-eng-scan-posts', v_body, '{}'::jsonb, v_headers, 25000);
    end if;

    update tmp_eng_budget set read_left = read_left - 1 where account_id = r.account_id;
    v_scan := v_scan + 1;
  end loop;

  return jsonb_build_object(
    'ok',                  true,
    'dry_run',             p_dry_run,
    'batch_size',          p_batch_size,
    'skip_window',         p_skip_window,
    'routines_completed',  v_completed,
    'targets_exhausted',   v_exhausted,
    'targets_revived',     v_revived,
    'targets_suppressed',  v_suppressed,
    'react_fired',         v_react,
    'scan_fired',          v_scan,
    'skipped_cap',         v_skip_cap,
    'skipped_burst',       v_skip_burst,
    'skipped_window',      v_skip_win,
    'skipped_suppressed',  v_skip_sup,
    'skipped_read_tokens', v_skip_read,
    'deferred_cap',        v_deferred,
    'lock_busy',           v_lock_busy,
    'push_secret_present', (v_secret is not null));
end;
$fn$;

comment on function public.ob_eng_tick(boolean, integer, boolean) is
'Motor recorrente do engajamento (RF-05/07/08/09/13/15). Encerra rotina vencida, exaure/ressuscita alvo pelo teto do lead, reserva a cota de reacao no teto DURO por conta (ob_eng_reserve_react) e o balde de LEITURA da conta (ob_li_reserve_read), reaplica supressao e dispara react (unipile-push) e scan (ob-eng-scan-posts) por pg_net. Serializado por pg_try_advisory_xact_lock: o pg_cron nao pula execucao sobreposta. Dry-run percorre a mesma classificacao e nao escreve nada. Agendado no minuto 9,19,29,39,49,59 (jobid 59) — mas escalonar o cron nao escalona o trafego: o pg_net drena em rajada depois.';

revoke all on function public.ob_eng_tick(boolean, integer, boolean) from public, anon, authenticated;
grant execute on function public.ob_eng_tick(boolean, integer, boolean) to service_role;

-- -----------------------------------------------------------------------------
-- 3) Agendamento pg_cron  (aplicado em 2026-09-10, jobid 59)
-- -----------------------------------------------------------------------------
-- MINUTO: 9,19,29,39,49,59 sao os UNICOS livres (contrato #12). Ja tomados:
--   0,2,4..58  ob_tick_email (*/2)      1,11,21..  warmup_tick (11-23h)
--   3,13,23..  ob_drain_email           5,15,25..  ob_tick_linkedin
--   7 (hora)   ob_reply_mailboxes_sync  0,15,30,45 ob_engine_alert e ob_tp_sync
--
-- E LEMBRE: escalonar o cron NAO escalona o trafego. O pg_net enfileira e drena em
-- rajada ~2 min depois (medido no motor: 17 chamadas em 1 segundo). O que o minuto
-- 9 compra e distancia do DRENO do ob_tick_linkedin (~7,17,27) - a unica outra
-- fonte de trafego Unipile - e nao a distancia do cron dele.
--
-- TODO DIA, nao so dias uteis (diferente do ob_tick_linkedin): a janela comercial
-- (days_mon_fri) ja impede reagir no fim de semana, mas o encerramento por ends_at
-- (RF-13) nao deveria esperar ate segunda. Fora da janela o tick e no-op de reacao
-- e so roda os sweeps, que sao baratos.
--
-- BATCH 50: teto de CADA fase. O limitador real de reacao e o daily_react_cap por
-- conta (80), nao este numero: 10 contas x burst 3 = 30 disparos por tick no pior
-- caso, e o cap diario corta bem antes. Na varredura, 50/tick x ~54 ticks na janela
-- = ate 2.700 leitura/dia, mas cada lead so e varrido 1x/dia (next_poll_at).
select cron.schedule(
  'ob_eng_tick',
  '9,19,29,39,49,59 * * * *',
  $cron$select public.ob_eng_tick(false, 50, false)$cron$
);

-- Parada de emergencia da rotina (nao do cron):
--   UPDATE ob_eng_routines SET status='paused' WHERE id='<ROUTINE_ID>';
-- Parada do motor inteiro:
--   SELECT cron.unschedule('ob_eng_tick');
