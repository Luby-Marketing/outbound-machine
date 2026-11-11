-- =============================================================================
-- alertas_05_calendario_campanha_parada  |  tarefa 5.0 de prd-alertas-acionaveis (RF-16 a RF-20)
--
-- Calendário de envio e regras de campanha parada. Projeto nearsmart (pbvjsixlqnuzcnqahbxu).
--
-- O QUE ESTA MIGRAÇÃO FAZ
--   1) Funções novas do calendário (só leitura, grant só service_role):
--        ob_motor_dias_cron(schedule)      parser do 5º campo de um agendamento cron (imutável; NULL = não entendi)
--        ob_motor_dias_envio(canal)        dias da semana UTC (0=dom … 6=sáb) em que ob_tick_<canal> roda,
--                                          lidos de cron.job; se não conseguir ler: seg–sex + raise warning
--        ob_motor_canais_campanha(id)      canais da sequência ativa (email / linkedin); vazio = os dois
--        ob_motor_horas_janela(...)        a conta pura: horas na interseção da janela local da campanha com
--                                          os dias UTC do tick, entre desde e até, lookback máximo de 7 dias
--        ob_motor_horas_envio(id, desde, até)  a mesma conta para uma campanha (janela + canais + cron)
--        ob_motor_pendente_ate(id)         até quando um vencimento conta como "envio pendente": agora + 15 min
--                                          com a janela aberta; com ela fechada, a próxima abertura + 15 min
--                                          (é onde o ob_tick estaciona o e-mail fora da janela)
--        ob_motor_envios_pendentes(id)     matrículas vivas com envio pendente: passo de envio vencendo até o
--                                          limite acima, fora as esperas de aceite e de prazo do LinkedIn
--   2) Patch âncora-aborta de ob_alert_motivo: "sem envio pendente" passa a usar ob_motor_envios_pendentes,
--      a mesma pendência do ramo 8.
--   3) Patch âncora-aborta de ob_engine_alerts: ramos 5 (sender_stuck), 8 (campaign_stale) e 14
--      (campaign_starved) reescritos. Os outros 16 ramos ficam byte a byte iguais, provado por:
--        - md5 do corpo vivo conferido antes (e3d4dba6…);
--        - md5 de cada trecho substituído conferido antes de trocar;
--        - prova reversa: trocar os trechos novos pelos antigos devolve o md5 de antes;
--        - md5 das 15 peças do `union all` que não tocam nenhum trecho, iguais antes e depois.
--      Os atributos da função (security definer, volatile, search_path, dono, grants) são conferidos antes
--      e depois. Mesmo tipo de retorno, então `create or replace` sem DROP.
--
-- ROLLBACK: reaplicar o corpo antigo pelo mesmo caminho (md5 e3d4dba6…, espelho em
--   motor/ob_engine_alerts_campanha_parada.sql até a 5.0) e o ob_alert_motivo e8b32cf4…. As funções
--   ob_motor_* podem ficar: nada mais as chama.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) Calendário
-- -----------------------------------------------------------------------------
create function public.ob_motor_dias_cron(p_schedule text)
returns integer[]
language plpgsql
immutable
set search_path = public
as $f$
-- Dias da semana (0=dom … 6=sáb; 7 vira 0) do 5º campo de um agendamento cron de 5 campos.
-- Aceita '*', 'a', 'a-b', listas com vírgula e passo '/n'. Qualquer outra coisa (nomes MON-FRI,
-- agendamento em segundos, @daily, campo vazio) devolve NULL: quem chama decide o que fazer.
declare
  v_campos text[];
  v_parte  text;
  v_m      text[];
  v_ini    integer;
  v_fim    integer;
  v_passo  integer;
  v_d      integer;
  v_dias   integer[] := '{}';
begin
  if p_schedule is null or btrim(p_schedule) = '' then
    return null;
  end if;
  v_campos := regexp_split_to_array(btrim(p_schedule), '\s+');
  if cardinality(v_campos) <> 5 then
    return null;
  end if;
  foreach v_parte in array string_to_array(v_campos[5], ',') loop
    v_m := regexp_match(v_parte, '^(\*|([0-7])(?:-([0-7]))?)(?:/([1-9][0-9]?))?$');
    if v_m is null then
      return null;
    end if;
    if v_m[1] = '*' then
      v_ini := 0;
      v_fim := 6;
    else
      v_ini := v_m[2]::integer;
      v_fim := coalesce(v_m[3]::integer, case when v_m[4] is not null then 7 else v_ini end);
    end if;
    if v_ini > v_fim then
      return null;
    end if;
    v_passo := coalesce(v_m[4]::integer, 1);
    v_d := v_ini;
    while v_d <= v_fim loop
      v_dias := array_append(v_dias, v_d % 7);
      v_d := v_d + v_passo;
    end loop;
  end loop;
  return (select array_agg(distinct x order by x) from unnest(v_dias) as x);
