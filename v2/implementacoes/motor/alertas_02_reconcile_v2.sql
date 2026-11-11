-- =============================================================================
-- alertas_02 — reconcile v2: escalada, fechamento com motivo, status visto,
--              disparo único genérico e resumo diário  (tarefa 2.0 de prd-alertas-acionaveis)
-- Supabase nearsmart (pbvjsixlqnuzcnqahbxu). Espelho EXATO das quatro migrações aplicadas (LF); cada trecho vai
-- da linha seguinte ao seu marcador "TRECHO APLICADO" até a linha anterior ao marcador seguinte (ou ao fim):
--   1. alertas_02_reconcile_v2 (20261106042832) — statements[1] md5 e21f34fa5ce2577ada0d8a960056d30f;
--   2. alertas_02b_cron_resumo — o cron do resumo (9b631397baa3ffbc1abe689a33d51a7a);
--   3. alertas_02c_resumo_sem_vigia (20261106064333) — review M1: o resumo só lista as fontes do reconcile
--      (ecddb85ae4a975a161ba0402b94620cc);
--   4. alertas_02d_review_ajustes (20261106065003) — review A1, M2, M3, B3, B4 e B8: nivel_avisado, antes e
--      discord_recusou_em, ob_alert_desfazer, motivo com prova, histerese, claim com idade por prefixo, cron do
--      resumo às 12:05 (e905a885c9604c8e21cf375a6ba9943e).
--   Os trechos 3 e 4 são patches âncora-aborta sobre o corpo vivo (gerados por alertas_02_reconcile_v2.patches.py):
--   o corpo vigente de cada função é o do trecho 1 com as trocas dos trechos seguintes aplicadas, e
--   `python alertas_02_reconcile_v2.patches.py corpos` imprime o md5 de cada um (tem de bater com o vivo).
-- =============================================================================
--
-- O QUE MUDA (e o que NÃO muda)
--   Muda COMO os alertas abrem e fecham. QUAIS alertas existem continua igual: o detector
--   ob_engine_alerts() (e3d4dba6…, 19 ramos) não é tocado. Nada aqui é DROP nem CREATE OR REPLACE de
--   função viva: tudo é objeto novo, e o reconcile atual (ob_alert_reconcile 7f28879…), o wrapper
--   ob_engine_alert_reconcile (d6d6b515…, statement_timeout=30s), as claims do ciclo de vida e a edge
--   v17 ficam intactos — o rollback é só reimplantar a v17 (motor/edge-functions/ob-engine-alert/index.v17.ts).
--
-- PEÇAS
--   ob_campaign_status_visto        tabela: status visto de cada campanha e DESDE quando (relógio da 5.0).
--                                    Semeada com coalesce(updated_at, created_at); mantida a cada rodada da
--                                    fonte engine (precisão de 15 min). Sem FK para ob_campaigns: uma FK
--                                    poria gatilho de integridade na tabela viva do envio.
--   ob_alert_fonte_rodada           tabela: última rodada BOA (commitada) de cada fonte — é o que o resumo
--                                    diário usa para dizer "a fonte X não roda com sucesso há N h".
--   ob_alert_log (+3 colunas)       severity_antes, motivo_classe, motivo — anuláveis; quem grava sem elas
--                                    (reconcile v1, vigia, travas, ciclo de vida) segue igual.
--   ob_alert_severidade_nivel(sev)  0 info · 1 warn/warning · 2 error/critical. Uma régua só.
--   ob_alert_idade_texto(interval)  "há 5 min" / "há 3 h" / "há 4 dias" / "nunca" (pt-BR, para o resumo).
--   ob_campaign_status_visto_atualizar()  a manutenção da tabela acima (chamada pelo reconcile engine).
--   ob_alert_motivo(key, source, opened_at)  classe ('resolvido'|'encerrado') e motivo do fechamento,
--                                    calculados ANTES de remover o estado. Famílias desta tarefa: campanha
--                                    (stale/starved), remetente (sender_stuck), cold call (pendente_48h),
--                                    webhook_silent, li_account_down, eng_error, li_engage_error (trecho 4),
--                                    fontes aposentadas e "demais". 'resolvido' só com prova de solução; "demais"
--                                    fecha 'encerrado' (review M3). Fila suspensa por remetente (paused_sender)
--                                    é dita antes de "a fila terminou" (review M2). Bounce (3.0) e respostas
--                                    (6.0) entram nas tarefas delas. Nunca lança: erro interno vira 'encerrado'
--                                    com o SQLSTATE no motivo + raise warning (nunca "resolvido" sem prova).
--   ob_alert_reconcile_v2_aplicar(source, atual jsonb)  o diff estado × atual. open · escalate (nível sobe
--                                    ACIMA do maior já avisado desde a abertura, ob_alert_state.nivel_avisado —
--                                    histerese, review A1) · reescalate (sobe de novo até um nível já avisado:
--                                    só log, sem mensagem) · deescalate (desce: só log) · recover (com classe e
--                                    motivo). O log de cada transição guarda `antes` (severity, title,
--                                    nivel_avisado) para o desfazer. Trava consultiva por fonte, ON CONFLICT nas
--                                    aberturas e DELETE … RETURNING nos fechamentos: duas rodadas simultâneas
--                                    não duplicam transição.
--   ob_alert_desfazer(p_recusadas jsonb)  (trecho 4, review B3) o que o Discord recusou: abertura → remove o
--                                    estado; escalada → devolve severity, title e nivel_avisado de `antes`;
--                                    fechamento → só marca. Em todos marca ob_alert_log.discord_recusou_em.
--   ob_alert_reconcile_v2(source)   escolhe o conjunto atual da fonte e chama o _aplicar:
--                                    engine → status visto + ob_engine_alerts(); email → vazio até a 3.0;
--                                    ob_bounce_watch / warmup → vazio, tudo fecha com notify=false.
--   ob_alert_reconcile_engine_v2() / ob_alert_reconcile_email()  as RPCs da edge v18, cada uma com
--                                    statement_timeout=30s próprio (o PostgREST herda 8 s do authenticator).
--   ob_alert_oneshot_claim() / _unclaim(ids)  a faixa de disparo único para 'eng_lifecycle:' e
--                                    'spam_complaint:', com índice parcial próprio. Idade máxima por prefixo
--                                    (trecho 4, review B8): ciclo de vida 24 h (p_max_age), spam 7 dias.
--                                    ob_eng_lifecycle_claim e _unclaim continuam no ar (a v17 usa).
--   ob_alert_digest(p_dias)         abertos há mais de p_dias (notify=true, só as fontes do reconcile: engine,
--                                    email, warmup — trecho 3, review M1), do mais antigo ao mais novo, mais uma
--                                    linha por fonte com a idade da última rodada boa. Cron ob_alert_digest
--                                    (jobid 80) em `5 12 * * 1-5` (trecho 4, review B4).
--
-- DESVIOS DA TECHSPEC (registrados também no 2_task.md)
--   * ob_alert_digest devolve 2 colunas além das da techspec: tipo ('alerta'|'fonte') e idade_texto.
--     As linhas 'fonte' são a "idade da última rodada boa por fonte" que a techspec pede; o texto da idade sai
--     do banco, como os motivos, para a edge não ter de interpretar interval.
--   * O resumo lista só as fontes do reconcile (engine, email, warmup), mesmo com last_seen_at velho: aí o
--     atraso é do pipeline e a linha 'fonte' avisa. O vigia antigo (ob_bounce_watch), cujo estado é um cooldown
--     que nunca é removido, fica fora até a 3.0 aposentá-lo (trecho 3, review M1; o filtro de 25 h do trecho 1
--     deixava passar o vigia "visto há 1 h" com idade de 60 dias).
--   * Tabela ob_alert_fonte_rodada e as 3 colunas novas em ob_alert_log: não estão na techspec; são o
--     mínimo para "idade da última rodada boa" e para auditar 100% dos fechamentos com motivo pelo log.
--   * O conjunto atual é normalizado: chave repetida pelo detector vira uma linha (vale o nível mais alto);
--     severity/title vazios viram 'warn'/chave; notify nulo vira true. No v1 qualquer um desses derrubava a
--     rodada inteira (PK/NOT NULL); com os dados de hoje não muda nada (o ensaio 2.8 prova).
--
-- ROLLBACK (gesto da Karime no SQL Editor; o apply_migration recusa DROP)
--   1. reimplantar a edge v17 (index.v17.ts) — ela só usa as funções antigas, intactas;
--   2. select cron.unschedule('ob_alert_digest');  (a v17 trataria {mode:'digest'} como rodada do cron)
--   3. opcional, para remover os objetos: drop function das 12 funções novas (com ob_alert_desfazer); drop
--      table ob_campaign_status_visto, ob_alert_fonte_rodada; drop index ob_alert_log_pending_oneshot_v2_idx;
--      alter table ob_alert_log drop column severity_antes, motivo_classe, motivo, antes, discord_recusou_em;
--      alter table ob_alert_state drop column nivel_avisado.
-- =============================================================================

