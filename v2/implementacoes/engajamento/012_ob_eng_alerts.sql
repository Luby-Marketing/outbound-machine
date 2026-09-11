-- =============================================================================
-- ob_eng_alerts  |  Tarefa 8.0  -  Alertas Discord: saude/erro + ciclo de vida
--
-- Duas faixas, um pipeline. NENHUM cron novo, NENHUMA edge nova (requisito da
-- 8.0): tudo entra no pipeline que o motor ja tem - cron `ob_engine_alert`
-- (jobid 38, */15), RPC ob_engine_alert_reconcile() -> ob_alert_reconcile('engine'),
-- estado em ob_alert_state, auditoria em ob_alert_log, edge ob-engine-alert.
--
--   FAIXA 1 - SAUDE/ERRO (reconcile, "caiu->voltou"): tres condicoes novas no
--   detector ob_engine_alerts(). Abrem uma vez, recuperam uma vez, nao repetem
--   por ciclo, porque e o reconcile que faz o diff.
--
--   FAIXA 2 - CICLO DE VIDA (one-shot): iniciar/pausar/parar/encerrar emitem UM
--   embed azul no ato. Nao e condicao aberta/fechada, entao nao passa pelo
--   reconcile: o evento ja esta em ob_alert_log (contratos #49 e #74) e o que
--   esta tarefa acrescenta e (a) quem avisa a edge e (b) como saber se chegou.
--
-- O QUE NAO ENTRA, e nao por esquecimento:
--
--   Notificacao POR REACAO ("reagi a um post do lead X") esta fora do escopo
--   pelo PRD - o Discord aqui e observabilidade operacional. Por isso o
--   eng_error e TAXA em 2h, agregada por rotina: uma falha individual nao posta
--   nada, nem como warn. O anti-spam do motor (send_error:* com notify=false)
--   existe pelo mesmo motivo.
--
--   eng_lifecycle:edited NAO posta. Decisao EXPLICITA que o contrato #74 exigiu
--   (a licao do #33: decida, nao omita). `edited` sai em toda edicao de duracao,
--   reacao, teto, conta e lead - postar viraria spam a cada ajuste. Ele continua
--   em ob_alert_log como AUDITORIA, e e de proposito que essas linhas ficam com
--   posted_at NULL para sempre.
--
-- Aplicado em 2026-09-10. Testes: 012_ob_eng_alerts.test.sql (banco) e
-- ob-engine-alert.unit.test.mjs (edge, webhook mockado).
-- =============================================================================


-- =============================================================================
-- 1) ob_alert_log.posted_at - a prova de entrega do one-shot
-- =============================================================================
-- O reconcile nao precisa disto: se o Discord falha numa ABERTURA, a edge apaga a
-- linha de ob_alert_state e a condicao REABRE no ciclo seguinte (robustez que ja
-- existia). One-shot nao tem esse caminho - o evento acontece uma vez e, se o
-- POST falhar, nao ha nada que o reabra. posted_at e o que transforma
-- "disparei e torci" em entrega com retentativa: NULL = ainda nao chegou ao
-- Discord, e a varredura do proprio ciclo de 15 min tenta de novo.
--
-- SO tem significado para as linhas de ciclo de vida do engajamento
-- (transition='fired' e alert_key 'eng_lifecycle:%'). As outras linhas 'fired' da
-- tabela - e ELAS EXISTEM, o ob_bounce_watch e o ob_bounce_guard gravam 'fired'
-- com source propria - ficam NULL e tem de continuar NULL: quem as posta e outro
-- subsistema. Foi por isso que a claim abaixo filtra por alert_key e nao por
-- transition. Uma varredura por transition='fired' postaria alerta de bounce como
-- evento de engajamento.
alter table public.ob_alert_log
  add column if not exists posted_at timestamptz;

comment on column public.ob_alert_log.posted_at is
  'So para one-shot de ciclo de vida do engajamento (transition=fired, alert_key '
  'eng_lifecycle:%): quando o embed chegou ao Discord. NULL = pendente, e a edge '
  'ob-engine-alert tenta de novo no ciclo do cron jobid 38. Linhas fired de OUTROS '
  'subsistemas (ob_bounce_watch, ob_bounce_guard) e os eventos nao-notificaveis '
  '(edited) ficam NULL de proposito.';

-- A fila de pendentes e sempre curta; o indice parcial e para ela continuar curta
-- de ler quando a tabela crescer. O `starts_with` no predicado nao e enfeite: sem ele
-- o indice carregaria tambem as linhas 'fired' do ob_bounce_watch/ob_bounce_guard, que
-- ficam pendentes PARA SEMPRE (quem as posta e outro subsistema) e sao justamente as
-- que a claim nunca vai ler. `starts_with` e immutable, entao cabe no predicado.
drop index if exists public.ob_alert_log_pending_oneshot_idx;
create index if not exists ob_alert_log_pending_oneshot_idx
  on public.ob_alert_log (ts)
  where transition = 'fired' and posted_at is null
    and starts_with(alert_key, 'eng_lifecycle:');


-- =============================================================================
-- 2) ob_eng_lifecycle_notifiable - a whitelist, em UM lugar so
-- =============================================================================
-- Duas decisoes dependem desta lista: se o gesto dispara a edge na hora
-- (ob_eng_lifecycle_log) e se a varredura leva a linha (ob_eng_lifecycle_claim).
-- Duas copias divergiriam - e a divergencia aqui nao e abstrata: uma lista que
-- inclui 'edited' no disparo e exclui na varredura gasta uma invocacao de edge por
-- ajuste de duracao; o inverso posta spam com 15 min de atraso. Licao do #53.
--
-- search_path fixo e EXECUTE fechado como as irmas (BUG-02 do QA, migration
-- ob_eng_alerts_v3_notifiable_hardening). Sem os dois, o Supabase da EXECUTE a
-- PUBLIC/anon/authenticated por default e o advisor acusa search_path mutavel. Quem
-- chama sao ob_eng_lifecycle_log e ob_eng_lifecycle_claim, ambas SECURITY DEFINER do
-- mesmo dono: rodam como ele e nao precisam do grant de quem as chamou. Guardado por
-- 016_ob_eng_funcoes_blindagem.test.sql.
create or replace function public.ob_eng_lifecycle_notifiable(p_evento text)
returns boolean
language sql
immutable
parallel safe
set search_path = public, extensions, pg_temp
as $fn$
  -- iniciar / pausar / parar / encerrar-por-duracao - os quatro da 8.3.
  -- 'edited' fica FORA de proposito (auditoria, nao notificacao).
  select p_evento in ('activated', 'paused', 'stopped', 'completed');
