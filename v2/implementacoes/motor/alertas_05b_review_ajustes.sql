-- =============================================================================
-- alertas_05b_review_ajustes  |  tarefa 5.0 de prd-alertas-acionaveis — ajustes do review (5_task_review.md)
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). Parte do estado publicado pela alertas_05 (20261106191728):
--   ob_engine_alerts 640a430e…, ob_alert_motivo a69594be…, ob_motor_dias_envio d2177863…,
--   ob_motor_horas_envio c610dbf2…, ob_motor_envios_pendentes cacba396…  (a guarda do início confere os 5).
--
-- O QUE MUDA
--   A1  O relógio do ramo 8 é POR TIPO de envio pendente (e-mail, convite, mensagem/inmail, visita, curtida,
--       comentário): um envio de OUTRO tipo não zera a contagem. O 🟢 do ob_alert_motivo (campaign_stale e
--       campaign_starved) e o fim da retenção do ramo 14 exigem envio do tipo que estava parado, lido do detalhe
--       do aviso ("envio parado: convites …"). Em 06/11 19:45 o laço de convites da Talent Pool US (offer) fechou
--       como "voltou a enviar" por causa de UMA mensagem de convite antigo aceito.
--   M2  Pendência alinhada ao ob_tick vivo (md5 066a986c…): DISTANCE_1 é 1º grau; o prazo em dias só segura
--       mensagem/inmail; matrícula sem li_outbox ganha o tratamento do tick (a linha nasce agora); no LinkedIn a
--       janela é a do MERCADO da conta (li_market_config), não a da campanha, e a pendência do LinkedIn vai até
--       agora + 50 min (o tick sonda a cada 45 min fora da janela da conta).
--   B2  ob_motor_dias_envio avisa (raise warning) quando cron.timezone não é GMT/UTC e quando o agendamento
--       restringe dia do mês ou mês.
--   K1  O limite do ramo 8 fica numa função só, ob_motor_limite_sem_envio(janela): hoje "uma janela" (decisão da
--       Karime pendente; para "uma janela + 1 h", trocar o corpo dela).
--
-- Funções novas: ob_motor_tipos_envio, ob_motor_limite_sem_envio, ob_motor_pendentes_por_tipo,
--   ob_motor_horas_envio_canal, ob_motor_envio_parado_voltou. Reescritas (create or replace, mesma assinatura):
--   ob_motor_dias_envio, ob_motor_horas_envio, ob_motor_envios_pendentes. Patch âncora-aborta: ob_alert_motivo
--   (1 trecho) e ob_engine_alerts (ramos 8 e 14; os outros 17 provados por md5 e prova reversa).
-- ROLLBACK: motor/alertas_05_rollback.sql (volta o detector a e3d4dba6… e o motivo a e8b32cf4…).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: o estado de partida é o da alertas_05
-- -----------------------------------------------------------------------------
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_engine_alerts()', '640a430e81df940e65617a08a8463735'),
      ('public.ob_alert_motivo(text, text, timestamptz)', 'a69594bea67d5766d7a4d68dc4cf62d7'),
      ('public.ob_motor_dias_envio(text)', 'd2177863392e2e30e05113af6d051c97'),
      ('public.ob_motor_horas_envio(uuid, timestamptz, timestamptz)', 'c610dbf2ed404155f3353011bb0fddd9'),
      ('public.ob_motor_envios_pendentes(uuid)', 'cacba3962c52e6f3aaec10e31d6e23cf')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_05b: % mudou (esperado %): migração abortada', r.f, r.m;
    end if;
  end loop;
end;
$guarda$;

-- -----------------------------------------------------------------------------
-- 1) Funções novas
-- -----------------------------------------------------------------------------
create function public.ob_motor_tipos_envio()
returns table (familia text, canal text, rotulo text, eventos text[], ordem integer)
language sql
immutable
set search_path = public
as $f$
  -- Tipos de envio dos alertas de campanha parada: o passo (ob_steps.type; inmail conta como mensagem), o canal,
  -- o rótulo que aparece no aviso e os eventos de ob_activities que provam o envio DAQUELE tipo.
  -- linkedin_reply_comment não entra: o ob_tick o pula e avança (não é envio pendente).
  values ('email',                 'email',    'e-mails',     array['email_sent'],         1),
         ('linkedin_invite',       'linkedin', 'convites',    array['li_invite_sent'],     2),
         ('linkedin_message',      'linkedin', 'mensagens',   array['li_message_sent'],    3),
         ('linkedin_visit',        'linkedin', 'visitas',     array['li_profile_visited'], 4),
         ('linkedin_react_post',   'linkedin', 'curtidas',    array['li_post_liked'],      5),
         ('linkedin_comment_post', 'linkedin', 'comentários', array['li_post_commented'],  6)
$f$;

create function public.ob_motor_limite_sem_envio(p_janela_horas numeric)
returns numeric
language sql
immutable
set search_path = public
as $f$
  -- Limite do ramo 8 (campaign_stale): horas de envio sem enviar o tipo pendente. ÚNICO lugar do limite.
  -- Hoje: UMA janela (decisão K1 da Karime pendente). "Uma janela + 1 h" = p_janela_horas + 1.
  select p_janela_horas
$f$;