-- ===== TRECHO APLICADO (migração alertas_02_reconcile_v2) =====
do $guarda$
declare
  v_md5 text;
  r record;
begin
  for r in
    select * from (values
      ('public.ob_alert_reconcile(text)',                    '7f28879822c1bfa3c32e3df50937fe1e'),
      ('public.ob_engine_alert_reconcile()',                 'd6d6b5157f5deebe2eeceac2fd78ba23'),
      ('public.ob_engine_alerts()',                          'e3d4dba64da9901519fe4bf9e8af90ee'),
      ('public.ob_eng_lifecycle_claim(integer,interval)',    'd66a2d7f2c98f8c4997e7c22bcb760d6'),
      ('public.ob_eng_lifecycle_unclaim(bigint[])',          '6902ea49cc9f5294c40df64230601c20'),
      ('public.ob_eng_lifecycle_notifiable(text)',           'a8f378fa1cfd5b878a9db62a417673bc')
    ) as t(sig, md5_esperado)
  loop
    select md5(p.prosrc) into v_md5 from pg_proc p where p.oid = to_regprocedure(r.sig);
    if v_md5 is distinct from r.md5_esperado then
      raise exception 'alertas_02: % mudou desde a leitura de 06/11 (md5 % <> %); conferir antes de aplicar',
        r.sig, coalesce(v_md5, 'ausente'), r.md5_esperado;
    end if;
  end loop;
  if to_regclass('public.ob_campaign_status_visto') is not null
     or to_regclass('public.ob_alert_fonte_rodada') is not null
     or to_regprocedure('public.ob_alert_reconcile_v2(text)') is not null then
    raise exception 'alertas_02: objetos da tarefa 2.0 já existem; esta migração não se reaplica';
  end if;
end $guarda$;

-- ── tabelas ──────────────────────────────────────────────────────────────────
create table public.ob_campaign_status_visto (
  campaign_id uuid primary key,
  status      text        not null,
  desde       timestamptz not null,
  visto_em    timestamptz not null default now()
);
comment on table public.ob_campaign_status_visto is
  'Status visto de cada campanha e desde quando (relógio da reativação, tarefa 5.0 de alertas acionáveis). Mantida pelo ob_alert_reconcile_v2(''engine'') a cada rodada (15 min); desde muda quando o status muda. Semeada com coalesce(updated_at, created_at). Sem FK para não pôr gatilho em ob_campaigns.';
alter table public.ob_campaign_status_visto enable row level security;
revoke all on table public.ob_campaign_status_visto from public, anon, authenticated;

insert into public.ob_campaign_status_visto (campaign_id, status, desde, visto_em)
select c.id, c.status, coalesce(c.updated_at, c.created_at, now()), now()
  from public.ob_campaigns c;

create table public.ob_alert_fonte_rodada (
  source           text primary key,
  ultima_rodada_em timestamptz not null,
  abertos          integer     not null,
  transicoes       integer     not null
);
comment on table public.ob_alert_fonte_rodada is
  'Última rodada boa (commitada) de cada fonte do reconcile v2. É o que o resumo diário (ob_alert_digest) usa para avisar fonte sem rodada com sucesso há mais de 1 h.';
alter table public.ob_alert_fonte_rodada enable row level security;
revoke all on table public.ob_alert_fonte_rodada from public, anon, authenticated;

alter table public.ob_alert_log
  add column if not exists severity_antes text,
  add column if not exists motivo_classe  text,
  add column if not exists motivo         text;
comment on column public.ob_alert_log.severity_antes is 'Só em escalate/deescalate (reconcile v2): a severidade antes da mudança.';
comment on column public.ob_alert_log.motivo_classe  is 'Só em recover do reconcile v2: resolvido | encerrado.';
comment on column public.ob_alert_log.motivo         is 'Só em recover do reconcile v2: o motivo do fechamento, em pt-BR.';

create index ob_alert_log_pending_oneshot_v2_idx on public.ob_alert_log (ts)
 where transition = 'fired'
   and posted_at is null
   and (starts_with(alert_key, 'eng_lifecycle:') or starts_with(alert_key, 'spam_complaint:'));

-- ── réguas ───────────────────────────────────────────────────────────────────
create function public.ob_alert_severidade_nivel(p_severity text)
returns integer
language sql
immutable
parallel safe
set search_path = ''
as $fn$
  select case lower(btrim(coalesce(p_severity, '')))
           when 'error'    then 2
           when 'critical' then 2
           when 'warn'     then 1
           when 'warning'  then 1
           else 0
         end;
$fn$;
comment on function public.ob_alert_severidade_nivel(text) is
  'Régua única de severidade dos alertas: 0 info · 1 atenção (warn/warning) · 2 ação (error/critical). Escalada = o nível sobe.';

create function public.ob_alert_idade_texto(p_idade interval)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $fn$
  select case
           when p_idade is null                then 'nunca'
           when p_idade < interval '1 hour'    then 'há ' || greatest(floor(extract(epoch from p_idade) / 60), 0)::int || ' min'
           when p_idade < interval '48 hours'  then 'há ' || floor(extract(epoch from p_idade) / 3600)::int || ' h'
           else                                     'há ' || floor(extract(epoch from p_idade) / 86400)::int || ' dias'
         end;
$fn$;
comment on function public.ob_alert_idade_texto(interval) is
  'Idade em pt-BR para o resumo diário: há N min (< 1 h), há N h (< 48 h), há N dias; nulo = nunca.';

-- ── status visto ─────────────────────────────────────────────────────────────
create function public.ob_campaign_status_visto_atualizar()
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $fn$
declare
  v_mudaram   integer;
  v_novas     integer;
  v_removidas integer;
begin
  -- status mudou desde a rodada anterior: o relógio recomeça agora (precisão de 15 min)
  update ob_campaign_status_visto v
     set status = c.status, desde = now(), visto_em = now()
    from ob_campaigns c
   where c.id = v.campaign_id
     and c.status is distinct from v.status;
  get diagnostics v_mudaram = row_count;

  update ob_campaign_status_visto v
     set visto_em = now()
    from ob_campaigns c
   where c.id = v.campaign_id
     and v.visto_em < now();

  -- campanha nova: o melhor "desde" que existe é a última alteração da própria campanha
  insert into ob_campaign_status_visto (campaign_id, status, desde, visto_em)
  select c.id, c.status, coalesce(c.updated_at, c.created_at, now()), now()
    from ob_campaigns c
  on conflict on constraint ob_campaign_status_visto_pkey do nothing;
  get diagnostics v_novas = row_count;

  -- campanha removida: a linha não serve para nada
  delete from ob_campaign_status_visto v
   where not exists (select 1 from ob_campaigns c where c.id = v.campaign_id);
  get diagnostics v_removidas = row_count;

  return jsonb_build_object('mudaram', v_mudaram, 'novas', v_novas, 'removidas', v_removidas);
end;
$fn$;
comment on function public.ob_campaign_status_visto_atualizar() is
  'Mantém ob_campaign_status_visto (status mudou → desde = now()). Chamada pelo ob_alert_reconcile_v2(''engine'') antes do detector.';

-- ── motivo do fechamento ─────────────────────────────────────────────────────
create function public.ob_alert_motivo(p_alert_key text, p_source text, p_opened_at timestamptz)
returns table (classe text, motivo text)
language plpgsql
stable
security definer
set search_path = public
as $fn$
declare
  v_familia      text;
  v_resto        text;
  v_cid          uuid;
  v_camp         record;
  v_canal        text;
  v_conta        text;
  v_ativo        boolean;
  v_vivas        integer;
  v_vivas_ativas integer;