$fn$;

comment on function public.ob_eng_lifecycle_notifiable(text) is
  'Quais eventos de ciclo de vida de rotina de engajamento vao para o Discord: '
  'activated, paused, stopped, completed. `edited` NAO vai - e auditoria e sairia '
  'em toda edicao (contrato #74, decisao explicita). Unica fonte desta lista: '
  'ob_eng_lifecycle_log (disparo) e ob_eng_lifecycle_claim (varredura) leem daqui.';

revoke all on function public.ob_eng_lifecycle_notifiable(text)
  from public, anon, authenticated;
grant execute on function public.ob_eng_lifecycle_notifiable(text) to service_role;


-- =============================================================================
-- 3) ob_eng_lifecycle_log - agora tambem AVISA a edge (8.3)
-- =============================================================================
-- A 7.0 escreveu esta funcao gravando so em ob_alert_log, com um comentario
-- dizendo por que nao chamava a edge: "o modo de evento e entrega da 8.0, e
-- depender de um endpoint que ainda nao existe enfileiraria 404 a cada gesto do
-- usuario". O endpoint existe agora.
--
-- Tres decisoes:
--
--   A AUDITORIA VEM PRIMEIRO E NAO DEPENDE DO DISCORD. O insert acontece sempre,
--   notificavel ou nao, webhook no ar ou nao. Se a ordem fosse a inversa, um
--   Discord fora do ar apagaria o rastro de quem pausou a rotina.
--
--   O CORPO DO POST NAO CARREGA O EVENTO - so `{"mode":"event"}`. A edge le as
--   linhas pendentes do proprio ob_alert_log. Assim o embed e SEMPRE igual a
--   auditoria (nao existe caminho em que o Discord diga uma coisa e a tabela
--   outra), o disparo imediato e a varredura de retentativa sao literalmente a
--   mesma operacao, e a idempotencia fica num lugar so: a claim.
--
--   FALHA AO ENFILEIRAR NAO DERRUBA O GESTO. Um pause tem de pausar mesmo que o
--   pg_net recuse. Mas isto NAO e `catch {}` vazio (a licao do IMAP): o warning
--   vai para o log do Postgres E a linha fica com posted_at NULL, entao a
--   varredura do cron seguinte a entrega. Engolir sem rota de recuperacao seria o
--   bug; engolir COM ela e o comportamento certo.
--
-- p_source existe para o ob_eng_tick poder usar esta funcao em vez de manter um
-- INSERT proprio: a 6.0 gravava o `completed` direto na tabela (contrato #49) e
-- eram dois escritores da mesma linha. Agora e um.
drop function if exists public.ob_eng_lifecycle_log(uuid, text, text, text);

create or replace function public.ob_eng_lifecycle_log(
  p_routine_id uuid,
  p_evento     text,
  p_titulo     text,
  p_detalhe    text,
  p_source     text default 'ob_eng_ops'
) returns bigint
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  v_id      bigint;
  v_secret  text;
  v_base    text := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1';
begin
  insert into public.ob_alert_log (transition, alert_key, severity, title, detail, source)
  values ('fired', 'eng_lifecycle:' || p_evento || ':' || p_routine_id::text, 'info',
          p_titulo, p_detalhe, coalesce(p_source, 'ob_eng_ops'))
  returning id into v_id;

  if public.ob_eng_lifecycle_notifiable(p_evento) then
    select decrypted_secret into v_secret
      from vault.decrypted_secrets where name = 'LI_PUSH_SECRET' limit 1;

    -- sem segredo a edge responderia 401; a varredura do cron entrega depois.
    if v_secret is not null then
      begin
        -- net.http_post e TRANSACIONAL (contrato #51): so vai para a fila do pg_net
        -- no commit. E por isso que as suites podem chamar as RPCs em modo real sem
        -- postar nada no Discord - todas terminam em `raise exception`.
        perform net.http_post(
          v_base || '/ob-engine-alert',
          jsonb_build_object('mode', 'event'),
          '{}'::jsonb,
          jsonb_build_object('Content-Type', 'application/json',
                             'x-li-secret', v_secret),
          10000);
      exception when others then
        raise warning 'ob_eng_lifecycle_log: falha ao enfileirar aviso de ciclo de vida (%) - o evento % fica pendente em ob_alert_log id % e a varredura do cron jobid 38 reenvia',
          sqlerrm, p_evento, v_id;
      end;
    end if;
  end if;

  return v_id;
end;
$fn$;

comment on function public.ob_eng_lifecycle_log(uuid, text, text, text, text) is
  'Grava um evento one-shot de ciclo de vida de rotina de engajamento em ob_alert_log '
  '(transition=fired, severity=info, alert_key=eng_lifecycle:<evento>:<routine_id>) e, '
  'se o evento for notificavel (ob_eng_lifecycle_notifiable), avisa a edge '
  'ob-engine-alert com {"mode":"event"} por pg_net. A AUDITORIA NUNCA depende do '
  'Discord: o insert acontece sempre e falha no enfileiramento so deixa posted_at NULL, '
  'que a varredura do cron jobid 38 reenvia. Eventos: activated, paused, stopped, '
  'completed (notificam) e edited (auditoria, nao notifica - contrato #74).';

revoke all on function public.ob_eng_lifecycle_log(uuid, text, text, text, text)
  from public, anon, authenticated;
grant execute on function public.ob_eng_lifecycle_log(uuid, text, text, text, text) to service_role;


-- =============================================================================
-- 4) ob_eng_lifecycle_claim / _unclaim - entrega exatamente uma vez
-- =============================================================================
-- CLAIM-ANTES-DE-POSTAR, o espelho exato da robustez que o reconcile ja tinha: a
-- edge marca posted_at, posta, e se o Discord recusa chama a unclaim - a linha
-- volta para a fila e o ciclo seguinte tenta de novo. Na ordem inversa (postar e
-- depois marcar) duas invocacoes simultaneas postariam o mesmo embed duas vezes;
-- nesta, o `for update skip locked` faz a segunda nao ver nada.
--
-- Os tres filtros que importam:
--   alert_key 'eng_lifecycle:%'  -> NAO `transition='fired'` sozinho. O
--                                   ob_bounce_watch tambem grava 'fired'.
--   notifiable(evento)           -> `edited` nunca e reivindicado, nem aqui nem
--                                   no disparo. Uma unica lista (item 2).
--   ts > now() - p_max_age       -> um "rotina pausada" entregue 3 dias depois nao
--                                   e alerta, e confusao. Se o Discord passar o
--                                   dia fora, esses eventos ficam so na auditoria.
create or replace function public.ob_eng_lifecycle_claim(
  p_max     integer  default 20,
  p_max_age interval default interval '24 hours'
) returns table (
  log_id     bigint,
  evento     text,
  routine_id uuid,
  alert_key  text,
  title      text,
  detail     text,
  ts         timestamptz
)
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
begin
  return query
  with cand as (
    select l.id
      from public.ob_alert_log l
     where l.transition = 'fired'
       and l.posted_at is null
       and starts_with(l.alert_key, 'eng_lifecycle:')
       and l.ts > now() - p_max_age
       and public.ob_eng_lifecycle_notifiable(split_part(l.alert_key, ':', 2))
     order by l.ts
     limit greatest(coalesce(p_max, 20), 1)
     for update skip locked
  )
  update public.ob_alert_log l
     set posted_at = now()
    from cand
   where l.id = cand.id
  returning l.id,
            split_part(l.alert_key, ':', 2),
            nullif(split_part(l.alert_key, ':', 3), '')::uuid,
            l.alert_key, l.title, l.detail, l.ts;
end;
$fn$;

comment on function public.ob_eng_lifecycle_claim(integer, interval) is
  'Reivindica (posted_at=now()) e devolve os eventos de ciclo de vida de engajamento '
  'ainda nao postados no Discord, mais antigos primeiro. Filtra por alert_key '
  'eng_lifecycle:% - NAO por transition=fired, que o ob_bounce_watch tambem usa - e '
  'pela whitelist ob_eng_lifecycle_notifiable. Marcar ANTES de postar e o que impede '
  'embed duplicado quando o disparo imediato e a varredura do cron se cruzam; se o '
  'Discord recusar, a edge chama ob_eng_lifecycle_unclaim.';

revoke all on function public.ob_eng_lifecycle_claim(integer, interval)
  from public, anon, authenticated;
grant execute on function public.ob_eng_lifecycle_claim(integer, interval) to service_role;


create or replace function public.ob_eng_lifecycle_unclaim(p_log_ids bigint[])
returns integer
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare v_n integer;
begin
  update public.ob_alert_log l
     set posted_at = null
   where l.id = any (coalesce(p_log_ids, '{}'::bigint[]))
     and l.transition = 'fired'
     and starts_with(l.alert_key, 'eng_lifecycle:');
  get diagnostics v_n = row_count;
  return v_n;
end;
$fn$;

comment on function public.ob_eng_lifecycle_unclaim(bigint[]) is
  'Devolve a fila os eventos de ciclo de vida que a edge reivindicou e o Discord '
  'recusou (posted_at volta a NULL), para o ciclo do cron jobid 38 tentar de novo. '
  'Escopado em eng_lifecycle:% para nao poder mexer em linha de outro subsistema.';

revoke all on function public.ob_eng_lifecycle_unclaim(bigint[])
  from public, anon, authenticated;
grant execute on function public.ob_eng_lifecycle_unclaim(bigint[]) to service_role;


-- =============================================================================
-- 5) Linhas de ciclo de vida que JA existiam: marcar como entregues
-- =============================================================================
-- Hoje sao zero (nenhuma rotina chegou ao fim em producao e a suite da 7.0 roda em
-- transacao que aborta), mas isto nao pode depender disso: se existissem, a
-- primeira passada do cron postaria de uma vez todo o historico de pausas e
-- encerramentos como se tivessem acontecido agora. Marcar no ato da migration e o
-- que garante que a faixa 2 comeca do zero.
update public.ob_alert_log
   set posted_at = ts
 where transition = 'fired'
   and posted_at is null
   and starts_with(alert_key, 'eng_lifecycle:');