end;
$f$;

create function public.ob_motor_dias_envio(p_canal text)
returns integer[]
language plpgsql
stable
set search_path = public
as $f$
-- Dias da semana UTC (0=dom … 6=sáb) em que o tick do canal roda, lidos do 5º campo de
-- cron.job.schedule de ob_tick_email / ob_tick_linkedin. Se alguém puser o tick para rodar no fim de
-- semana, o alerta acompanha sem mudança de código. Quando NÃO consegue ler, conta seg–sex e avisa com
-- raise warning, nunca calado - e cada causa tem a sua mensagem (lição do CLAUDE.md: falha transitória de
-- leitura ≠ configuração ausente ≠ agendamento que não entendi).
declare
  c_padrao constant integer[] := array[1, 2, 3, 4, 5];
  v_job    text;
  v_n      integer;
  v_sched  text;
  v_ativo  boolean;
  v_dias   integer[];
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
  if split_part(regexp_replace(btrim(v_sched), '\s+', ' ', 'g'), ' ', 2) <> '*' then
    -- só os dias entram na conta; um tick com horário restrito faz as horas de envio saírem a mais (erra para avisar)
    raise warning 'ob_motor_dias_envio(%): o agendamento % restringe a hora (%); só os dias são considerados', p_canal, v_job, v_sched;
  end if;
  return v_dias;
end;
$f$;

create function public.ob_motor_canais_campanha(p_campaign_id uuid)
returns text[]
language sql
stable
set search_path = public
as $f$
  -- canais da(s) sequência(s) ativa(s) da campanha; sem passo de envio conhecido, os dois (erra para contar mais horas)
  select coalesce(
           (select array_agg(x.canal order by x.canal)
              from (select distinct case when st.type = 'email' then 'email' else 'linkedin' end as canal
                      from ob_sequences sq
                      join ob_steps st on st.sequence_id = sq.id
                     where sq.campaign_id = p_campaign_id
                       and sq.is_active
                       and coalesce(st.is_active, true)
                       and (st.type = 'email' or st.type like 'linkedin\_%')) x),
           array['email', 'linkedin']);
$f$;

create function public.ob_motor_horas_janela(p_timezone text, p_active_days integer[], p_start_hour integer,
                                             p_end_hour integer, p_dias_tick integer[],
                                             p_desde timestamptz, p_ate timestamptz)
returns numeric
language sql
stable
set search_path = public
as $f$
  -- Horas entre p_desde e p_ate (lookback máximo de 7 dias) em que, AO MESMO TEMPO:
  --   a) a hora local da campanha está na janela: dia local em p_active_days (0=dom) e start_hour <= hora < end_hour
  --      (o mesmo predicado de ob_in_window), com o fuso e o horário de verão do próprio p_timezone;
  --   b) o dia UTC está em p_dias_tick (os ticks rodam em UTC: domingo 19h–22h em Nova York é segunda em UTC).
  -- Interseção de intervalos por dia (no máximo 9 janelas × 9 dias UTC), não fatias de 15 min.
  with lim as (
    select greatest(p_desde, p_ate - interval '7 days') as ini, p_ate as fim
  ), jan as (
    select ((g.d::date + make_time(p_start_hour, 0, 0)) at time zone p_timezone) as ini,
           ((g.d::date + make_time(p_end_hour, 0, 0))   at time zone p_timezone) as fim
      from lim,
           generate_series(((lim.ini at time zone p_timezone)::date - 1)::timestamp,
                           ((lim.fim at time zone p_timezone)::date)::timestamp,
                           interval '1 day') as g(d)
     where extract(dow from g.d)::integer = any(p_active_days)
  ), tick as (
    select (g.d at time zone 'UTC') as ini,
           ((g.d + interval '1 day') at time zone 'UTC') as fim
      from lim,
           generate_series(((lim.ini at time zone 'UTC')::date)::timestamp,
                           ((lim.fim at time zone 'UTC')::date)::timestamp,
                           interval '1 day') as g(d)
     where extract(dow from g.d)::integer = any(p_dias_tick)
  )
  select coalesce(round(sum(extract(epoch from (least(j.fim, t.fim, l.fim) - greatest(j.ini, t.ini, l.ini))))
                        / 3600.0, 4), 0)
    from lim l, jan j, tick t
   where p_start_hour < p_end_hour
     and least(j.fim, t.fim, l.fim) > greatest(j.ini, t.ini, l.ini);