begin
  begin
    v_familia := split_part(coalesce(p_alert_key, ''), ':', 1);
    v_resto   := substr(coalesce(p_alert_key, ''), length(v_familia) + 2);

    if p_source = 'ob_bounce_watch' then
      classe := 'encerrado';
      motivo := 'O vigia antigo de bounce foi desligado. O bounce passa a ser acompanhado pelo aviso novo, por categoria.';

    elsif p_source = 'warmup' then
      classe := 'encerrado';
      motivo := 'O alerta do warm-up foi desligado.';

    elsif v_familia in ('campaign_stale', 'campaign_starved') then
      v_cid := case when v_resto ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                    then v_resto::uuid end;
      if v_cid is null then
        classe := 'encerrado';
        motivo := 'A campanha do alerta não foi identificada.';
      elsif exists (
              select 1
                from ob_activities a
               where a.campaign_id = v_cid
                 and a.event_type in ('email_sent', 'li_invite_sent', 'li_message_sent',
                                      'li_profile_visited', 'li_post_liked', 'li_post_commented')
                 and a.created_at > p_opened_at) then
        classe := 'resolvido';
        motivo := 'A campanha voltou a enviar.';
      else
        select c.status, c.timezone, c.active_days, c.start_hour, c.end_hour
          into v_camp
          from ob_campaigns c
         where c.id = v_cid;
        if not found then
          classe := 'encerrado';
          motivo := 'A campanha foi removida, sem envio desde o aviso.';
        elsif v_camp.status <> 'active' then
          classe := 'encerrado';
          motivo := case v_camp.status
                      when 'paused'    then 'A campanha foi pausada, sem envio desde o aviso.'
                      when 'archived'  then 'A campanha foi arquivada, sem envio desde o aviso.'
                      when 'completed' then 'A campanha foi encerrada, sem envio desde o aviso.'
                      else                  'A campanha deixou de estar ativa, sem envio desde o aviso.'
                    end;
        elsif not exists (
                select 1 from ob_enrollments e
                 where e.campaign_id = v_cid
                   and e.status in ('active', 'waiting')) then
          classe := 'encerrado';
          motivo := 'A cadência terminou: ninguém segue em andamento na campanha.';
        elsif not exists (
                select 1
                  from ob_enrollments e
                  join ob_steps s on s.id = e.next_step_id
                 where e.campaign_id = v_cid
                   and e.status in ('active', 'waiting')
                   and (s.type = 'email' or s.type like 'linkedin\_%')) then
          classe := 'encerrado';
          motivo := 'Sem envio pendente: quem segue na campanha só aguarda um prazo ou o fim da cadência.';
        elsif not public.ob_in_window(v_camp.timezone, v_camp.active_days, v_camp.start_hour, v_camp.end_hour) then
          classe := 'encerrado';
          motivo := 'A janela de envio da campanha fechou, sem envio desde o aviso.';
        else
          classe := 'encerrado';
          motivo := 'Sem envio desde o aviso, mas a fila deixou de atender às condições do alerta.';
        end if;
      end if;

    elsif v_familia = 'sender_stuck' then
      v_canal := split_part(v_resto, ':', 1);
      v_conta := substr(v_resto, length(v_canal) + 2);
      if v_canal = 'linkedin' then
        select bool_or(s.active) into v_ativo
          from li_senders s
         where s.unipile_account_id = v_conta;
        select count(*), count(*) filter (where c.status = 'active')
          into v_vivas, v_vivas_ativas
          from ob_enrollments e
          join ob_campaigns c on c.id = e.campaign_id
         where e.assigned_linkedin_account = v_conta
           and e.status in ('active', 'waiting');
      elsif v_canal = 'email' then
        select bool_or(es.status = 'active') into v_ativo
          from email_senders es
         where es.from_email = v_conta;
        select count(*), count(*) filter (where c.status = 'active')
          into v_vivas, v_vivas_ativas
          from ob_enrollments e
          join email_senders es on es.id = e.assigned_email_sender_id
          join ob_campaigns c on c.id = e.campaign_id
         where es.from_email = v_conta
           and e.status in ('active', 'waiting');
      end if;
      if v_ativo is null then
        classe := 'encerrado';
        motivo := 'O remetente foi removido.';
      elsif v_ativo then
        classe := 'resolvido';
        motivo := 'O remetente foi reativado.';
      elsif coalesce(v_vivas, 0) = 0 then
        classe := 'encerrado';
        motivo := 'A fila do remetente terminou: ninguém em andamento depende dele.';
      elsif coalesce(v_vivas_ativas, 0) = 0 then
        classe := 'encerrado';
        motivo := 'As campanhas com fila neste remetente estão pausadas, arquivadas ou encerradas.';
      else
        classe := 'encerrado';
        motivo := 'O remetente segue inativo, mas a condição do alerta deixou de valer.';
      end if;

    elsif p_alert_key = 'cold_call_enrich:pendente_48h' then
      -- algum pedido que esteve na janela do alerta (48 h – 7 dias) passou de 7 dias ainda pendente?
      if exists (
           select 1
             from ob_cold_call_phone_enrich c
            where c.status = 'pending'
              and c.attempted_at <= now() - interval '7 days'
              and c.attempted_at >  p_opened_at - interval '7 days') then
        classe := 'encerrado';
        motivo := 'Encerrado sem solução: o pedido de telefone passou de 7 dias sem retorno do Apollo.';
      else
        classe := 'resolvido';
        motivo := 'O retorno do Apollo chegou para os pedidos pendentes.';
      end if;

    else
      classe := 'resolvido';
      motivo := 'A condição se normalizou.';
    end if;
  exception when others then
    -- nunca "resolvido" sem prova, e nunca derrubar a rodada inteira por causa de um motivo
    raise warning 'ob_alert_motivo: falha ao conferir o motivo de % (% %)', p_alert_key, sqlstate, sqlerrm;
    classe := 'encerrado';
    motivo := 'Não foi possível conferir o motivo do fechamento (erro ' || sqlstate || ').';
  end;
  return next;
end;
$fn$;
comment on function public.ob_alert_motivo(text, text, timestamptz) is
  'Classe (resolvido|encerrado) e motivo pt-BR do fechamento de um alerta, por família de chave. Roda antes de o reconcile v2 remover o estado. Erro interno = encerrado com o SQLSTATE no motivo (e raise warning).';

-- ── reconcile v2: o diff ─────────────────────────────────────────────────────
create function public.ob_alert_reconcile_v2_aplicar(p_source text, p_atual jsonb)
returns table (transition text, alert_key text, severity text, severity_antes text, title text,
               detail text, notify boolean, motivo_classe text, motivo text)
language plpgsql
volatile
security definer
set search_path = public
as $fn$
#variable_conflict use_column
declare
  v_aposentada boolean;
  v_cur        jsonb;
  v_fechar     jsonb;
  v_parte      jsonb;
  v_out        jsonb := '[]'::jsonb;
  v_desce      jsonb := '[]'::jsonb;