create function public.ob_motor_pendentes_por_tipo(p_campaign_id uuid)
returns table (familia text, n integer)
language sql
stable
set search_path = public
as $f$
  -- Matrículas vivas com ENVIO PENDENTE, por tipo (ob_motor_tipos_envio). Pendente = o próximo passo (next_step_id,
  -- o que o ob_tick executa) é de envio e vence:
  --   e-mail:   até ob_motor_pendente_ate (agora + 15 min; com a janela da campanha fechada, a próxima abertura + 15
  --             min, onde o ob_tick estaciona o e-mail);
  --   LinkedIn: até agora + 50 min (fora da janela da CONTA o ob_tick reagenda a cada 45 min).
  -- FORA as esperas legítimas em que o ob_tick (md5 066a986c…) segura o passo do LinkedIn:
  --   a) aceite: linkedin_message com o convite enviado e ainda não aceito (gate de aceite);
  --   b) prazo em dias (content.days), SÓ para linkedin_message/linkedin_inmail, ainda não vencido no fuso do
  --      mercado da conta, fora o 1º grau (network_distance FIRST% ou DISTANCE_1). Base do prazo: mensagem =
  --      aceite, senão envio do convite, senão criação do li_outbox; inmail = criação do li_outbox. Sem li_outbox o
  --      tick cria a linha agora, então a base é agora.
  -- O li_outbox é o que o ob_tick usa: active_li_outbox_id, senão o da matrícula.
  with lim as (
    select public.ob_motor_pendente_ate(p_campaign_id) as email,
           now() + interval '50 minutes'                as linkedin
  )
  select tp.familia, count(*)::integer
    from lim
    join ob_enrollments e on e.campaign_id = p_campaign_id
                         and e.status in ('active', 'waiting')
                         and e.next_run_at <= greatest(lim.email, lim.linkedin)
    join ob_steps st on st.id = e.next_step_id
    join public.ob_motor_tipos_envio() tp
      on tp.familia = case st.type when 'linkedin_inmail' then 'linkedin_message' else st.type end
    left join lateral (
      select lo.connection_sent_at, lo.connection_accepted_at, lo.created_at, lo.network_distance
        from li_outbox lo
       where lo.id = e.active_li_outbox_id or lo.ob_enrollment_id = e.id
       order by (lo.id = e.active_li_outbox_id) desc nulls last
       limit 1
    ) lo on tp.canal = 'linkedin'
    left join li_senders s on s.unipile_account_id = e.assigned_linkedin_account
    left join li_market_config mc on mc.market = lower(s.market)
   where e.next_run_at <= case when tp.canal = 'email' then lim.email else lim.linkedin end
     and not coalesce(
           (st.type = 'linkedin_message' and lo.connection_sent_at is not null and lo.connection_accepted_at is null)
        or (    st.type in ('linkedin_message', 'linkedin_inmail')
            and (case when st.content ->> 'days' ~ '^[0-9]+$' then (st.content ->> 'days')::integer else 0 end) > 0
            and not (   upper(coalesce(lo.network_distance, '')) like 'FIRST%'
                     or upper(coalesce(lo.network_distance, '')) = 'DISTANCE_1')
            and ((case when st.type = 'linkedin_message'
                       then coalesce(lo.connection_accepted_at, lo.connection_sent_at, lo.created_at, now())
                       else coalesce(lo.created_at, now()) end
                  at time zone coalesce(mc.business_tz, 'America/New_York'))::date
                 + (case when st.content ->> 'days' ~ '^[0-9]+$' then (st.content ->> 'days')::integer else 0 end))
                > (now() at time zone coalesce(mc.business_tz, 'America/New_York'))::date),
           false)
   group by tp.familia
$f$;

create function public.ob_motor_horas_envio_canal(p_campaign_id uuid, p_canal text, p_desde timestamptz,
                                                  p_ate timestamptz default now())
returns table (horas numeric, janela numeric)
language plpgsql
stable
set search_path = public
as $f$
-- Horas de envio de UM canal da campanha entre p_desde e p_ate (lookback de 7 dias) e a duração da janela usada:
--   e-mail:   janela da campanha (timezone, active_days, start_hour–end_hour), o que o ob_tick usa (ob_in_window);
--   LinkedIn: janela do MERCADO das contas da campanha (li_market_config, o que o ob_tick usa via ob_li_in_window;
--             seg–sex quando days_mon_fri; mercado inativo = 0 h). Contas = ob_campaign_senders ativos + as
--             fixadas nas matrículas vivas. Com mais de um mercado, o que soma mais horas. Sem conta, a janela da
--             campanha.
-- × dias UTC em que o tick do canal roda (ob_motor_dias_envio). Campanha inexistente = nenhuma linha.
declare
  v_c   record;
  v_dias integer[];
  v_ate timestamptz := coalesce(p_ate, now());
begin
  if p_canal is null or p_canal not in ('email', 'linkedin') then
    raise exception 'ob_motor_horas_envio_canal: canal desconhecido (%)', coalesce(p_canal, 'nulo')
      using errcode = '22023';
  end if;
  select c.timezone, c.active_days, c.start_hour, c.end_hour into v_c from ob_campaigns c where c.id = p_campaign_id;
  if not found then
    return;
  end if;
  v_dias := public.ob_motor_dias_envio(p_canal);
  if p_canal = 'linkedin' then
    return query
    with contas as (
      select cs.linkedin_account_id as conta
        from ob_campaign_senders cs
       where cs.campaign_id = p_campaign_id and cs.is_active and cs.linkedin_account_id is not null
      union
      select e.assigned_linkedin_account
        from ob_enrollments e
       where e.campaign_id = p_campaign_id and e.status in ('active', 'waiting')
         and e.assigned_linkedin_account is not null
    ), mercados as (
      select distinct coalesce(mc.business_tz, 'America/New_York') as tz, coalesce(mc.hour_start, 9) as hs,
             coalesce(mc.hour_end, 18) as he, coalesce(mc.days_mon_fri, true) as seg_sex,
             coalesce(mc.active, true) as ativo
        from contas k
        join li_senders s on s.unipile_account_id = k.conta
        left join li_market_config mc on mc.market = lower(s.market)
    )
    select case when m.ativo
                then public.ob_motor_horas_janela(m.tz,
                       case when m.seg_sex then array[1, 2, 3, 4, 5] else array[0, 1, 2, 3, 4, 5, 6] end,
                       m.hs, m.he, v_dias, p_desde, v_ate)
                else 0::numeric end,
           (m.he - m.hs)::numeric
      from mercados m
     order by 1 desc, 2 desc
     limit 1;
    if found then
      return;
    end if;
  end if;
  return query
  select public.ob_motor_horas_janela(v_c.timezone, v_c.active_days, v_c.start_hour, v_c.end_hour,
                                      v_dias, p_desde, v_ate),
         (v_c.end_hour - v_c.start_hour)::numeric;