$f$;

create function public.ob_motor_horas_envio(p_campaign_id uuid, p_desde timestamptz,
                                            p_ate timestamptz default now())
returns numeric
language plpgsql
stable
set search_path = public
as $f$
-- Horas de envio da campanha entre p_desde e p_ate: janela da campanha (timezone, active_days,
-- start_hour–end_hour) ∩ dias UTC em que o tick de algum canal dela roda. Lookback máximo de 7 dias;
-- p_desde nulo = 7 dias. Campanha inexistente = NULL.
declare
  v_c     record;
  v_dias  integer[] := '{}';
  v_canal text;
begin
  select c.timezone, c.active_days, c.start_hour, c.end_hour
    into v_c
    from ob_campaigns c
   where c.id = p_campaign_id;
  if not found then
    return null;
  end if;
  foreach v_canal in array public.ob_motor_canais_campanha(p_campaign_id) loop
    v_dias := v_dias || public.ob_motor_dias_envio(v_canal);
  end loop;
  return public.ob_motor_horas_janela(v_c.timezone, v_c.active_days, v_c.start_hour, v_c.end_hour,
                                      v_dias, p_desde, coalesce(p_ate, now()));
end;
$f$;

create function public.ob_motor_pendente_ate(p_campaign_id uuid)
returns timestamptz
language sql
stable
set search_path = public
as $f$
  -- Até quando um vencimento (ob_enrollments.next_run_at) conta como "envio pendente" para o alerta de
  -- campanha parada. Janela aberta: agora + 15 min. Janela fechada: a próxima abertura + 15 min - o ob_tick
  -- estaciona o e-mail fora da janela em ob_next_sending_day(0, …), e sem isso o alerta fecharia toda noite
  -- ("sem envio pendente") e reabriria de manhã. Sem dia ativo, agora + 15 min (ob_next_sending_day não
  -- termina com active_days vazio).
  select case when coalesce(cardinality(c.active_days), 0) = 0
                or public.ob_in_window(c.timezone, c.active_days, c.start_hour, c.end_hour)
              then now()
              else public.ob_next_sending_day(0, c.active_days, c.start_hour, c.timezone) end
         + interval '15 minutes'
    from ob_campaigns c
   where c.id = p_campaign_id;
$f$;

create function public.ob_motor_envios_pendentes(p_campaign_id uuid)
returns integer
language sql
stable
set search_path = public
as $f$
  -- Quantas matrículas vivas da campanha têm um ENVIO PENDENTE: o próximo passo (next_step_id, o que o ob_tick
  -- executa) é de envio (email ou linkedin_*) e vence até ob_motor_pendente_ate, FORA as duas esperas legítimas
  -- em que o ob_tick segura o passo do LinkedIn e reagenda (+2 h / +6 h) - nelas não há envio que deveria ter
  -- saído (RF-17):
  --   a) aceite: mensagem com o convite enviado e ainda não aceito (o "gate de aceite" do ob_tick);
  --   b) prazo em dias do passo (content.days, "D+1 / wait_days no fuso do mercado do sender"), ainda não
  --      vencido, fora o 1º grau (que o ob_tick não segura).
  -- O li_outbox é o mesmo que o ob_tick usa: active_li_outbox_id, senão o da matrícula. Fonte única do ramo 8
  -- (campaign_stale) e do motivo "sem envio pendente" de ob_alert_motivo.
  select count(*)::integer
    from ob_campaigns c
    join ob_enrollments e on e.campaign_id = c.id
                         and e.status in ('active', 'waiting')
                         and e.next_run_at <= public.ob_motor_pendente_ate(p_campaign_id)
    join ob_steps st on st.id = e.next_step_id
                    and (st.type = 'email' or st.type like 'linkedin\_%')
    left join lateral (
      select lo.connection_sent_at, lo.connection_accepted_at, lo.created_at, lo.network_distance
        from li_outbox lo
       where lo.id = e.active_li_outbox_id or lo.ob_enrollment_id = e.id
       order by (lo.id = e.active_li_outbox_id) desc nulls last
       limit 1
    ) lo on st.type like 'linkedin\_%'
    left join li_senders s on s.unipile_account_id = e.assigned_linkedin_account
    left join li_market_config mc on mc.market = lower(s.market)
   where c.id = p_campaign_id
     and not coalesce(
           (st.type = 'linkedin_message' and lo.connection_sent_at is not null and lo.connection_accepted_at is null)
        or (    (case when st.content ->> 'days' ~ '^[0-9]+$' then (st.content ->> 'days')::integer else 0 end) > 0
            and upper(coalesce(lo.network_distance, '')) not like 'FIRST%'
            and ((case when st.type = 'linkedin_message'
                       then coalesce(lo.connection_accepted_at, lo.connection_sent_at, lo.created_at)
                       else lo.created_at end
                  at time zone coalesce(mc.business_tz, 'America/New_York'))::date
                 + (case when st.content ->> 'days' ~ '^[0-9]+$' then (st.content ->> 'days')::integer else 0 end))
                > (now() at time zone coalesce(mc.business_tz, 'America/New_York'))::date),
           false);