begin
  if p_source is null or btrim(p_source) = '' then
    raise exception 'ob_alert_reconcile_v2_aplicar: fonte vazia' using errcode = '22023';
  end if;
  if p_atual is null or jsonb_typeof(p_atual) <> 'array' then
    raise exception 'ob_alert_reconcile_v2_aplicar: o conjunto atual da fonte % tem de ser uma lista jsonb', p_source
      using errcode = '22023';
  end if;
  v_aposentada := p_source in ('ob_bounce_watch', 'warmup');

  -- uma rodada por fonte de cada vez (reentrante na mesma transação)
  perform pg_advisory_xact_lock(hashtext('ob_alert_reconcile_v2'), hashtext(p_source));

  -- 1) conjunto atual: uma linha por chave (chave repetida = vale o nível mais alto)
  select coalesce(jsonb_agg(to_jsonb(d) order by d.alert_key), '[]'::jsonb)
    into v_cur
    from (select distinct on (x.alert_key)
                 x.alert_key,
                 coalesce(nullif(btrim(x.severity), ''), 'warn')    as severity,
                 coalesce(nullif(btrim(x.title), ''), x.alert_key)  as title,
                 x.detail,
                 coalesce(x.notify, true)                           as notify
            from jsonb_to_recordset(p_atual)
                 as x(alert_key text, severity text, title text, detail text, notify boolean)
           where x.alert_key is not null
           order by x.alert_key, public.ob_alert_severidade_nivel(x.severity) desc) d;

  -- 2) fechamentos: classe e motivo calculados ANTES de remover o estado
  select coalesce(jsonb_agg(jsonb_build_object('alert_key', s.alert_key,
                                               'classe',    m.classe,
                                               'motivo',    m.motivo)
                            order by s.opened_at, s.alert_key), '[]'::jsonb)
    into v_fechar
    from ob_alert_state s
    cross join lateral public.ob_alert_motivo(s.alert_key, s.source, s.opened_at) m
   where s.source = p_source
     and not exists (select 1 from jsonb_array_elements(v_cur) c where c ->> 'alert_key' = s.alert_key);

  with del as (
    delete from ob_alert_state s
     using jsonb_to_recordset(v_fechar) as f(alert_key text, classe text, motivo text)
     where s.alert_key = f.alert_key
       and s.source = p_source
    returning s.alert_key, s.severity, s.title, s.detail, s.notify, s.opened_at,
              f.classe as f_classe, f.motivo as f_motivo
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'transition', 'recover', 'alert_key', del.alert_key, 'severity', del.severity,
           'severity_antes', null, 'title', del.title, 'detail', del.detail,
           'notify', del.notify and not v_aposentada,
           'motivo_classe', del.f_classe, 'motivo', del.f_motivo)
         order by del.opened_at, del.alert_key), '[]'::jsonb)
    into v_parte
    from del;
  v_out := v_out || v_parte;

  -- 3) aberturas (chave aberta por OUTRA fonte não reabre aqui, como no v1)
  with ins as (
    insert into ob_alert_state as s (alert_key, severity, title, detail, notify, source)
    select c.alert_key, c.severity, c.title, c.detail, c.notify, p_source
      from jsonb_to_recordset(v_cur)
           as c(alert_key text, severity text, title text, detail text, notify boolean)
     where not exists (select 1 from ob_alert_state x where x.alert_key = c.alert_key)
    on conflict on constraint ob_alert_state_pkey do nothing
    returning s.alert_key, s.severity, s.title, s.detail, s.notify
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'transition', 'open', 'alert_key', ins.alert_key, 'severity', ins.severity,
           'severity_antes', null, 'title', ins.title, 'detail', ins.detail,
           'notify', ins.notify, 'motivo_classe', null, 'motivo', null)
         order by ins.alert_key), '[]'::jsonb)
    into v_parte
    from ins;
  v_out := v_out || v_parte;

  -- 4) mudança de nível de chave que JÁ estava aberta nesta fonte: subir = escalate; descer = só estado
  with mud as (
    select s.alert_key, s.severity as antes, c.severity as depois, c.title as novo_titulo,
           c.detail as novo_detalhe, s.notify as s_notify
      from ob_alert_state s
      join jsonb_to_recordset(v_cur)
           as c(alert_key text, severity text, title text, detail text, notify boolean)
        on c.alert_key = s.alert_key
     where s.source = p_source
       and public.ob_alert_severidade_nivel(c.severity) <> public.ob_alert_severidade_nivel(s.severity)
  ), upd as (
    update ob_alert_state s
       set severity = mud.depois,
           title    = mud.novo_titulo
      from mud
     where s.alert_key = mud.alert_key
       and s.source = p_source
    returning s.alert_key, mud.antes, mud.depois, mud.novo_titulo, mud.novo_detalhe, mud.s_notify
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'transition', case when public.ob_alert_severidade_nivel(upd.depois)
                                   > public.ob_alert_severidade_nivel(upd.antes)
                              then 'escalate' else 'deescalate' end,
           'alert_key', upd.alert_key, 'severity', upd.depois, 'severity_antes', upd.antes,
           'title', upd.novo_titulo, 'detail', upd.novo_detalhe, 'notify', upd.s_notify,
           'motivo_classe', null, 'motivo', null)
         order by upd.alert_key), '[]'::jsonb)
    into v_parte
    from upd;
  v_out   := v_out   || coalesce((select jsonb_agg(e) from jsonb_array_elements(v_parte) e
                                   where e ->> 'transition' = 'escalate'), '[]'::jsonb);
  v_desce := v_desce || coalesce((select jsonb_agg(e) from jsonb_array_elements(v_parte) e
                                   where e ->> 'transition' = 'deescalate'), '[]'::jsonb);

  -- 5) detalhe atual e última vez visto
  update ob_alert_state s
     set detail = c.detail, last_seen_at = now()
    from jsonb_to_recordset(v_cur)
         as c(alert_key text, severity text, title text, detail text, notify boolean)
   where s.alert_key = c.alert_key
     and s.source = p_source;

  -- 6) auditoria (a descida também, sem mensagem)
  insert into ob_alert_log (transition, alert_key, severity, severity_antes, title, detail, source,
                            motivo_classe, motivo)
  select o.transition, o.alert_key, o.severity, o.severity_antes, o.title, o.detail, p_source,
         o.motivo_classe, o.motivo
    from jsonb_to_recordset(v_out || v_desce)
         as o(transition text, alert_key text, severity text, severity_antes text, title text,
              detail text, notify boolean, motivo_classe text, motivo text);

  -- 7) rodada boa desta fonte (só fica se a transação commitar)
  insert into ob_alert_fonte_rodada as r (source, ultima_rodada_em, abertos, transicoes)
  values (p_source, now(),
          (select count(*)::int from ob_alert_state s where s.source = p_source),
          jsonb_array_length(v_out))
  on conflict on constraint ob_alert_fonte_rodada_pkey do update
     set ultima_rodada_em = excluded.ultima_rodada_em,
         abertos          = excluded.abertos,
         transicoes       = excluded.transicoes;

  return query
  select e.j ->> 'transition', e.j ->> 'alert_key', e.j ->> 'severity', e.j ->> 'severity_antes',
         e.j ->> 'title', e.j ->> 'detail', (e.j ->> 'notify')::boolean,
         e.j ->> 'motivo_classe', e.j ->> 'motivo'
    from jsonb_array_elements(v_out) with ordinality as e(j, n)
   order by e.n;
end;
$fn$;
comment on function public.ob_alert_reconcile_v2_aplicar(text, jsonb) is
  'Reconcile v2, o diff: compara o conjunto atual (lista jsonb {alert_key,severity,title,detail,notify}) com ob_alert_state da fonte e devolve open / escalate (com severity_antes) / recover (com motivo_classe e motivo). Descida de nível só atualiza o estado. Grava ob_alert_log e ob_alert_fonte_rodada. Interno: use ob_alert_reconcile_v2(source).';

create function public.ob_alert_reconcile_v2(p_source text)
returns table (transition text, alert_key text, severity text, severity_antes text, title text,
               detail text, notify boolean, motivo_classe text, motivo text)
language plpgsql
volatile
security definer
set search_path = public
as $fn$
declare
  v_atual jsonb;
begin
  if p_source is null or p_source not in ('engine', 'email', 'ob_bounce_watch', 'warmup') then
    raise exception 'ob_alert_reconcile_v2: fonte desconhecida (%)', coalesce(p_source, 'nula')
      using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtext('ob_alert_reconcile_v2'), hashtext(p_source));

  if p_source = 'engine' then
    -- o status visto é atualizado ANTES do detector: é o relógio da reativação que a 5.0 vai ler nele
    perform public.ob_campaign_status_visto_atualizar();
    select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) into v_atual from public.ob_engine_alerts() a;
  elsif p_source = 'email' then
    v_atual := '[]'::jsonb;  -- [fonte email] vazia até a 3.0, que troca esta linha pelo detector ob_email_health_alerts(now())
  else
    v_atual := '[]'::jsonb;  -- fontes aposentadas (ob_bounce_watch, warmup): tudo fecha, com notify=false
  end if;

  return query select * from public.ob_alert_reconcile_v2_aplicar(p_source, v_atual);
end;
$fn$;
comment on function public.ob_alert_reconcile_v2(text) is
  'Reconcile v2 por fonte: engine (status visto + ob_engine_alerts), email (vazia até a 3.0), ob_bounce_watch e warmup (aposentadas: fecham tudo com notify=false). Ver ob_alert_reconcile_v2_aplicar.';

create function public.ob_alert_reconcile_engine_v2()
returns table (transition text, alert_key text, severity text, severity_antes text, title text,
               detail text, notify boolean, motivo_classe text, motivo text)
language sql
volatile
security definer
set search_path = public
set statement_timeout = '30s'
as $fn$
  select * from public.ob_alert_reconcile_v2('engine');
$fn$;
comment on function public.ob_alert_reconcile_engine_v2() is
  'RPC da edge ob-engine-alert v18 para a fonte engine. statement_timeout=30s próprio (o PostgREST herda 8 s do authenticator).';