-- =============================================================================
-- 6) ob_engine_alerts() - as tres condicoes eng_* (8.1)
-- =============================================================================
-- O detector e o conjunto de problemas AGORA (0 linhas = saudavel); quem decide o
-- que e abertura e o que e recuperacao e o ob_alert_reconcile('engine'), entao
-- basta a linha aparecer e desaparecer. As dez condicoes do motor sao reproduzidas
-- aqui SEM ALTERACAO (o detector e uma funcao sql de um union all so; nao ha como
-- acrescentar sem reescrever) e foram conferidas contra a definicao viva do banco
-- antes desta migration. Atencao: o RUNBOOK fala em 9 condicoes e o banco tem 10 -
-- o `batch_stuck` entrou depois e nao foi documentado la.
--
-- REGRA DE CHAVE UNICA: duas linhas com o mesmo alert_key no resultado fariam o
-- reconcile estourar (ob_alert_state tem PK em alert_key e o insert nao tem
-- on conflict). Por isso as tres condicoes novas agregam: uma linha por conta na
-- primeira, uma por rotina nas outras duas.
--
-- REGRA DE LIMIAR: este canal e vermelho. Alarme falso aqui nao e barulho, e perda
-- de confianca no canal - depois do terceiro "nao era nada" ninguem mais abre. Por
-- isso cada condicao nova erra deliberadamente para MENOS: "sem acao nao e erro"
-- e o RF-15, e uma rotina em silencio legitimo (lead que nao publica, teto do dia
-- consumido, janela fechada, alvo exaurido) NAO pode abrir alerta.
create or replace function public.ob_engine_alerts()
 returns table(alert_key text, severity text, title text, detail text, notify boolean)
 language sql
 security definer
 set search_path to 'public'