$f$;

comment on function public.ob_motor_dias_cron(text) is
  'Tarefa 5.0 de prd-alertas-acionaveis: dias da semana (0=dom) do 5º campo de um agendamento cron; NULL se não entender.';
comment on function public.ob_motor_dias_envio(text) is
  'Tarefa 5.0 de prd-alertas-acionaveis: dias UTC (0=dom) em que ob_tick_<canal> roda, lidos de cron.job. Se não conseguir ler, seg–sex + raise warning.';
comment on function public.ob_motor_canais_campanha(uuid) is
  'Tarefa 5.0 de prd-alertas-acionaveis: canais (email/linkedin) da sequência ativa; sem passo de envio, os dois.';
comment on function public.ob_motor_horas_janela(text, integer[], integer, integer, integer[], timestamptz, timestamptz) is
  'Tarefa 5.0 de prd-alertas-acionaveis: horas na interseção da janela local com os dias UTC do tick, lookback de 7 dias.';
comment on function public.ob_motor_horas_envio(uuid, timestamptz, timestamptz) is
  'Tarefa 5.0 de prd-alertas-acionaveis: horas de envio da campanha (janela × dias do tick dos canais dela), lookback de 7 dias.';
comment on function public.ob_motor_pendente_ate(uuid) is
  'Tarefa 5.0 de prd-alertas-acionaveis: limite de vencimento de "envio pendente" (agora ou próxima abertura da janela, + 15 min).';
comment on function public.ob_motor_envios_pendentes(uuid) is
  'Tarefa 5.0 de prd-alertas-acionaveis: matrículas vivas com envio pendente (passo de envio vencendo, fora as esperas de aceite e de prazo do LinkedIn).';