create function public.ob_alert_reconcile_email()
returns table (transition text, alert_key text, severity text, severity_antes text, title text,
               detail text, notify boolean, motivo_classe text, motivo text)
language sql
volatile
security definer
set search_path = public
set statement_timeout = '30s'
as $fn$
  select * from public.ob_alert_reconcile_v2('email');
$fn$;
comment on function public.ob_alert_reconcile_email() is
  'RPC da edge ob-engine-alert v18 para a fonte email (conjunto vazio até a tarefa 3.0). statement_timeout=30s próprio.';

-- ── disparo único (eng_lifecycle: e spam_complaint:) ─────────────────────────
create function public.ob_alert_oneshot_claim(p_max integer default 20, p_max_age interval default interval '24 hours')
returns table (log_id bigint, prefixo text, evento text, ref text, alert_key text, severity text,
               title text, detail text, ts timestamptz)
language plpgsql
volatile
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
       and (starts_with(l.alert_key, 'eng_lifecycle:') or starts_with(l.alert_key, 'spam_complaint:'))
       and l.ts > now() - coalesce(p_max_age, interval '24 hours')
       and (not starts_with(l.alert_key, 'eng_lifecycle:')
            or public.ob_eng_lifecycle_notifiable(split_part(l.alert_key, ':', 2)))
     order by l.ts, l.id
     limit greatest(coalesce(p_max, 20), 1)
     for update skip locked
  ), upd as (
    update public.ob_alert_log l
       set posted_at = now()
      from cand
     where l.id = cand.id
    returning l.id, l.alert_key, l.severity, l.title, l.detail, l.ts
  )
  select upd.id,
         split_part(upd.alert_key, ':', 1),
         case when starts_with(upd.alert_key, 'eng_lifecycle:') then split_part(upd.alert_key, ':', 2) end,
         case when starts_with(upd.alert_key, 'eng_lifecycle:')
              then nullif(split_part(upd.alert_key, ':', 3), '')
              else nullif(substr(upd.alert_key, length(split_part(upd.alert_key, ':', 1)) + 2), '') end,
         upd.alert_key, upd.severity, upd.title, upd.detail, upd.ts
    from upd
   order by upd.ts, upd.id;
end;
$fn$;
comment on function public.ob_alert_oneshot_claim(integer, interval) is
  'Faixa de disparo único: reivindica (posted_at = now()) os eventos pendentes de ob_alert_log com prefixo eng_lifecycle: (só os notificáveis) ou spam_complaint:, com até p_max_age de idade. Generaliza ob_eng_lifecycle_claim, que continua no ar.';

create function public.ob_alert_oneshot_unclaim(p_log_ids bigint[])
returns integer
language plpgsql
volatile
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  v_n integer;
begin
  update public.ob_alert_log l
     set posted_at = null
   where l.id = any (coalesce(p_log_ids, '{}'::bigint[]))
     and l.transition = 'fired'
     and l.posted_at is not null
     and (starts_with(l.alert_key, 'eng_lifecycle:') or starts_with(l.alert_key, 'spam_complaint:'));
  get diagnostics v_n = row_count;
  return v_n;
end;
$fn$;
comment on function public.ob_alert_oneshot_unclaim(bigint[]) is
  'Devolve à fila (posted_at = null) os eventos de disparo único que o Discord recusou. Só mexe em linha fired dos dois prefixos e ainda reivindicada (idempotente).';

-- ── resumo diário ────────────────────────────────────────────────────────────
create function public.ob_alert_digest(p_dias integer default 3)
returns table (alert_key text, severity text, title text, detail text, aberto_ha interval,
               source text, tipo text, idade_texto text)
language plpgsql
stable
security definer
set search_path = public
as $fn$
#variable_conflict use_column
begin
  if p_dias is null or p_dias < 0 then
    raise exception 'ob_alert_digest: p_dias tem de ser 0 ou mais (recebido %)', coalesce(p_dias::text, 'nulo')
      using errcode = '22023';
  end if;

  -- os alertas abertos há mais de p_dias, do mais antigo ao mais novo
  return query
  select s.alert_key, s.severity, s.title, s.detail, now() - s.opened_at, s.source,
         'alerta'::text, public.ob_alert_idade_texto(now() - s.opened_at)
    from ob_alert_state s
   where s.notify
     and s.opened_at < now() - make_interval(days => p_dias)
     -- fonte que não fecha o próprio estado (o vigia antigo) só conta o que viu nas últimas 25 h
     and (s.source in ('engine', 'email', 'warmup') or s.last_seen_at > now() - interval '25 hours')
   order by s.opened_at, s.alert_key;

  -- e a idade da última rodada boa de cada fonte do reconcile v2
  return query
  select 'fonte:' || f.fonte,
         case when r.ultima_rodada_em is null or r.ultima_rodada_em < now() - interval '1 hour'
              then 'warn' else 'info' end,
         f.nome,
         case when r.ultima_rodada_em is null then 'nenhuma rodada registrada'
              else 'última rodada boa ' || public.ob_alert_idade_texto(now() - r.ultima_rodada_em) end,
         now() - r.ultima_rodada_em,
         f.fonte,
         'fonte'::text,
         public.ob_alert_idade_texto(now() - r.ultima_rodada_em)
    from (values (1, 'engine', 'alertas do motor'), (2, 'email', 'alertas de e-mail')) as f(ordem, fonte, nome)
    left join ob_alert_fonte_rodada r on r.source = f.fonte
   order by f.ordem;
end;
$fn$;
comment on function public.ob_alert_digest(integer) is
  'Resumo diário: alertas abertos (notify) há mais de p_dias, de todas as fontes, do mais antigo ao mais novo (tipo=alerta), e a idade da última rodada boa de engine e email (tipo=fonte; severity=warn se passou de 1 h).';

-- ── permissões ───────────────────────────────────────────────────────────────
revoke all on function public.ob_alert_severidade_nivel(text)                     from public, anon, authenticated;
revoke all on function public.ob_alert_idade_texto(interval)                      from public, anon, authenticated;
revoke all on function public.ob_campaign_status_visto_atualizar()                from public, anon, authenticated;
revoke all on function public.ob_alert_motivo(text, text, timestamptz)            from public, anon, authenticated;
revoke all on function public.ob_alert_reconcile_v2_aplicar(text, jsonb)          from public, anon, authenticated;
revoke all on function public.ob_alert_reconcile_v2(text)                         from public, anon, authenticated;
revoke all on function public.ob_alert_reconcile_engine_v2()                      from public, anon, authenticated;
revoke all on function public.ob_alert_reconcile_email()                          from public, anon, authenticated;
revoke all on function public.ob_alert_oneshot_claim(integer, interval)           from public, anon, authenticated;
revoke all on function public.ob_alert_oneshot_unclaim(bigint[])                  from public, anon, authenticated;
revoke all on function public.ob_alert_digest(integer)                            from public, anon, authenticated;
grant execute on function public.ob_alert_severidade_nivel(text)                  to service_role;
grant execute on function public.ob_alert_idade_texto(interval)                   to service_role;
grant execute on function public.ob_campaign_status_visto_atualizar()             to service_role;
grant execute on function public.ob_alert_motivo(text, text, timestamptz)         to service_role;
grant execute on function public.ob_alert_reconcile_v2_aplicar(text, jsonb)       to service_role;
grant execute on function public.ob_alert_reconcile_v2(text)                      to service_role;
grant execute on function public.ob_alert_reconcile_engine_v2()                   to service_role;
grant execute on function public.ob_alert_reconcile_email()                       to service_role;
grant execute on function public.ob_alert_oneshot_claim(integer, interval)        to service_role;
grant execute on function public.ob_alert_oneshot_unclaim(bigint[])               to service_role;
grant execute on function public.ob_alert_digest(integer)                         to service_role;

-- ── conferência final: o que já existia segue igual; os wrappers têm o timeout ─
do $confere$
declare
  v_md5 text;
  v_cfg text[];
  r record;