end;
$f$;

create function public.ob_motor_envio_parado_voltou(p_alert_key text, p_campaign_id uuid, p_desde timestamptz)
returns boolean
language sql
stable
set search_path = public
as $f$
  -- Houve envio real, depois de p_desde, de algum TIPO que o aviso dava como parado? Os tipos saem do detalhe
  -- guardado em ob_alert_state ("… · envio parado: convites (…); e-mails (…) · …" no ramo 8, "… · envio parado:
  -- convites, e-mails · …" no ramo 14). Sem estado ou sem tipo legível: false (sem prova de solução).
  select exists (
    select 1
      from ob_alert_state s
      cross join lateral (select substring(s.detail from 'envio parado: ([^·]*)') as lista) l
      join public.ob_motor_tipos_envio() tp on l.lista ~ ('(^|; |, )' || tp.rotulo || '($|[ ;,(])')
      join ob_activities a on a.campaign_id = p_campaign_id
                          and a.event_type = any(tp.eventos)
                          and a.created_at > p_desde
     where s.alert_key = p_alert_key)
$f$;

-- -----------------------------------------------------------------------------
-- 2) Reescritas (mesma assinatura; md5 de partida conferido na guarda)
-- -----------------------------------------------------------------------------
create or replace function public.ob_motor_envios_pendentes(p_campaign_id uuid)
returns integer
language sql
stable
set search_path = public
as $f$
  -- Total de matrículas com envio pendente (todos os tipos): a soma de ob_motor_pendentes_por_tipo, a fonte única
  -- da pendência. Usada no motivo "sem envio pendente" de ob_alert_motivo.
  select coalesce(sum(p.n), 0)::integer from public.ob_motor_pendentes_por_tipo(p_campaign_id) p
$f$;

create or replace function public.ob_motor_horas_envio(p_campaign_id uuid, p_desde timestamptz,
                                                       p_ate timestamptz default now())
returns numeric
language sql
stable
set search_path = public
as $f$
  -- Horas de envio da campanha em QUALQUER canal dela (ramo 14): o maior entre os canais da sequência ativa
  -- (ob_motor_horas_envio_canal: e-mail na janela da campanha, LinkedIn na janela do mercado das contas).
  -- Aproximação da união dos canais: o maior, não a soma. Campanha inexistente = NULL.
  select max(h.horas)
    from unnest(public.ob_motor_canais_campanha(p_campaign_id)) as k(canal)
    cross join lateral public.ob_motor_horas_envio_canal(p_campaign_id, k.canal, p_desde, p_ate) h
$f$;

create or replace function public.ob_motor_dias_envio(p_canal text)
returns integer[]
language plpgsql
stable
set search_path = public
as $f$
-- Dias da semana UTC (0=dom … 6=sáb) em que o tick do canal roda, lidos do 5º campo de
-- cron.job.schedule de ob_tick_email / ob_tick_linkedin. Se alguém puser o tick para rodar no fim de
-- semana, o alerta acompanha sem mudança de código. Quando NÃO consegue ler, conta seg–sex e avisa com
-- raise warning, nunca calado - e cada causa tem a sua mensagem (lição do CLAUDE.md: falha transitória de
-- leitura ≠ configuração ausente ≠ agendamento que não entendi). Review B2: avisa também quando o fuso do
-- pg_cron (cron.timezone) não é GMT/UTC - os dias deixariam de ser UTC - e quando o agendamento restringe dia
-- do mês ou mês (no cron eles se combinam por OU com o dia da semana).
declare
  c_padrao constant integer[] := array[1, 2, 3, 4, 5];
  v_job    text;
  v_n      integer;
  v_sched  text;
  v_ativo  boolean;
  v_dias   integer[];
  v_campos text[];
  v_fuso   text;