revoke all on function public.ob_motor_dias_cron(text) from public, anon, authenticated;
revoke all on function public.ob_motor_dias_envio(text) from public, anon, authenticated;
revoke all on function public.ob_motor_canais_campanha(uuid) from public, anon, authenticated;
revoke all on function public.ob_motor_horas_janela(text, integer[], integer, integer, integer[], timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function public.ob_motor_horas_envio(uuid, timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function public.ob_motor_pendente_ate(uuid) from public, anon, authenticated;
revoke all on function public.ob_motor_envios_pendentes(uuid) from public, anon, authenticated;
grant execute on function public.ob_motor_dias_cron(text) to service_role;
grant execute on function public.ob_motor_dias_envio(text) to service_role;
grant execute on function public.ob_motor_canais_campanha(uuid) to service_role;
grant execute on function public.ob_motor_horas_janela(text, integer[], integer, integer, integer[], timestamptz, timestamptz) to service_role;
grant execute on function public.ob_motor_horas_envio(uuid, timestamptz, timestamptz) to service_role;
grant execute on function public.ob_motor_pendente_ate(uuid) to service_role;
grant execute on function public.ob_motor_envios_pendentes(uuid) to service_role;

-- -----------------------------------------------------------------------------
-- 2) ob_alert_motivo: "sem envio pendente" com a mesma pendência do ramo 8
-- -----------------------------------------------------------------------------
do $motivo$
declare
  c_md5_antes constant text := 'e8b32cf47efdad1c90394c48806daf76';
  c_de constant text := $de$        elsif not exists (
                select 1
                  from ob_enrollments e
                  join ob_steps s on s.id = e.next_step_id
                 where e.campaign_id = v_cid
                   and e.status in ('active', 'waiting')
                   and (s.type = 'email' or s.type like 'linkedin\_%')) then
          classe := 'encerrado';
          motivo := 'Sem envio pendente: quem segue na campanha só aguarda um prazo ou o fim da cadência.';$de$;
  c_para constant text := $para$        elsif public.ob_motor_envios_pendentes(v_cid) = 0 then
          -- tarefa 5.0: a mesma pendência do ramo 8 (passo de envio vencendo até agora + 15 min, ou até a
          -- próxima abertura da janela, fora as esperas de aceite e de prazo do LinkedIn)
          classe := 'encerrado';
          motivo := 'Sem envio pendente: quem segue na campanha só aguarda um prazo, um aceite ou o fim da cadência.';$para$;
  v_src  text;
  v_novo text;
  v_def  text;
  v_attr text;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s', p.prosecdef, p.provolatile, p.proconfig,
                pg_get_function_result(p.oid))
    into v_src, v_attr
    from pg_proc p
   where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure;
  if md5(v_src) <> c_md5_antes then
    raise exception 'ob_alert_motivo mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if (length(v_src) - length(replace(v_src, c_de, ''))) / length(c_de) <> 1 then
    raise exception 'ob_alert_motivo: âncora "sem envio pendente" não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_de, c_para);
  if md5(replace(v_novo, c_para, c_de)) <> c_md5_antes then
    raise exception 'ob_alert_motivo: prova reversa falhou: patch abortado';
  end if;
  v_def := pg_get_functiondef('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure);
  if strpos(v_def, v_src) = 0 then
    raise exception 'ob_alert_motivo: corpo não encontrado na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p
       where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure) <> md5(v_novo) then
    raise exception 'ob_alert_motivo: o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s', p.prosecdef, p.provolatile, p.proconfig,
                    pg_get_function_result(p.oid))
        from pg_proc p where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure) <> v_attr then
    raise exception 'ob_alert_motivo: atributos mudaram';
  end if;
end;
$motivo$;