begin
  for r in
    select * from (values
      ('public.ob_alert_reconcile(text)',                    '7f28879822c1bfa3c32e3df50937fe1e'),
      ('public.ob_engine_alert_reconcile()',                 'd6d6b5157f5deebe2eeceac2fd78ba23'),
      ('public.ob_engine_alerts()',                          'e3d4dba64da9901519fe4bf9e8af90ee'),
      ('public.ob_eng_lifecycle_claim(integer,interval)',    'd66a2d7f2c98f8c4997e7c22bcb760d6'),
      ('public.ob_eng_lifecycle_unclaim(bigint[])',          '6902ea49cc9f5294c40df64230601c20')
    ) as t(sig, md5_esperado)
  loop
    select md5(p.prosrc) into v_md5 from pg_proc p where p.oid = to_regprocedure(r.sig);
    if v_md5 is distinct from r.md5_esperado then
      raise exception 'alertas_02: % mudou durante a migração', r.sig;
    end if;
  end loop;
  for r in select unnest(array['public.ob_alert_reconcile_engine_v2()', 'public.ob_alert_reconcile_email()']) as sig
  loop
    select p.proconfig into v_cfg from pg_proc p where p.oid = to_regprocedure(r.sig);
    if not ('statement_timeout=30s' = any (v_cfg)) or not ('search_path=public' = any (v_cfg)) then
      raise exception 'alertas_02: proconfig inesperado em %: %', r.sig, v_cfg;
    end if;
  end loop;
  if (select count(*) from public.ob_campaign_status_visto) <> (select count(*) from public.ob_campaigns) then
    raise exception 'alertas_02: a semeadura do status visto não cobriu todas as campanhas';
  end if;
end $confere$;

notify pgrst, 'reload schema';
-- ===== TRECHO APLICADO 2 (migração alertas_02b_cron_resumo) =====
do $guarda$
begin
  if exists (select 1 from cron.job where jobname = 'ob_alert_digest') then
    raise exception 'alertas_02b: o cron ob_alert_digest já existe';
  end if;
  if to_regprocedure('public.ob_alert_digest(integer)') is null then
    raise exception 'alertas_02b: ob_alert_digest(integer) não existe; aplicar alertas_02_reconcile_v2 antes';
  end if;
end $guarda$;

-- Resumo diário dos alertas abertos há mais de 3 dias: dias úteis às 12:00 UTC = 9h de Brasília (BRT, sem
-- horário de verão). Mesma forma do cron 38 (ob_engine_alert): o segredo é lido do Vault na hora da chamada,
-- nunca escrito no comando. Desfazer: select cron.unschedule('ob_alert_digest');
select cron.schedule('ob_alert_digest', '0 12 * * 1-5', $cmd$
  select net.http_post(
    url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-engine-alert',
    headers := jsonb_build_object('Content-Type','application/json','x-li-secret',
               (select decrypted_secret from vault.decrypted_secrets where name='LI_PUSH_SECRET')),
    body := '{"mode":"digest"}'::jsonb, timeout_milliseconds := 60000);
$cmd$);
-- ===== TRECHO APLICADO 3 (migração alertas_02c_resumo_sem_vigia) =====
-- review M1 (06/11): o resumo diário não lista o vigia antigo (ob_bounce_watch) até a 3.0 aposentá-lo.
do $patch$
declare
  v_sig    text := 'public.ob_alert_digest(integer)';
  v_antes  text := '6fd98711acdbde3440b934540d49b6fb';
  v_depois text := 'd4773d05d7f3ffcc0d825d4a0d4c3247';
  v_trocas text[] := array[
    [$de$     -- fonte que não fecha o próprio estado (o vigia antigo) só conta o que viu nas últimas 25 h
     and (s.source in ('engine', 'email', 'warmup') or s.last_seen_at > now() - interval '25 hours')$de$, $para$     -- só as fontes do reconcile: o vigia antigo (ob_bounce_watch) fica fora até a 3.0 aposentá-lo (review M1)
     and s.source in ('engine', 'email', 'warmup')$para$]
  ];
  v_def text;
  v_src text;
  v_n   integer;
  i     integer;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_antes then
    raise exception 'alertas_02c_resumo_sem_vigia: % mudou (md5 % <> %); conferir antes de aplicar', v_sig, coalesce(md5(v_src), 'ausente'), v_antes;
  end if;
  v_def := pg_get_functiondef(to_regprocedure(v_sig));
  for i in 1 .. array_length(v_trocas, 1) loop
    v_n := (length(v_def) - length(replace(v_def, v_trocas[i][1], ''))) / length(v_trocas[i][1]);
    if v_n <> 1 then
      raise exception 'alertas_02c_resumo_sem_vigia: âncora % de % aparece % vez(es)', i, v_sig, v_n;
    end if;
    v_def := replace(v_def, v_trocas[i][1], v_trocas[i][2]);
  end loop;
  execute v_def;
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_depois then
    raise exception 'alertas_02c_resumo_sem_vigia: corpo novo de % com md5 % (esperado %)', v_sig, md5(v_src), v_depois;
  end if;
end $patch$;

notify pgrst, 'reload schema';
-- ===== TRECHO APLICADO 4 (migração alertas_02d_review_ajustes) =====
-- Ajustes do review da 2.0 (06/11): A1 histerese, B3 desfazer registrado, M2 fila suspensa, M3 "resolvido" só
-- com prova, B8 idade da reclamação de spam, B4 resumo às 12:05. Patches âncora-aborta nas funções da tarefa e
-- objetos novos; nada vivo de antes da 2.0 é tocado.
do $guarda$
begin
  if to_regprocedure('public.ob_alert_desfazer(jsonb)') is not null then
    raise exception 'alertas_02d: ob_alert_desfazer já existe; esta migração não se reaplica';
  end if;
  if not exists (select 1 from cron.job where jobname = 'ob_alert_digest' and schedule = '0 12 * * 1-5') then
    raise exception 'alertas_02d: o cron ob_alert_digest não está como a 2.0 deixou (0 12 * * 1-5)';
  end if;
end $guarda$;

-- A1: o maior nível já avisado desde opened_at. Nulo = nunca avisado (o v1 e o vigia não gravam; o reconcile v2
-- usa o nível atual no lugar).
alter table public.ob_alert_state add column if not exists nivel_avisado integer;
comment on column public.ob_alert_state.nivel_avisado is
  'Reconcile v2: maior nível (ob_alert_severidade_nivel) já avisado desde opened_at. Escalada só notifica acima dele (histerese). Nulo = usa o nível atual.';

-- B3: o estado anterior a uma mudança de nível (para desfazer) e a marca de transição que o Discord recusou.
alter table public.ob_alert_log
  add column if not exists antes jsonb,
  add column if not exists discord_recusou_em timestamptz;
comment on column public.ob_alert_log.antes is
  'Reconcile v2, mudança de nível: {severity, title, nivel_avisado} de antes. É o que ob_alert_desfazer devolve.';
comment on column public.ob_alert_log.discord_recusou_em is
  'O Discord recusou esta transição. open/escalate: desfeita (sai de novo no ciclo seguinte). recover: a mensagem de fechamento não chegou ao canal.';