begin
  if p_canal is null or p_canal not in ('email', 'linkedin') then
    raise exception 'ob_motor_dias_envio: canal desconhecido (%)', coalesce(p_canal, 'nulo')
      using errcode = '22023';
  end if;
  v_job := 'ob_tick_' || p_canal;
  begin
    select count(*)::integer, max(j.schedule), bool_or(j.active)
      into v_n, v_sched, v_ativo
      from cron.job j
     where j.jobname = v_job;
  exception when others then
    raise warning 'ob_motor_dias_envio(%): falha ao ler cron.job (% %); contando seg–sex', p_canal, sqlstate, sqlerrm;
    return c_padrao;
  end;
  if v_n <> 1 then
    raise warning 'ob_motor_dias_envio(%): % agendamento(s) com o nome % em cron.job; contando seg–sex', p_canal, v_n, v_job;
    return c_padrao;
  end if;
  if not coalesce(v_ativo, false) then
    -- tick desligado: o motor não envia nada; contar seg–sex faz o alerta de campanha parada abrir, que é o certo
    raise warning 'ob_motor_dias_envio(%): o agendamento % está desligado; contando seg–sex', p_canal, v_job;
    return c_padrao;
  end if;
  v_dias := public.ob_motor_dias_cron(v_sched);
  if v_dias is null then
    raise warning 'ob_motor_dias_envio(%): não entendi o agendamento % (%); contando seg–sex', p_canal, v_job, v_sched;
    return c_padrao;
  end if;
  v_campos := regexp_split_to_array(btrim(v_sched), '\s+');
  if v_campos[2] <> '*' then
    -- só os dias entram na conta; um tick com horário restrito faz as horas de envio saírem a mais (erra para avisar)
    raise warning 'ob_motor_dias_envio(%): o agendamento % restringe a hora (%); só os dias são considerados', p_canal, v_job, v_sched;
  end if;
  if v_campos[3] <> '*' or v_campos[4] <> '*' then
    raise warning 'ob_motor_dias_envio(%): o agendamento % restringe dia do mês ou mês (%); só o dia da semana é considerado', p_canal, v_job, v_sched;
  end if;
  begin
    v_fuso := current_setting('cron.timezone', true);
  exception when others then
    v_fuso := null;
  end;
  if upper(coalesce(v_fuso, '')) not in ('GMT', 'UTC', 'ETC/UTC', 'ETC/GMT', 'Z') then
    raise warning 'ob_motor_dias_envio(%): cron.timezone = % (esperado GMT/UTC); os dias do tick foram contados como UTC', p_canal, coalesce(v_fuso, 'nulo');
  end if;
  return v_dias;
end;
$f$;

comment on function public.ob_motor_tipos_envio() is
  'Tarefa 5.0 (review A1): tipos de envio dos alertas de campanha parada (passo, canal, rótulo, eventos de ob_activities).';
comment on function public.ob_motor_limite_sem_envio(numeric) is
  'Tarefa 5.0 (review K1): limite do ramo 8 em horas de envio sem enviar o tipo pendente. Hoje: uma janela.';
comment on function public.ob_motor_pendentes_por_tipo(uuid) is
  'Tarefa 5.0 (review A1/M2): matrículas vivas com envio pendente, por tipo, fora as esperas legítimas do ob_tick (066a986c…).';
comment on function public.ob_motor_horas_envio_canal(uuid, text, timestamptz, timestamptz) is
  'Tarefa 5.0 (review M2): horas de envio de um canal (e-mail: janela da campanha; LinkedIn: janela do mercado das contas) e a duração da janela.';
comment on function public.ob_motor_envio_parado_voltou(text, uuid, timestamptz) is
  'Tarefa 5.0 (review A1): houve envio, depois de p_desde, de um tipo que o aviso (ob_alert_state.detail) dava como parado?';

revoke all on function public.ob_motor_tipos_envio() from public, anon, authenticated;
revoke all on function public.ob_motor_limite_sem_envio(numeric) from public, anon, authenticated;
revoke all on function public.ob_motor_pendentes_por_tipo(uuid) from public, anon, authenticated;
revoke all on function public.ob_motor_horas_envio_canal(uuid, text, timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function public.ob_motor_envio_parado_voltou(text, uuid, timestamptz) from public, anon, authenticated;
grant execute on function public.ob_motor_tipos_envio() to service_role;
grant execute on function public.ob_motor_limite_sem_envio(numeric) to service_role;
grant execute on function public.ob_motor_pendentes_por_tipo(uuid) to service_role;
grant execute on function public.ob_motor_horas_envio_canal(uuid, text, timestamptz, timestamptz) to service_role;
grant execute on function public.ob_motor_envio_parado_voltou(text, uuid, timestamptz) to service_role;

-- -----------------------------------------------------------------------------
-- 3) ob_alert_motivo: 🟢 só com envio do tipo que estava parado
-- -----------------------------------------------------------------------------
do $motivo$
declare
  c_md5_antes  constant text := 'a69594bea67d5766d7a4d68dc4cf62d7';
  c_md5_trecho constant text := 'daa60658b33e2a8c63bbecb1c267ef8d';
  c_de constant text := $de$      elsif exists (
              select 1
                from ob_activities a
               where a.campaign_id = v_cid
                 and a.event_type in ('email_sent', 'li_invite_sent', 'li_message_sent',
                                      'li_profile_visited', 'li_post_liked', 'li_post_commented')
                 and a.created_at > p_opened_at) then
        classe := 'resolvido';
        motivo := 'A campanha voltou a enviar.';$de$;
  c_para constant text := $para$      elsif public.ob_motor_envio_parado_voltou(p_alert_key, v_cid, p_opened_at) then
        -- tarefa 5.0, review A1: 🟢 só com envio do TIPO que estava parado (lido do detalhe do aviso, "envio
        -- parado: convites …"). Envio de outro tipo não prova nada: em 06/11 o laço de convites da Talent Pool US
        -- (offer) fechou 🟢 com uma mensagem de convite antigo aceito.
        classe := 'resolvido';
        motivo := 'A campanha voltou a enviar o que estava parado.';$para$;
  v_src  text;
  v_novo text;
  v_def  text;
  v_attr text;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s acl=%s', p.prosecdef, p.provolatile, p.proconfig,
                pg_get_function_result(p.oid), p.proacl)
    into v_src, v_attr
    from pg_proc p
   where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure;
  if md5(v_src) <> c_md5_antes then
    raise exception 'ob_alert_motivo mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if md5(c_de) <> c_md5_trecho or (length(v_src) - length(replace(v_src, c_de, ''))) / length(c_de) <> 1 then
    raise exception 'ob_alert_motivo: trecho do 🟢 não confere ou não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_de, c_para);
  if md5(replace(v_novo, c_para, c_de)) <> c_md5_antes then
    raise exception 'ob_alert_motivo: prova reversa falhou: patch abortado';
  end if;
  v_def := pg_get_functiondef('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'ob_alert_motivo: corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p
       where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure) <> md5(v_novo) then
    raise exception 'ob_alert_motivo: o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s acl=%s', p.prosecdef, p.provolatile, p.proconfig,
                    pg_get_function_result(p.oid), p.proacl)
        from pg_proc p where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure) <> v_attr then
    raise exception 'ob_alert_motivo: atributos ou grants mudaram';
  end if;