-- -----------------------------------------------------------------------------
-- 3) ob_engine_alerts: ramos 5, 8 e 14
-- -----------------------------------------------------------------------------
do $patch$
declare
  c_md5_antes constant text := 'e3d4dba64da9901519fe4bf9e8af90ee';
  c_md5_r5    constant text := '7d930783bb78e38f53053acb45ef4e25';
  c_md5_r8    constant text := 'cfd3fd009c53e4edac835a3deaf9b203';
  c_md5_r14   constant text := 'd0444eb412b1fbca91b89180e3b6b84c';
  c_sep       constant text := '  -- ' || repeat('=', 73) || E'\n';
  -- md5 das 19 peças de antes (split em E'\n  union all\n'); 5, 8, 13 e 14 contêm trechos trocados
  c_pecas     constant text[] := array[
    'ca6373c903a71c5217c842158a786b7a', '840910c3425e32cc01c43dfefd488414', '03f0525955f7c10e457894a2488a06df',
    'b47af131a43ea78a6847f9d4e27d3d1c', 'cef5e838c79d00f13e0e25a99af09064', 'bc7aeb51324927a421db8cdc732c53eb',
    '700fa68c6fd19e344fe55d1c18e9e120', '448f3c715788df6a8767353b052eb643', 'ab6705f858c6e8208f4ce8c518c1b7b5',
    '5fe98c30b816665bceedecec6fe9031d', '7a1ccc3ff5671914662d71ff4999fca3', 'abd85cec74b117b8f9a09e5527a51424',
    '081b79702f834c5c8a064d059c6dd119', '5d1348ee6e268d498ab9e771a329f7cf', '46e494549cf164ee5c4c5d3b0b95a3b6',
    '9f00c075b993b88884b713ae39da67fb', '194b6434284198d0ac0355d4d4c0617c', 'b8d9857bd26fd5dc39476f33077917b6',
    'fd262020e8bb9647c9428155b078e79f'];

  c_r5_novo constant text := $r5$  -- 5) Remetente inativo com fila de campanha ATIVA - NOTIFICA
  --    Tarefa 5.0 de prd-alertas-acionaveis (RF-20). Antes lia ob_sender_health.inactive_with_queue, que conta
  --    matricula viva de QUALQUER campanha: as 1.335 do Daniel (05/11) eram todas de campanha pausada. Agora so
  --    conta matricula viva (active/waiting) de campanha 'active', e o detalhe nomeia ate 3 campanhas. Le
  --    li_senders/email_senders direto, com a mesma regra de "inativo" da view (LinkedIn `not active`, e-mail
  --    `status <> 'active'`) e sem o ob_li_budget por conta que a view calcula. Chave igual a de antes.
  select 'sender_stuck:' || q.channel || ':' || coalesce(q.account, '?'), 'warn', 'Remetente inativo com fila',
         q.channel || ' · ' || coalesce(q.sender, '?') || ' · ' || q.pessoas
           || ' pessoa(s) parada(s) em campanha ativa: ' || q.campanhas, true
  from (
    select k.channel, k.account, max(k.sender) as sender, sum(k.n)::int as pessoas,
           string_agg(k.name, ', ' order by k.n desc, k.name) filter (where k.ord <= 3)
             || case when count(*) > 3 then ' e mais ' || (count(*) - 3) || ' campanha(s)' else '' end
             as campanhas
      from (
        select f.channel, f.account, max(f.sender) as sender, cp.name, count(*)::int as n,
               row_number() over (partition by f.channel, f.account order by count(*) desc, cp.name) as ord
          from (
                select 'linkedin'::text as channel, s.unipile_account_id as account,
                       s.display_name as sender, e.campaign_id
                  from li_senders s
                  join ob_enrollments e on e.assigned_linkedin_account = s.unipile_account_id
                 where not s.active
                   and e.status in ('active', 'waiting')
                union all
                select 'email'::text, es.from_email, es.display_name, e.campaign_id
                  from email_senders es
                  join ob_enrollments e on e.assigned_email_sender_id = es.id
                 where es.status <> 'active'
                   and e.status in ('active', 'waiting')
               ) f
          join ob_campaigns cp on cp.id = f.campaign_id and cp.status = 'active'
         group by f.channel, f.account, cp.id, cp.name
      ) k
     group by k.channel, k.account
  ) q