create function public.ob_alert_desfazer(p_recusadas jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $fn$
declare
  r        record;
  v_log    record;
  v_n      integer;
  v_abertas     integer := 0;
  v_escaladas   integer := 0;
  v_fechamentos integer := 0;
  v_falhas jsonb := '[]'::jsonb;
begin
  if p_recusadas is null or jsonb_typeof(p_recusadas) <> 'array' then
    raise exception 'ob_alert_desfazer: esperava uma lista jsonb de {transition, alert_key}' using errcode = '22023';
  end if;
  for r in
    select x.transition, x.alert_key
      from jsonb_to_recordset(p_recusadas) as x(transition text, alert_key text)
  loop
    -- a linha do log desta transição: a mais recente da chave, ainda sem marca
    select l.id, l.antes into v_log
      from ob_alert_log l
     where l.alert_key = r.alert_key
       and l.transition = r.transition
       and l.discord_recusou_em is null
     order by l.id desc
     limit 1
     for update;
    if not found then
      v_falhas := v_falhas || jsonb_build_object('alert_key', r.alert_key, 'transition', r.transition,
                                                 'erro', 'linha do log não encontrada');
      continue;
    end if;
    if r.transition = 'open' then
      delete from ob_alert_state s where s.alert_key = r.alert_key;
      get diagnostics v_n = row_count;
      v_abertas := v_abertas + v_n;
    elsif r.transition = 'escalate' then
      if v_log.antes is null then
        v_falhas := v_falhas || jsonb_build_object('alert_key', r.alert_key, 'transition', r.transition,
                                                   'erro', 'escalada sem o estado de antes');
        continue;
      end if;
      update ob_alert_state s
         set severity      = coalesce(v_log.antes ->> 'severity', s.severity),
             title         = coalesce(v_log.antes ->> 'title', s.title),
             nivel_avisado = (v_log.antes ->> 'nivel_avisado')::integer
       where s.alert_key = r.alert_key;
      get diagnostics v_n = row_count;
      v_escaladas := v_escaladas + v_n;
    elsif r.transition = 'recover' then
      -- o estado já saiu e não volta: fica a marca de que o fechamento não chegou ao canal
      v_fechamentos := v_fechamentos + 1;
    else
      v_falhas := v_falhas || jsonb_build_object('alert_key', r.alert_key, 'transition', r.transition,
                                                 'erro', 'transição que não se desfaz');
      continue;
    end if;
    update ob_alert_log l set discord_recusou_em = now() where l.id = v_log.id;
  end loop;
  return jsonb_build_object('abertas', v_abertas, 'escaladas', v_escaladas,
                            'fechamentos_nao_postados', v_fechamentos, 'falhas', v_falhas);
end;
$fn$;
comment on function public.ob_alert_desfazer(jsonb) is
  'Edge v18: desfaz o que o Discord recusou. open → remove o estado; escalate → devolve severity, title e nivel_avisado de antes (ob_alert_log.antes); recover → só marca. Marca a linha do log em discord_recusou_em.';
revoke all on function public.ob_alert_desfazer(jsonb) from public, anon, authenticated;
grant execute on function public.ob_alert_desfazer(jsonb) to service_role;

do $patch$
declare
  v_sig    text := 'public.ob_alert_motivo(text,text,timestamp with time zone)';
  v_antes  text := 'f467f65ec1dfe483fd6994bcfcab5eca';
  v_depois text := 'b0b1276f9eb8560ea942a8890f45ae74';
  v_trocas text[] := array[
    [$de$  v_vivas_ativas integer;
begin$de$, $para$  v_vivas_ativas integer;
  v_suspensas    integer;
begin$para$],
    [$de$                   and e.status in ('active', 'waiting')) then
          classe := 'encerrado';
          motivo := 'A cadência terminou: ninguém segue em andamento na campanha.';$de$, $para$                   and e.status in ('active', 'waiting')) then
          -- fila suspensa à espera do remetente não é cadência terminada (review M2)
          select count(*)::int into v_suspensas
            from ob_enrollments e
           where e.campaign_id = v_cid
             and e.status = 'paused_sender';
          classe := 'encerrado';
          motivo := case when v_suspensas > 0
                         then format('A fila da campanha foi suspensa à espera do remetente: %s pessoa(s) paradas até ele voltar ou ser trocado.', v_suspensas)
                         else 'A cadência terminou: ninguém segue em andamento na campanha.' end;$para$],
    [$de$      elsif coalesce(v_vivas, 0) = 0 then
        classe := 'encerrado';
        motivo := 'A fila do remetente terminou: ninguém em andamento depende dele.';$de$, $para$      elsif coalesce(v_vivas, 0) = 0 then
        -- fila suspensa à espera do remetente não é fila terminada (review M2)
        if v_canal = 'linkedin' then
          select count(*)::int into v_suspensas
            from ob_enrollments e
           where e.assigned_linkedin_account = v_conta
             and e.status = 'paused_sender';
        else
          select count(*)::int into v_suspensas
            from ob_enrollments e
            join email_senders es on es.id = e.assigned_email_sender_id
           where es.from_email = v_conta
             and e.status = 'paused_sender';
        end if;
        classe := 'encerrado';
        motivo := case when v_suspensas > 0
                       then format('A fila foi suspensa à espera do remetente: %s pessoa(s) paradas até ele voltar ou ser trocado.', v_suspensas)
                       else 'A fila do remetente terminou: ninguém em andamento depende dele.' end;$para$],
    [$de$      else
        classe := 'resolvido';
        motivo := 'O retorno do Apollo chegou para os pedidos pendentes.';
      end if;

    else
      classe := 'resolvido';
      motivo := 'A condição se normalizou.';
    end if;$de$, $para$      elsif exists (
           select 1
             from ob_cold_call_phone_enrich c
            where c.status = 'pending'
              and c.attempted_at <= now() - interval '48 hours'
              and c.attempted_at >  p_opened_at - interval '7 days') then
        -- ainda pendente dentro da janela: o alerta sumiu sem o pedido sair de pending (review M3)
        classe := 'encerrado';
        motivo := 'Encerrado sem prova de solução: ainda há pedido de telefone pendente; a checagem do cold call pode ter falhado.';
      else
        classe := 'resolvido';
        motivo := 'O retorno do Apollo chegou para os pedidos pendentes.';
      end if;

    -- review M3: daqui para baixo, 🟢 só com prova de que o problema sumiu depois da abertura
    elsif v_familia = 'webhook_silent' then
      if (v_resto = 'unipile'
          and exists (select 1 from li_webhook_raw w where w.received_at > p_opened_at))
         or (v_resto = 'email_inbound'
          and exists (select 1 from warmup_log w where w.direction = 'reply' and w.sent_at > p_opened_at)) then
        classe := 'resolvido';
        motivo := 'Chegou evento novo depois do aviso.';
      else
        classe := 'encerrado';
        motivo := 'Encerrado sem prova de solução: nenhum evento novo chegou desde o aviso.';
      end if;

    elsif v_familia = 'li_account_down' then
      select bool_or(s.active) into v_ativo
        from li_senders s
       where s.unipile_account_id = v_resto;
      if v_ativo is null then
        classe := 'encerrado';
        motivo := 'A conta foi removida.';
      elsif not v_ativo then
        classe := 'encerrado';
        motivo := 'A conta foi desativada.';
      elsif exists (select 1 from li_outbox o
                     where o.unipile_account_id = v_resto and o.connection_sent_at > p_opened_at)
         or exists (select 1 from li_outbox_steps st join li_outbox o on o.id = st.outbox_id
                     where o.unipile_account_id = v_resto and st.sent_at > p_opened_at) then
        classe := 'resolvido';
        motivo := 'A conta voltou a enviar depois do aviso.';
      else
        classe := 'encerrado';
        motivo := 'Encerrado sem prova de solução: a conta não enviou nada desde o aviso.';
      end if;

    elsif v_familia = 'eng_error' then
      v_cid := case when v_resto ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then v_resto::uuid end;
      if v_cid is not null and exists (
           select 1 from ob_eng_events ev
            where ev.routine_id = v_cid
              and ev.event_type = 'li_post_reacted'
              and ev.created_at > p_opened_at) then
        classe := 'resolvido';
        motivo := 'A rotina voltou a reagir depois do aviso.';
      else
        classe := 'encerrado';
        motivo := 'Encerrado sem prova de solução: a rotina não reagiu com sucesso desde o aviso.';
      end if;

    elsif v_familia = 'li_engage_error' then
      if exists (
           select 1 from ob_li_engagements g
            where g.unipile_account_id = v_resto
              and g.status = 'done'
              and g.done_at > p_opened_at
              and coalesce(g.payload ->> 'achado_por', '') <> 'pre_conferencia') then
        classe := 'resolvido';
        motivo := 'A conta voltou a visitar, curtir ou comentar depois do aviso.';
      else
        classe := 'encerrado';
        motivo := 'Encerrado sem prova de solução: nenhuma ação de engajamento deu certo desde o aviso.';
      end if;

    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;$para$]
  ];
  v_def text;
  v_src text;
  v_n   integer;
  i     integer;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_antes then
    raise exception 'alertas_02d_review_ajustes: % mudou (md5 % <> %); conferir antes de aplicar', v_sig, coalesce(md5(v_src), 'ausente'), v_antes;
  end if;
  v_def := pg_get_functiondef(to_regprocedure(v_sig));
  for i in 1 .. array_length(v_trocas, 1) loop
    v_n := (length(v_def) - length(replace(v_def, v_trocas[i][1], ''))) / length(v_trocas[i][1]);
    if v_n <> 1 then
      raise exception 'alertas_02d_review_ajustes: âncora % de % aparece % vez(es)', i, v_sig, v_n;
    end if;
    v_def := replace(v_def, v_trocas[i][1], v_trocas[i][2]);
  end loop;
  execute v_def;
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_depois then
    raise exception 'alertas_02d_review_ajustes: corpo novo de % com md5 % (esperado %)', v_sig, md5(v_src), v_depois;
  end if;
end $patch$;