end;
$motivo$;

-- -----------------------------------------------------------------------------
-- 4) ob_engine_alerts: ramos 8 e 14 (os trechos da alertas_05 trocados pelos novos)
-- -----------------------------------------------------------------------------
do $patch$
declare
  c_md5_antes constant text := '640a430e81df940e65617a08a8463735';
  c_md5_r8a   constant text := 'a57a47585c18274083d29c9b50bacaf4';
  c_md5_r14a  constant text := '527482f3dcf47d46879c2f396601cb6d';
  -- md5 das 19 peças do corpo 640a430e (split em E'\n  union all\n'); 8, 13 e 14 contêm trechos trocados
  c_pecas constant text[] := array[
    'ca6373c903a71c5217c842158a786b7a', '840910c3425e32cc01c43dfefd488414', '03f0525955f7c10e457894a2488a06df',
    'b47af131a43ea78a6847f9d4e27d3d1c', 'b64ea6bc228d565605f84b2e3345c4bb', 'bc7aeb51324927a421db8cdc732c53eb',
    '700fa68c6fd19e344fe55d1c18e9e120', 'a875cade80962cec39684276a0c52368', 'ab6705f858c6e8208f4ce8c518c1b7b5',
    '5fe98c30b816665bceedecec6fe9031d', '7a1ccc3ff5671914662d71ff4999fca3', 'abd85cec74b117b8f9a09e5527a51424',
    '35257d097feaf6cbdf4801420df99bb1', 'ab346bbed9d1f05bd7a0ed04f3d22269', '46e494549cf164ee5c4c5d3b0b95a3b6',
    '9f00c075b993b88884b713ae39da67fb', '194b6434284198d0ac0355d4d4c0617c', 'b8d9857bd26fd5dc39476f33077917b6',
    'fd262020e8bb9647c9428155b078e79f'];

  c_r8a constant text := $r8a$  -- 8) Campanha ativa sem envio por UMA JANELA INTEIRA de envio - NOTIFICA
  --    Tarefa 5.0 de prd-alertas-acionaveis (RF-16, RF-17, RF-19). Antes: >26h de relogio sem envio, o que
  --    abria todo sabado e para cadencia que so esperava um prazo ou o `end`. Agora tres portas:
  --    a) campanha 'active';
  --    b) ENVIO PENDENTE (ob_motor_envios_pendentes): matricula viva cujo PROXIMO passo (next_step_id, o que o
  --       ob_tick executa) e de envio (email ou linkedin_*) e vence ate agora + 15 min (com a janela fechada, ate
  --       a proxima abertura + 15 min), fora as esperas legitimas do LinkedIn (aceite do convite e prazo em dias
  --       do passo). Cobre o laco de reagendamento (Auto Lenders: o tick devolve o mesmo passo a cada 3-5 min e
  --       a fila nunca fica vencida), que o "fila vencida" (ramo 14) nao ve. NAO usar overdue_15m aqui
  --       (contexto-e-decisoes.md);
  --    c) relogio = greatest(ultimo envio real, desde o status 'active' em ob_campaign_status_visto, que o
  --       reconcile v2 atualiza antes do detector); abre quando as HORAS DE ENVIO desde ele
  --       (ob_motor_horas_envio: janela da campanha x dias UTC do tick dos canais dela, lookback 7 dias) somam
  --       >= uma janela inteira (end_hour - start_hour). Fim de semana, madrugada e tempo pausado nao contam.
  --    Envio real = o mesmo de ob_campaign_health.last_dispatch_at (ob_activities, nunca o dispatched do tick).
  select 'campaign_stale:' || c.id, 'error', 'Campanha sem envio',
         c.name || ' · ' || floor(h.horas)::int || 'h de janela de envio sem nenhum envio (limite: uma janela, '
           || (c.end_hour - c.start_hour) || 'h) · '
           || case when u.ultimo_envio is not null and u.ultimo_envio >= coalesce(sv.desde, '-infinity'::timestamptz)
                   then 'último envio em ' else 'ativa desde ' end
           || to_char(coalesce(greatest(u.ultimo_envio, sv.desde), c.created_at) at time zone 'UTC', 'DD/MM HH24:MI')
           || ' UTC · ' || p.pendentes || ' pessoa(s) com envio pendente', true
  from ob_campaigns c
  left join ob_campaign_status_visto sv on sv.campaign_id = c.id and sv.status = 'active'
  join lateral (select public.ob_motor_envios_pendentes(c.id) as pendentes) p on p.pendentes > 0
  cross join lateral (
    select max(a.created_at) as ultimo_envio
      from ob_activities a
     where a.campaign_id = c.id
       and a.event_type in ('li_invite_sent', 'li_message_sent', 'email_sent',
                            'li_profile_visited', 'li_post_liked', 'li_post_commented')
  ) u
  cross join lateral (
    select public.ob_motor_horas_envio(c.id, coalesce(greatest(u.ultimo_envio, sv.desde), c.created_at), now()) as horas
  ) h
  where c.status = 'active'
    and c.end_hour > c.start_hour
    and h.horas >= (c.end_hour - c.start_hour)