$r5$;

  c_r8_novo constant text := $r8$  -- 8) Campanha ativa sem envio por UMA JANELA INTEIRA de envio - NOTIFICA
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
$r8$;

  c_r14_novo constant text := $r14$  -- =========================================================================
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
$r14$;

  v_src   text;
  v_def   text;
  v_attr  text;
  v_acl   text;
  v_a5 int; v_b5 int; v_a8 int; v_b8 int; v_m14 int; v_m15 int; v_a14 int; v_b14 int;
  v_r5 text; v_r8 text; v_r14 text;
  v_novo  text;
  v_pecas text[];
  v_i     int;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole),
         coalesce(p.proacl::text, '')
    into v_src, v_attr, v_acl
    from pg_proc p
   where p.oid = 'public.ob_engine_alerts()'::regprocedure;
  if md5(v_src) <> c_md5_antes then
    raise exception 'ob_engine_alerts mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;

  -- âncoras: cada trecho é recortado por posição e conferido por md5 antes de trocar
  v_a5  := strpos(v_src, E'  -- 5) Sender inativo com fila - NOTIFICA\n');
  v_b5  := strpos(v_src, E'  union all\n  -- 6) Webhook inbound e-mail mudo');
  v_a8  := strpos(v_src, E'  -- 8) Campanha ativa sem dispatch ha >26h - NOTIFICA\n');
  v_b8  := strpos(v_src, E'  union all\n  -- 9) Resend');
  v_m14 := strpos(v_src, '-- 14) MOTOR');
  v_m15 := strpos(v_src, '-- 15) ENGAJAMENTO DE CAMPANHA');
  v_a14 := v_m14 - 2 - length(c_sep);
  v_b14 := v_m15 - 2 - length(c_sep) - 1;
  if least(v_a5, v_b5, v_a8, v_b8, v_m14, v_m15) = 0 then
    raise exception 'ob_engine_alerts: âncora não encontrada (5:%/% 8:%/% 14:% 15:%): patch abortado',
      v_a5, v_b5, v_a8, v_b8, v_m14, v_m15;
  end if;
  if substr(v_src, v_a14, length(c_sep)) <> c_sep or substr(v_src, v_m15 - 2 - length(c_sep), length(c_sep)) <> c_sep
     or substr(v_src, v_b14, 1) <> E'\n' then
    raise exception 'ob_engine_alerts: separador dos ramos 14/15 fora do lugar: patch abortado';
  end if;
  v_r5  := substr(v_src, v_a5,  v_b5  - v_a5);
  v_r8  := substr(v_src, v_a8,  v_b8  - v_a8);
  v_r14 := substr(v_src, v_a14, v_b14 - v_a14);
  if md5(v_r5) <> c_md5_r5 or md5(v_r8) <> c_md5_r8 or md5(v_r14) <> c_md5_r14 then
    raise exception 'ob_engine_alerts: trecho de antes com md5 inesperado (5:% 8:% 14:%): patch abortado',
      md5(v_r5), md5(v_r8), md5(v_r14);
  end if;
  if v_a5 >= v_b5 or v_b5 >= v_a8 or v_a8 >= v_b8 or v_b8 >= v_a14 or v_a14 >= v_b14 then
    raise exception 'ob_engine_alerts: trechos fora de ordem: patch abortado';
  end if;

  v_novo := substr(v_src, 1, v_a5 - 1) || c_r5_novo
         || substr(v_src, v_b5, v_a8 - v_b5) || c_r8_novo
         || substr(v_src, v_b8, v_a14 - v_b8) || c_r14_novo
         || substr(v_src, v_b14);

  -- prova reversa: os trechos novos aparecem 1 vez cada e, trocados pelos antigos, devolvem o md5 de antes
  if (length(v_novo) - length(replace(v_novo, c_r5_novo, ''))) / length(c_r5_novo) <> 1
     or (length(v_novo) - length(replace(v_novo, c_r8_novo, ''))) / length(c_r8_novo) <> 1
     or (length(v_novo) - length(replace(v_novo, c_r14_novo, ''))) / length(c_r14_novo) <> 1 then
    raise exception 'ob_engine_alerts: trecho novo repetido: patch abortado';
  end if;
  if md5(replace(replace(replace(v_novo, c_r14_novo, v_r14), c_r8_novo, v_r8), c_r5_novo, v_r5)) <> c_md5_antes then
    raise exception 'ob_engine_alerts: prova reversa falhou: patch abortado';
  end if;

  -- 19 ramos; as 15 peças sem trecho trocado com o md5 de antes
  v_pecas := regexp_split_to_array(v_novo, E'\n  union all\n');
  if cardinality(v_pecas) <> 19 then
    raise exception 'ob_engine_alerts: % ramos depois do patch (esperado 19): patch abortado', cardinality(v_pecas);
  end if;
  for v_i in 1..19 loop
    if v_i not in (5, 8, 13, 14) and md5(v_pecas[v_i]) <> c_pecas[v_i] then
      raise exception 'ob_engine_alerts: ramo % mudou (md5 % <> %): patch abortado', v_i, md5(v_pecas[v_i]), c_pecas[v_i];
    end if;
  end loop;
  -- peça 13 (eng_stale) até o cabeçalho do 14 e peça 14 depois do fim do 14: iguais às de antes
  if left(v_pecas[13], strpos(v_pecas[13], c_sep || '  -- 14) MOTOR') - 1)
       <> left(split_part(v_src, E'\n  union all\n', 13), strpos(split_part(v_src, E'\n  union all\n', 13), c_sep || '  -- 14) MOTOR') - 1)
     or substr(v_novo, strpos(v_novo, c_r14_novo) + length(c_r14_novo)) <> substr(v_src, v_b14) then
    raise exception 'ob_engine_alerts: vizinhança do ramo 14 mudou: patch abortado';
  end if;

  v_def := pg_get_functiondef('public.ob_engine_alerts()'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'ob_engine_alerts: corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);

  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure) <> md5(v_novo) then
    raise exception 'ob_engine_alerts: o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole) || '|' || coalesce(p.proacl::text, '')
        from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure) <> v_attr || '|' || v_acl then
    raise exception 'ob_engine_alerts: atributos ou grants mudaram';
  end if;
end;
$patch$;