do $patch$
declare
  v_sig    text := 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)';
  v_antes  text := 'ddbd4db19e5f89c931de3239004defe0';
  v_depois text := 'f6338b6f90ef4a38833a7875bbc07899';
  v_trocas text[] := array[
    [$de$    insert into ob_alert_state as s (alert_key, severity, title, detail, notify, source)
    select c.alert_key, c.severity, c.title, c.detail, c.notify, p_source
$de$, $para$    insert into ob_alert_state as s (alert_key, severity, title, detail, notify, source, nivel_avisado)
    select c.alert_key, c.severity, c.title, c.detail, c.notify, p_source,
           case when c.notify then public.ob_alert_severidade_nivel(c.severity) end
$para$],
    [$de$  -- 4) mudança de nível de chave que JÁ estava aberta nesta fonte: subir = escalate; descer = só estado
  with mud as (
    select s.alert_key, s.severity as antes, c.severity as depois, c.title as novo_titulo,
           c.detail as novo_detalhe, s.notify as s_notify
      from ob_alert_state s$de$, $para$  -- 4) mudança de nível de chave que JÁ estava aberta nesta fonte (review A1, histerese):
  --    escalate   = o nível passa do maior já avisado desde opened_at (nivel_avisado) → mensagem;
  --    reescalate = sobe de novo até um nível já avisado → só estado e log;
  --    deescalate = desce → só estado e log.
  --    O log guarda em `antes` o estado anterior, que é o que ob_alert_desfazer devolve (review B3).
  with mud as (
    select s.alert_key, s.severity as antes, c.severity as depois, c.title as novo_titulo,
           c.detail as novo_detalhe, s.notify as s_notify, s.title as titulo_antes,
           s.nivel_avisado as avisado_antes,
           case when public.ob_alert_severidade_nivel(c.severity)
                     > greatest(public.ob_alert_severidade_nivel(s.severity),
                                coalesce(s.nivel_avisado, public.ob_alert_severidade_nivel(s.severity)))
                  then 'escalate'
                when public.ob_alert_severidade_nivel(c.severity) > public.ob_alert_severidade_nivel(s.severity)
                  then 'reescalate'
                else 'deescalate' end as tipo
      from ob_alert_state s$para$],
    [$de$       set severity = mud.depois,
           title    = mud.novo_titulo
      from mud
     where s.alert_key = mud.alert_key
       and s.source = p_source
    returning s.alert_key, mud.antes, mud.depois, mud.novo_titulo, mud.novo_detalhe, mud.s_notify
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'transition', case when public.ob_alert_severidade_nivel(upd.depois)
                                   > public.ob_alert_severidade_nivel(upd.antes)
                              then 'escalate' else 'deescalate' end,
           'alert_key', upd.alert_key, 'severity', upd.depois, 'severity_antes', upd.antes,
           'title', upd.novo_titulo, 'detail', upd.novo_detalhe, 'notify', upd.s_notify,
           'motivo_classe', null, 'motivo', null)$de$, $para$       set severity      = mud.depois,
           title         = mud.novo_titulo,
           nivel_avisado = case when mud.tipo = 'escalate' and mud.s_notify
                                then public.ob_alert_severidade_nivel(mud.depois)
                                else s.nivel_avisado end
      from mud
     where s.alert_key = mud.alert_key
       and s.source = p_source
    returning s.alert_key, mud.antes, mud.depois, mud.novo_titulo, mud.novo_detalhe, mud.s_notify,
              mud.tipo, mud.titulo_antes, mud.avisado_antes
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'transition', upd.tipo,
           'alert_key', upd.alert_key, 'severity', upd.depois, 'severity_antes', upd.antes,
           'title', upd.novo_titulo, 'detail', upd.novo_detalhe, 'notify', upd.s_notify,
           'motivo_classe', null, 'motivo', null,
           'antes', jsonb_build_object('severity', upd.antes, 'title', upd.titulo_antes,
                                       'nivel_avisado', upd.avisado_antes))$para$],
    [$de$                                   where e ->> 'transition' = 'deescalate'), '[]'::jsonb);$de$, $para$                                   where e ->> 'transition' in ('deescalate', 'reescalate')), '[]'::jsonb);$para$],
    [$de$  insert into ob_alert_log (transition, alert_key, severity, severity_antes, title, detail, source,
                            motivo_classe, motivo)
  select o.transition, o.alert_key, o.severity, o.severity_antes, o.title, o.detail, p_source,
         o.motivo_classe, o.motivo
    from jsonb_to_recordset(v_out || v_desce)
         as o(transition text, alert_key text, severity text, severity_antes text, title text,
              detail text, notify boolean, motivo_classe text, motivo text);$de$, $para$  insert into ob_alert_log (transition, alert_key, severity, severity_antes, title, detail, source,
                            motivo_classe, motivo, antes)
  select o.transition, o.alert_key, o.severity, o.severity_antes, o.title, o.detail, p_source,
         o.motivo_classe, o.motivo, o.antes
    from jsonb_to_recordset(v_out || v_desce)
         as o(transition text, alert_key text, severity text, severity_antes text, title text,
              detail text, notify boolean, motivo_classe text, motivo text, antes jsonb);$para$]
  ];
  v_def text;
  v_src text;
  v_n   integer;
  i     integer;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_antes then
    raise exception 'alertas_02d_review_ajustes: % mudou (md5 % <> %); conferir antes de aplicar', v_sig, coalesce(md5(v_src), 'ausente'), v_antes;
  end if;
  v_def := pg_get_functiondef(to_regprocedure(v_sig));
  for i in 1 .. array_length(v_trocas, 1) loop
    v_n := (length(v_def) - length(replace(v_def, v_trocas[i][1], ''))) / length(v_trocas[i][1]);
    if v_n <> 1 then
      raise exception 'alertas_02d_review_ajustes: âncora % de % aparece % vez(es)', i, v_sig, v_n;
    end if;
    v_def := replace(v_def, v_trocas[i][1], v_trocas[i][2]);
  end loop;
  execute v_def;
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_depois then
    raise exception 'alertas_02d_review_ajustes: corpo novo de % com md5 % (esperado %)', v_sig, md5(v_src), v_depois;
  end if;
end $patch$;

do $patch$
declare
  v_sig    text := 'public.ob_alert_oneshot_claim(integer,interval)';
  v_antes  text := 'f1340068f9fbea443e1932b267d9e396';
  v_depois text := 'f86af2ae772bc7d1ec98b78195b50199';
  v_trocas text[] := array[
    [$de$       and l.ts > now() - coalesce(p_max_age, interval '24 hours')$de$, $para$       and l.ts > now() - case when starts_with(l.alert_key, 'spam_complaint:') then interval '7 days'
                                else coalesce(p_max_age, interval '24 hours') end  -- review B8$para$]
  ];
  v_def text;
  v_src text;
  v_n   integer;
  i     integer;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_antes then
    raise exception 'alertas_02d_review_ajustes: % mudou (md5 % <> %); conferir antes de aplicar', v_sig, coalesce(md5(v_src), 'ausente'), v_antes;
  end if;
  v_def := pg_get_functiondef(to_regprocedure(v_sig));
  for i in 1 .. array_length(v_trocas, 1) loop
    v_n := (length(v_def) - length(replace(v_def, v_trocas[i][1], ''))) / length(v_trocas[i][1]);
    if v_n <> 1 then
      raise exception 'alertas_02d_review_ajustes: âncora % de % aparece % vez(es)', i, v_sig, v_n;
    end if;
    v_def := replace(v_def, v_trocas[i][1], v_trocas[i][2]);
  end loop;
  execute v_def;
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_depois then
    raise exception 'alertas_02d_review_ajustes: corpo novo de % com md5 % (esperado %)', v_sig, md5(v_src), v_depois;
  end if;
end $patch$;

-- B4: o resumo sai às 12:05 UTC (9h05 de Brasília), depois da rodada das 12:00 do cron 38: lê o estado já
-- reconciliado e não disputa o webhook no mesmo segundo. O comando não muda.
select cron.alter_job(job_id := (select jobid from cron.job where jobname = 'ob_alert_digest'), schedule := '5 12 * * 1-5');
do $confere$
begin
  if not exists (select 1 from cron.job where jobname = 'ob_alert_digest' and schedule = '5 12 * * 1-5' and active) then
    raise exception 'alertas_02d: o cron do resumo não ficou em 5 12 * * 1-5';
  end if;
end $confere$;

notify pgrst, 'reload schema';