$r8a$;
  c_r14a constant text := $r14a$  -- =========================================================================
  -- 14) MOTOR - campanha ativa PARADA na janela (fila vencida, caps livres, 0 envio em 3 horas de envio)
  -- =========================================================================
  -- A sentinela de "parada silenciosa" do mesmo dia (Feature 4 do PRD da fila-justa). Cada porta erra para
  -- MENOS (este canal e vermelho):
  --   a) campanha 'active';
  --   b) DENTRO da janela DA CAMPANHA (ob_in_window, o mesmo predicado do ob_tick);
  --   c) fila VENCIDA (overdue_15m > 0);
  --   d) 0 ENVIO REAL ha >=3h (last_dispatch_at de ob_activities, nunca o dispatched do tick, #5);
  --   e) a fila ja envelheceu >=3h (next_run_soonest < now()-3h);
  --   f) CAPS DISPONIVEIS de verdade: alguma matricula vencida tem o SEU sender fixado com folga AGORA em
  --      ob_sender_health (LinkedIn: flag 'ok'; e-mail: ativo e left_today > 0). Sem folga, esta paceada/caida;
  --   g) tarefa 5.0 (RF-16, RF-18, RF-19): a regra so e AVALIAVEL com o motor enviando agora (horas de envio no
  --      ultimo minuto) e >= 3 HORAS DE ENVIO desde a abertura da janela de hoje; e abre com >= 3 horas de envio
  --      desde greatest(abertura de hoje, ultimo envio real, desde do status 'active' em
  --      ob_campaign_status_visto). Horas de envio = ob_motor_horas_envio (janela x dias UTC do tick). Acaba
  --      com: abrir as 10:00 quando a janela abre (Partner Network), abrir sabado/domingo nas campanhas de 7
  --      dias (o tick e 1-5 em UTC) e abrir no minuto da reativacao (TP email, 15/10).
  -- RETENCAO (RF-18): chave JA aberta nesta fonte (ob_alert_state, source 'engine'), campanha 'active', nenhum
  --   envio real depois de opened_at e a regra NAO avaliavel agora -> o ramo continua emitindo a chave. Sem
  --   isso ela "recuperava" quando a janela fechava. Quando a regra volta a ser avaliavel (3 horas de envio na
  --   janela seguinte), ela decide: segue aberta, ou fecha com o motivo de ob_alert_motivo. Unica dependencia
  --   do detector no estado, de proposito (techspec, Principais decisoes). Chave UNICA por campanha.
  union all
  select 'campaign_starved:' || ch.campaign_id,
         'error',
         'Campanha parada (fila vencida, sem envio)',
         ch.campaign_name
           || case when j.avaliavel
                   then ' · PARADA há ' || greatest(1, floor(j.horas_paradas))::int || 'h de janela de envio: '
                        || ch.overdue_15m || ' matrícula(s) vencida(s), limite disponível, 0 envios na janela'
                   else ' · fora do horário de envio: o aviso segue aberto até a próxima janela mostrar se a'
                        || ' campanha voltou a enviar' end,
         true
  from ob_campaign_health ch
  join ob_campaigns c on c.id = ch.campaign_id
  left join ob_campaign_status_visto sv on sv.campaign_id = ch.campaign_id and sv.status = 'active'
  left join ob_alert_state ast on ast.alert_key = 'campaign_starved:' || ch.campaign_id and ast.source = 'engine'
  cross join lateral (
    select a.agora > 0 and a.hoje >= 3 as avaliavel,
           case when a.agora > 0 and a.hoje >= 3
                then public.ob_motor_horas_envio(c.id, greatest(a.inicio_hoje, ch.last_dispatch_at, sv.desde), now())
                else 0 end as horas_paradas
      from (
        select w.inicio_hoje, w.agora,
               case when w.agora > 0 then public.ob_motor_horas_envio(c.id, w.inicio_hoje, now()) else 0 end as hoje
          from (
            select (((now() at time zone c.timezone)::date + make_time(c.start_hour, 0, 0)) at time zone c.timezone)
                     as inicio_hoje,
                   public.ob_motor_horas_envio(c.id, now() - interval '1 minute', now()) as agora
             -- as duas portas abaixo exigem fila vencida ou chave aberta: sem nenhuma, nem calcula as horas
             where ch.overdue_15m > 0 or ast.alert_key is not null
          ) w
      ) a
  ) j
  where ch.campaign_status = 'active'
    and (
         (    public.ob_in_window(c.timezone, c.active_days, c.start_hour, c.end_hour)
          and ch.overdue_15m > 0
          and coalesce(ch.last_dispatch_at, 'epoch'::timestamptz) < now() - interval '3 hours'
          and ch.next_run_soonest < now() - interval '3 hours'
          and j.avaliavel
          and j.horas_paradas >= 3
          and exists (
            select 1
              from ob_enrollments e
              left join ob_sender_health shl
                     on shl.channel = 'linkedin' and shl.account = e.assigned_linkedin_account
              left join email_senders es on es.id = e.assigned_email_sender_id
              left join ob_sender_health she
                     on she.channel = 'email' and she.account = es.from_email
             where e.campaign_id = ch.campaign_id
               and e.status in ('active','waiting')
               and e.next_run_at <= now() - interval '15 minutes'
               and (
                    shl.flag = 'ok'
                 or (she.active is true and coalesce(she.left_today, 0) > 0)
               )
          ))
      or (    ast.alert_key is not null
          and coalesce(ch.last_dispatch_at, 'epoch'::timestamptz) <= ast.opened_at
          and not j.avaliavel)
    )