as $function$
  -- 1-3) Falhas de envio (LinkedIn/e-mail/bounce) - REGISTRA, NAO notifica
  select 'send_error:linkedin', 'error', 'Falha de envio no LinkedIn',
         'falhas recentes: ' || count(*) || coalesce(' · ex: ' || max(error_reason), ''), false
  from ob_enrollments
  where status = 'error' and assigned_linkedin_account is not null and error_at > now() - interval '2 hours'
  having count(*) > 0
  union all
  select 'send_error:email', 'error', 'Falha de envio no e-mail',
         'falhas recentes: ' || count(*) || coalesce(' · ex: ' || max(error_reason), ''), false
  from ob_enrollments
  where status = 'error' and assigned_email_sender_id is not null and error_at > now() - interval '2 hours'
  having count(*) > 0
  union all
  select 'email_bounce', 'error', 'Bounce de e-mail', 'bounces recentes: ' || count(*), false
  from ob_enrollments
  where status = 'bounced' and error_at > now() - interval '2 hours'
  having count(*) > 0
  union all
  -- 4) Conta LinkedIn desconectada - NOTIFICA
  select 'li_account_down:' || coalesce(account,'?'), 'error', 'Conta LinkedIn desconectada',
         'sender ' || sender || ' (conta ' || coalesce(account,'?') || ')', true
  from ob_sender_health where channel = 'linkedin' and flag = 'disconnected_recent'
  union all
  -- 5) Sender inativo com fila - NOTIFICA
  select 'sender_stuck:' || channel || ':' || coalesce(account,'?'), 'warn', 'Sender inativo com fila',
         channel || ' · ' || sender || ' · ' || coalesce(assigned_live,0) || ' enrollments parados', true
  from ob_sender_health where flag = 'inactive_with_queue'
  union all
  -- 6) Webhook inbound e-mail mudo - NOTIFICA
  select 'webhook_silent:email_inbound', 'error', 'Webhook de inbound (e-mail) mudo',
         'warm-up enviando mas 0 respostas processadas há 2h (Resend Receiving/email-inbound?)', true
  from (select max(sent_at) filter (where direction='open' and status='sent')  as last_open,
               max(sent_at) filter (where direction='reply') as last_reply from warmup_log) w
  where extract(isodow from now()) between 1 and 5
    and extract(hour from now() at time zone 'UTC') between 13 and 23
    and w.last_open  > now() - interval '45 minutes'
    and (w.last_reply is null or w.last_reply < now() - interval '2 hours')
  union all
  -- 7) Webhook inbound LinkedIn mudo - NOTIFICA
  select 'webhook_silent:unipile', 'error', 'Webhook de inbound (LinkedIn) mudo',
         'último evento ' || coalesce(to_char(m.last at time zone 'UTC','YYYY-MM-DD HH24:MI'),'nunca') || ' UTC', true
  from (select max(received_at) as last from li_webhook_raw) m
  where extract(isodow from now()) between 1 and 5
    and extract(hour from now() at time zone 'UTC') between 13 and 23
    and coalesce(m.last, 'epoch'::timestamptz) < now() - interval '6 hours'
    and exists (select 1 from ob_enrollments
                where status in ('active','waiting') and assigned_linkedin_account is not null)
  union all
  -- 8) Campanha ativa sem dispatch ha >26h - NOTIFICA
  select 'campaign_stale:' || campaign_id, 'error', 'Campanha sem envio há >26h', campaign_name, true
  from ob_campaign_health where campaign_status = 'active' and flow_flag = 'stale_gt_26h'
  union all
  -- 9) Resend / envio de e-mail com falha - NOTIFICA
  select 'resend_down', 'error', 'Resend / envio de e-mail com falha',
         'falhas de envio de warm-up (Resend) em 30min: ' || count(*)
           || coalesce(' · ex: ' || left(max(error),120), ''), true
  from warmup_log
  where direction='open' and status='failed' and sent_at > now() - interval '30 minutes'
  having count(*) >= 2
  union all
  -- 10) Drainer de e-mail em lote parado - NOTIFICA
  select 'batch_stuck', 'error', 'Drainer de e-mail em lote parado',
         'linhas presas em batching: ' || count(*)
           || ' · mais antiga ha ' || round(extract(epoch from (now() - min(created_at)))/60) || 'min'
           || ' (cron ob_drain_email / edge email-push-batch)', true
  from email_outbox
  where status = 'batching'
    and created_at < now() - interval '45 minutes'
    and extract(isodow from now()) between 1 and 5
  having count(*) > 0

  -- =========================================================================
  -- 11) ENGAJAMENTO - conta da rotina fora de combate - NOTIFICA
  -- =========================================================================
  -- Por que nao basta o li_account_down (condicao 4): ele so pega
  -- flag='disconnected_recent', e esse flag do ob_sender_health exige
  -- `s.active = true`. Uma conta PAUSADA em li_senders cai no flag 'inactive' -
  -- e o 'inactive_with_queue' (condicao 5), que notificaria, conta fila em
  -- ob_enrollments, que uma rotina de engajamento NAO TEM (ela e standalone,
  -- RF-02). Resultado antes desta condicao: pausar um sender deixava a rotina
  -- inteira muda, indefinidamente, sem um unico alerta. E o mesmo buraco que o
  -- contrato #61 descreveu para o balde de leitura, na dimensao da conta.
  --
  -- Exige alvo ATIVO apontando para a conta: conta caida sem ninguem esperando
  -- por ela nao esta bloqueando nada, e o vermelho e para o que bloqueia.
  --
  -- TERCEIRO MOTIVO, achado no review: BALDE DE LEITURA NAO SEMEADO. li_senders.
  -- read_tokens e read_tokens_refilled_at sao nullable e SEM DEFAULT, e o
  -- ob_li_reserve_read so faz UPDATE quando o saldo calculado ja e >= 1 — sendo ele o
  -- unico escritor de read_tokens_refilled_at. Com read_tokens < 1 e refilled_at NULL
  -- o saldo e `coalesce(read_tokens,0) + (now()-coalesce(NULL,now()))*taxa` = 0, para
  -- SEMPRE: a conta nunca varre, nunca descobre post, nunca reage. Conta nova entra
  -- exatamente nesse estado (o gesto normal da 7.0), e nada alertava: ela esta `active`
  -- e conectada, entao os dois primeiros motivos nao pegam; e o eng_stale tambem nao,
  -- porque a fila dele EXIGE candidato aprovado e candidato so existe se a varredura
  -- rodou. Era o buraco do contrato #61 ainda aberto — justamente o que o `detail` do
  -- eng_stale prometia denunciar, mas que ele so consegue ver quando OUTRA conta da
  -- mesma rotina esta saudavel.
  union all
  select 'eng_account_down:' || sh.account, 'error', 'Conta de engajamento indisponivel',
         sh.sender || ' (' || sh.account || ') '
         || case when not coalesce(sh.active, false)
                   then 'esta PAUSADA em li_senders'
                 when sh.flag = 'disconnected_recent'
                   then 'aparece DESCONECTADA nas ultimas 24h'
                 else 'NUNCA VARRE: balde de leitura nao semeado (read_tokens < 1 com '
                      || 'read_tokens_refilled_at nulo - o ob_li_reserve_read nunca reabastece)'
            end
         || ' · rotina(s): ' || x.rotinas
         || ' · ' || x.alvos || ' lead(s) ativo(s) sem ninguem para reagir', true
  from ob_sender_health sh
  join li_senders sn on sn.unipile_account_id = sh.account
  join lateral (
    select string_agg(q.name, ', ' order by q.name) as rotinas, sum(q.n)::int as alvos
      from (
        select r.name, count(*)::int as n
          from ob_eng_accounts ea
          join ob_eng_routines r on r.id = ea.routine_id
          join ob_eng_targets  t on t.routine_id = r.id
                                and t.assigned_account_id = ea.unipile_account_id
         where ea.unipile_account_id = sh.account
           and ea.is_active
           and r.status = 'active'
           and t.status = 'active'
         group by r.id, r.name
      ) q
  ) x on x.alvos > 0
  where sh.channel = 'linkedin'
    and (sh.flag = 'disconnected_recent'
         or not coalesce(sh.active, false)
         or (coalesce(sn.read_tokens, 0) < 1 and sn.read_tokens_refilled_at is null))

  -- =========================================================================
  -- 12) ENGAJAMENTO - TAXA de falha de reacao > limiar em 2h - NOTIFICA
  -- =========================================================================
  -- AGREGADO, nunca por acao: o PRD deixa a notificacao por reacao fora do
  -- escopo, e uma falha avulsa de LinkedIn e rotina de terca-feira.
  --
  -- A fonte e ob_eng_events, NAO o ledger: o ledger e reescrito no retry
  -- (contrato #11), entao um 'failed' que depois virou 'reacted' desaparece de
  -- la. O log append-only e a unica fonte historica de falha - foi exatamente
  -- para isto que a 3.0 o criou, e o contrato #73 ja dizia que a 8.0 leria daqui.
  --
  -- Dois limiares, e os dois sao necessarios: >= 5 tentativas evita o "1 de 1 =
  -- 100%" de uma rotina que acabou de comecar, e >= 30% evita abrir alerta por
  -- transiente. A META DE PRODUTO do PRD e falha < 5%, e ela NAO e este numero:
  -- aquela se mede na rotina inteira (ob_eng_health.failure_pct, que o
  -- ob_eng_status devolve); esta aqui e operacional, em 2h, e existe para
  -- apontar uma conta restrita ou um segredo quebrado, nao para medir qualidade.
  --
  -- O FILTRO `payload->>'noop' is null` E O RF-15, e sem ele esta condicao mentia.
  -- A unipile-push trata 'account_unavailable' e 'post_not_found' como NO-OP: devolve
  -- HTTP 200 de proposito "para o tick nao contar falha" — mas grava status 'failed'
  -- no ledger, logo um 'li_react_failed' em ob_eng_events, que e a fonte DESTE alerta.
  -- A regra do RF-15 estava aplicada no lado do tick e esquecida no lado do alerta (o
  -- quarto par simetrico deste subsistema, depois de #35, #53 e #78). Resultado: conta
  -- desconectada dava 5/5 = 100% e abria eng_error EM CIMA do eng_account_down, e um
  -- lead que apagou os posts abria "rotina com falhas" sem defeito nenhum.
  -- O filtro tira essas linhas do numerador E do denominador — elas nao sao tentativa.
  -- Sucesso marcado com noop ('already_reacted') CONTINUA no denominador: a curtida
  -- existe, e isso e resultado, nao ausencia de resultado.
  union all
  select 'eng_error:' || e.routine_id::text, 'error', 'Rotina de engajamento com falhas',
         r.name || ' · ' || e.falhas || ' falha(s) em ' || e.tentativas
         || ' tentativa(s) nas ultimas 2h (' || round(100.0 * e.falhas / e.tentativas) || '%)'
         || coalesce(' · ex: ' || left(e.exemplo, 120), ''), true
  from (
    select ev.routine_id,
           count(*) filter (where ev.event_type = 'li_react_failed')::int as falhas,
           count(*)::int as tentativas,
           max(ev.payload->>'error_reason') filter (where ev.event_type = 'li_react_failed') as exemplo
      from ob_eng_events ev
     where ev.created_at > now() - interval '2 hours'
       and (ev.event_type = 'li_post_reacted'
            or (ev.event_type = 'li_react_failed' and ev.payload->>'noop' is null))
     group by ev.routine_id
  ) e
  join ob_eng_routines r on r.id = e.routine_id
  where e.tentativas >= 5
    and e.falhas::numeric / e.tentativas >= 0.30

  -- =========================================================================
  -- 13) ENGAJAMENTO - rotina ativa, com fila pronta, sem reagir - NOTIFICA
  -- =========================================================================
  -- A sentinela de morte silenciosa: cron desagendado, edge quebrada, segredo
  -- trocado, balde de leitura nunca semeado (contrato #61). Nenhum desses da erro
  -- em lugar nenhum - a rotina simplesmente nao faz nada.
  --
  -- O trabalho de fazer esta condicao NAO gritar e maior do que o de faze-la
  -- gritar, porque silencio legitimo e o caso COMUM (a maioria dos leads quase
  -- nao publica, e o RF-15 diz que "sem acao" nao e erro). Sao cinco portas:
  --   a) rotina 'active' e com starts_at ha mais de 4h;
  --   b) janela da CONTA aberta agora (contrato #54 - a janela vem da conta,
  --      nunca da rotina) E aberta ha >= 4h hoje, senao toda segunda-feira as 9h
  --      a rotina pareceria parada desde sexta. As duas metades tem de valer na
  --      MESMA conta (ver o comentario da lateral `w`);
  --   c) alguma conta da rotina com cota de reacao sobrando HOJE - teto batido e
  --      adiamento legitimo (RF-07), nao defeito. A folga vem do left_today da
  --      view ob_eng_health, que e a mesma formula que o tick usa para reservar;
  --   d) existe publicacao APROVADA e NUNCA TENTADA na fila, de alvo ativo, com
  --      vaga no teto do lead e sem reacao hoje;
  --   e) e nenhuma reacao nas ultimas 4h.
  --
  -- (d) e de proposito MAIS ESTRITO que o lote do tick (contrato #21): so
  -- nunca-tentado, em vez de reproduzir a politica de retentativa, e
  -- last_reacted_on em vez do done_today. Errar para menos nao alerta; errar para
  -- mais mata a confianca no canal. Se um dia o tick mudar, esta condicao deixa de
  -- detectar alguns casos - nunca passa a inventar um.
  union all
  select 'eng_stale:' || r.id::text, 'error', 'Rotina de engajamento parada',
         r.name || ' · '
         || case when h.last_reacted_at is null then 'nunca reagiu'
                 else 'ultima reacao ' || to_char(h.last_reacted_at at time zone 'UTC',
                                                  'YYYY-MM-DD HH24:MI') || ' UTC' end
         || ' · ' || q.fila || ' publicacao(oes) aprovada(s) esperando'
         || ' · janela aberta ha ' || w.horas_abertas || 'h'
         || case when w.sem_balde > 0
                 then ' · ATENCAO: ' || w.sem_balde
                      || ' conta(s) com balde de leitura morto (nunca varre - ver eng_account_down)'
                 else '' end, true
  from ob_eng_routines r
  join ob_eng_health   h on h.routine_id = r.id
  -- A janela e avaliada POR CONTA e so depois agregada. Antes isto era
  -- `bool_or(em_janela)` ao lado de `max(horas_abertas)`, o que somava metades de
  -- contas DIFERENTES: numa rotina multi-mercado, a conta de Sao Paulo podia estar em
  -- janela e a de Nova York ter as 4h abertas, e a condicao abria sem que nenhuma das
  -- duas estivesse nas duas situacoes. Agora `pode_ha_4h` exige as duas coisas na
  -- MESMA conta.
  join lateral (
    select bool_or(a.em_janela and a.horas >= 4)                      as pode_ha_4h,
           max(a.horas) filter (where a.em_janela)                    as horas_abertas,
           count(*) filter (where a.balde_morto)::int                 as sem_balde
      from (
        select coalesce(ob_li_in_window(s.unipile_account_id), false) as em_janela,
               (extract(hour from now() at time zone coalesce(mc.business_tz, 'America/New_York'))
                - coalesce(mc.hour_start, 9))::int                    as horas,
               -- o mesmo predicado de "nunca varre" da condicao 11, para o aviso do
               -- detail nao divergir do alerta que a 11 levanta.
               (coalesce(s.read_tokens, 0) < 1 and s.read_tokens_refilled_at is null) as balde_morto
          from ob_eng_accounts ea
          join li_senders s on s.unipile_account_id = ea.unipile_account_id
          left join li_market_config mc on mc.market = lower(s.market)
         where ea.routine_id = r.id and ea.is_active
      ) a
  ) w on w.pode_ha_4h
  join lateral (
    select count(*)::int as fila
      from ob_eng_post_candidates c
      join ob_eng_targets t on t.id = c.target_id
      left join li_senders s2 on s2.unipile_account_id = t.assigned_account_id
      left join li_market_config mc2 on mc2.market = lower(s2.market)
     where c.routine_id = r.id
       and t.status = 'active'
       and (c.screen_safe = true or r.screen_enabled = false)
       and t.reactions_done < r.max_per_lead
       and (t.last_reacted_on is null
            or t.last_reacted_on < (now() at time zone coalesce(mc2.business_tz,
                                                               'America/New_York'))::date)
       and c.discovered_at < now() - interval '4 hours'
       and not exists (select 1 from ob_eng_actions a
                        where a.target_id = c.target_id and a.post_id = c.post_id)
  ) q on q.fila > 0
  where r.status = 'active'
    and r.starts_at is not null
    and r.starts_at < now() - interval '4 hours'
    and (h.last_reacted_at is null or h.last_reacted_at < now() - interval '4 hours')
    and exists (select 1 from jsonb_array_elements(h.accounts_usage) u
                 where coalesce((u->>'in_routine')::boolean, false)
                   and coalesce((u->>'sender_active')::boolean, false)
                   and coalesce((u->>'left_today')::int, 0) > 0);
$function$;

comment on function public.ob_engine_alerts() is
  'Detector de saude do motor ob_*: conjunto de problemas AGORA (0 linhas = saudavel), '
  'lido pelo ob_alert_reconcile(''engine'') a cada 15 min (cron jobid 38). 13 condicoes: '
  '10 do motor (envio/bounce/conta/webhook/campanha/resend/batch) e 3 do engajamento - '
  'eng_account_down (conta da rotina com alvo ativo esperando e um de tres defeitos: '
  'PAUSADA em li_senders, DESCONECTADA nas 24h, ou com o balde de leitura morto - '
  'read_tokens < 1 e read_tokens_refilled_at nulo, estado em que ela nunca varre), '
  'eng_error (TAXA de falha de reacao >=30% em >=5 tentativas nas ultimas 2h, agregada '
  'por rotina, lida do append-only ob_eng_events e IGNORANDO os no-op do RF-15 - '
  'payload->>noop nao nulo - que a unipile-push grava como failed) e eng_stale (rotina '
  'ativa, janela da MESMA conta aberta ha >=4h, fila aprovada esperando, cota sobrando e '
  'nenhuma reacao ha 4h). Cada alert_key aparece no MAXIMO uma vez: ob_alert_state tem '
  'PK em alert_key e o insert do reconcile nao tem on conflict.';

revoke all on function public.ob_engine_alerts() from public, anon, authenticated;
grant execute on function public.ob_engine_alerts() to service_role;