$r14a$;

  c_r8b constant text := $r8b$  -- 8) Campanha ativa sem envio por UMA JANELA de envio, POR TIPO de envio pendente - NOTIFICA
  --    Tarefa 5.0 de prd-alertas-acionaveis (RF-16, RF-17, RF-19), com o ajuste A1 do review (06/11):
  --    a) campanha 'active';
  --    b) para cada TIPO com envio pendente (ob_motor_pendentes_por_tipo: e-mail, convite, mensagem/inmail,
  --       visita, curtida, comentario; fora as esperas legitimas do ob_tick), o relogio e o ultimo envio DAQUELE
  --       tipo (eventos de ob_motor_tipos_envio em ob_activities), com piso no desde do status 'active'
  --       (ob_campaign_status_visto, que o reconcile v2 atualiza antes do detector);
  --    c) abre quando ALGUM tipo pendente passou >= ob_motor_limite_sem_envio(janela) horas de envio sem envio
  --       proprio (ob_motor_horas_envio_canal: e-mail na janela da campanha, LinkedIn na janela do mercado da
  --       conta; x dias UTC do tick). Um envio de OUTRO tipo nao zera o relogio: era o que fechava o laco de
  --       convites como "voltou a enviar" quando saia uma mensagem (Talent Pool US (offer), 06/11 19:45).
  --    Cobre o laco de reagendamento (Auto Lenders), que o "fila vencida" (ramo 14) nao ve. NAO usar
  --    overdue_15m aqui. O detalhe lista os tipos parados ("envio parado: convites (...)"): e dele que o
  --    ob_alert_motivo tira o tipo para o 🟢 (ob_motor_envio_parado_voltou). Envio real = ob_activities.
  select 'campaign_stale:' || c.id, 'error', 'Campanha sem envio',
         c.name || ' · envio parado: ' || t.parados, true
  from ob_campaigns c
  left join ob_campaign_status_visto sv on sv.campaign_id = c.id and sv.status = 'active'
  join lateral (
    select string_agg(x.rotulo || ' (' || x.n || ' pendente(s), ' || floor(x.horas)::int
                        || 'h de janela de envio sem enviar, limite ' || trim_scale(x.limite) || 'h, '
                        || case when x.ultimo is not null and x.ultimo >= coalesce(sv.desde, '-infinity'::timestamptz)
                                then 'último em ' else 'ativa desde ' end
                        || to_char(x.relogio at time zone 'UTC', 'DD/MM HH24:MI') || ' UTC)',
                      '; ' order by x.ordem) as parados
      from (
        select tp.rotulo, tp.ordem, p.n, u.ultimo, r.relogio, h.horas,
               public.ob_motor_limite_sem_envio(h.janela) as limite
          from public.ob_motor_pendentes_por_tipo(c.id) p
          join public.ob_motor_tipos_envio() tp on tp.familia = p.familia
          cross join lateral (
            select max(a.created_at) as ultimo
              from ob_activities a
             where a.campaign_id = c.id
               and a.event_type = any (tp.eventos)
          ) u
          cross join lateral (select coalesce(greatest(u.ultimo, sv.desde), c.created_at) as relogio) r
          cross join lateral public.ob_motor_horas_envio_canal(c.id, tp.canal, r.relogio, now()) h
      ) x
     where x.horas >= x.limite
  ) t on t.parados is not null
  where c.status = 'active'
$r8b$;

  c_r14b constant text := $r14b$  -- =========================================================================
  -- 14) MOTOR - campanha ativa PARADA na janela (fila vencida, caps livres, 0 envio em 3 horas de envio)
  -- =========================================================================
  -- A sentinela de "parada silenciosa" do mesmo dia (Feature 4 do PRD da fila-justa). Cada porta erra para
  -- MENOS (este canal e vermelho):
  --   a) campanha 'active';
  --   b) DENTRO da janela DA CAMPANHA (ob_in_window, o mesmo predicado do ob_tick);
  --   c) fila VENCIDA (overdue_15m > 0);
  --   d) 0 ENVIO REAL ha >=3h (last_dispatch_at de ob_activities, nunca o dispatched do tick, #5);
  --   e) a fila ja envelheceu >=3h (next_run_soonest < now()-3h);
  --   f) CAPS DISPONIVEIS de verdade: alguma matricula vencida tem o SEU sender fixado com folga AGORA em
  --      ob_sender_health (LinkedIn: flag 'ok'; e-mail: ativo e left_today > 0). Sem folga, esta paceada/caida;
  --   g) tarefa 5.0 (RF-16, RF-18, RF-19): a regra so e AVALIAVEL com o motor enviando agora (horas de envio no
  --      ultimo minuto) e >= 3 HORAS DE ENVIO desde a abertura da janela de hoje; e abre com >= 3 horas de envio
  --      desde greatest(abertura de hoje, ultimo envio real, desde do status 'active' em
  --      ob_campaign_status_visto). Horas de envio = ob_motor_horas_envio (o maior entre os canais: e-mail na
  --      janela da campanha, LinkedIn na do mercado da conta; x dias UTC do tick).
  --   Janela da campanha com menos de 3 h: nunca fica avaliavel, entao este ramo nao abre nela (review B1).
  -- RETENCAO (RF-18): chave JA aberta nesta fonte (ob_alert_state, source 'engine'), campanha 'active', nenhum
  --   envio DO TIPO PARADO depois de opened_at (ob_motor_envio_parado_voltou, review A1: os tipos vem do detalhe,
  --   "envio parado: ...") e a regra NAO avaliavel agora -> o ramo continua emitindo a chave. Quando a regra volta
  --   a ser avaliavel (3 horas de envio na janela seguinte), ela decide: segue aberta, ou fecha com o motivo de
  --   ob_alert_motivo. Unica dependencia do detector no estado, de proposito. Chave UNICA por campanha.
  union all
  select 'campaign_starved:' || ch.campaign_id,
         'error',
         'Campanha parada (fila vencida, sem envio)',
         ch.campaign_name
           || ' · envio parado: ' || coalesce(j.parados, 'nenhum envio pendente agora')
           || case when j.avaliavel
                   then ' · PARADA há ' || greatest(1, floor(j.horas_paradas))::int || 'h de janela de envio: '
                        || ch.overdue_15m || ' matrícula(s) vencida(s), limite disponível, 0 envios na janela'
                   else ' · fora do horário de envio: o aviso segue aberto até a próxima janela mostrar se a'
                        || ' campanha voltou a enviar' end,
         true
  from ob_campaign_health ch
  join ob_campaigns c on c.id = ch.campaign_id
  left join ob_campaign_status_visto sv on sv.campaign_id = ch.campaign_id and sv.status = 'active'
  left join ob_alert_state ast on ast.alert_key = 'campaign_starved:' || ch.campaign_id and ast.source = 'engine'
  cross join lateral (
    select a.agora > 0 and a.hoje >= 3 as avaliavel,
           case when a.agora > 0 and a.hoje >= 3
                then public.ob_motor_horas_envio(c.id, greatest(a.inicio_hoje, ch.last_dispatch_at, sv.desde), now())
                else 0 end as horas_paradas,
           a.parados
      from (
        select w.inicio_hoje, w.agora,
               case when w.agora > 0 then public.ob_motor_horas_envio(c.id, w.inicio_hoje, now()) else 0 end as hoje,
               (select string_agg(tp.rotulo, ', ' order by tp.ordem)
                  from public.ob_motor_pendentes_por_tipo(c.id) p
                  join public.ob_motor_tipos_envio() tp on tp.familia = p.familia) as parados
          from (
            select (((now() at time zone c.timezone)::date + make_time(c.start_hour, 0, 0)) at time zone c.timezone)
                     as inicio_hoje,
                   public.ob_motor_horas_envio(c.id, now() - interval '1 minute', now()) as agora
             -- as duas portas abaixo exigem fila vencida ou chave aberta: sem nenhuma, nem calcula as horas
             where ch.overdue_15m > 0 or ast.alert_key is not null
          ) w
      ) a
  ) j
  where ch.campaign_status = 'active'
    and (
         (    public.ob_in_window(c.timezone, c.active_days, c.start_hour, c.end_hour)
          and ch.overdue_15m > 0
          and coalesce(ch.last_dispatch_at, 'epoch'::timestamptz) < now() - interval '3 hours'
          and ch.next_run_soonest < now() - interval '3 hours'
          and j.avaliavel
          and j.horas_paradas >= 3
          and exists (
            select 1
              from ob_enrollments e
              left join ob_sender_health shl
                     on shl.channel = 'linkedin' and shl.account = e.assigned_linkedin_account
              left join email_senders es on es.id = e.assigned_email_sender_id
              left join ob_sender_health she
                     on she.channel = 'email' and she.account = es.from_email
             where e.campaign_id = ch.campaign_id
               and e.status in ('active','waiting')
               and e.next_run_at <= now() - interval '15 minutes'
               and (
                    shl.flag = 'ok'
                 or (she.active is true and coalesce(she.left_today, 0) > 0)
               )
          ))
      or (    ast.alert_key is not null
          and not public.ob_motor_envio_parado_voltou(ast.alert_key, c.id, ast.opened_at)
          and not j.avaliavel)
    )
$r14b$;

  v_src   text;
  v_def   text;
  v_attr  text;
  v_novo  text;
  v_pecas text[];
  v_i     int;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p
   where p.oid = 'public.ob_engine_alerts()'::regprocedure;
  if md5(v_src) <> c_md5_antes then
    raise exception 'ob_engine_alerts mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if md5(c_r8a) <> c_md5_r8a or md5(c_r14a) <> c_md5_r14a then
    raise exception 'ob_engine_alerts: trechos de partida com md5 inesperado (8:% 14:%): patch abortado',
      md5(c_r8a), md5(c_r14a);
  end if;
  if (length(v_src) - length(replace(v_src, c_r8a, ''))) / length(c_r8a) <> 1
     or (length(v_src) - length(replace(v_src, c_r14a, ''))) / length(c_r14a) <> 1 then
    raise exception 'ob_engine_alerts: trecho de partida não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(replace(v_src, c_r8a, c_r8b), c_r14a, c_r14b);

  -- prova reversa e trechos novos únicos
  if (length(v_novo) - length(replace(v_novo, c_r8b, ''))) / length(c_r8b) <> 1
     or (length(v_novo) - length(replace(v_novo, c_r14b, ''))) / length(c_r14b) <> 1 then
    raise exception 'ob_engine_alerts: trecho novo repetido: patch abortado';
  end if;
  if md5(replace(replace(v_novo, c_r14b, c_r14a), c_r8b, c_r8a)) <> c_md5_antes then
    raise exception 'ob_engine_alerts: prova reversa falhou: patch abortado';
  end if;

  -- 19 ramos; as 16 peças sem trecho trocado com o md5 de antes
  v_pecas := regexp_split_to_array(v_novo, E'\n  union all\n');
  if cardinality(v_pecas) <> 19 then
    raise exception 'ob_engine_alerts: % ramos depois do patch (esperado 19): patch abortado', cardinality(v_pecas);
  end if;
  for v_i in 1..19 loop
    if v_i not in (8, 13, 14) and md5(v_pecas[v_i]) <> c_pecas[v_i] then
      raise exception 'ob_engine_alerts: ramo % mudou (md5 % <> %): patch abortado', v_i, md5(v_pecas[v_i]), c_pecas[v_i];
    end if;
  end loop;

  v_def := pg_get_functiondef('public.ob_engine_alerts()'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'ob_engine_alerts: corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);

  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure) <> md5(v_novo) then
    raise exception 'ob_engine_alerts: o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure) <> v_attr then
    raise exception 'ob_engine_alerts: atributos ou grants mudaram';
  end if;
end;
$patch$;
