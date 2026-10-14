-- Cold call (tarefa 4.0): tratamento do review (04_task_review.md). Nada muda na regua nem no contrato
-- das RPCs; muda como o enriquecimento se protege.
--
-- * M2 - ob_cold_call_enrich_start(p_dry_run): abre a execucao em ob_cold_call_enrich_runs
--   ('em_andamento') e recusa uma segunda execucao REAL enquanto a primeira estiver aberta ha menos
--   de 5 minutos (trava por pg_advisory_xact_lock na propria chamada). Devolve tambem os creditos
--   (pior caso) ja usados hoje em execucoes reais, base do teto diario aplicado pela edge.
--   ob_cold_call_enrich_log_run(p) passa a fechar a execucao quando recebe o id.
-- * M3 - alerta de 48 h com janela: so pendentes entre 48 h e 7 dias. Execucao aberta ha mais de
--   10 minutos (a edge morreu) conta como erro no alerta de "duas execucoes com erro".
-- * M4 - ob_cold_call_phone_apply: a marca de nao-ligar do Apollo vem ANTES do tipo do numero na
--   escolha (um direto limpo ganha de um celular na lista) e fica gravada em
--   ob_cold_call_phone_enrich.phone_dnc. A tentativa "em voo" (marcada antes de chamar o Apollo) e a
--   que a fecha contam como uma tentativa so.
-- * m6 - ob_cold_call_enrich_candidates: duplicidade tambem pelo LinkedIn normalizado.
-- * m8 - comentario de ob_engine_alerts() cita o ramo 19.
--
-- Corpos de partida: candidatos = 010, com o statement_timeout da 012 repetido no cabecalho (um
-- create or replace sem a clausula SET apagaria o tempo limite); phone_apply = 013; log_run e
-- alerts = 014.
--
-- Rollback: reaplicar os blocos das funcoes de 010 (+012), 013 e 014;
--   drop function public.ob_cold_call_enrich_start(boolean);
--   alter table public.ob_cold_call_phone_enrich drop column phone_dnc;

alter table public.ob_cold_call_phone_enrich add column phone_dnc boolean;

comment on column public.ob_cold_call_phone_enrich.phone_dnc is
  'Marca do Apollo no numero escolhido: true = esta na lista de nao-ligar (dnc_status_cd = found). Nulo = sem numero ou nao informado.';

create or replace function public.ob_cold_call_enrich_candidates(
  p_limit      integer default 50,
  p_retry_days integer default 90
)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
set statement_timeout to '60s'
as $function$
declare
  -- provedor gratuito: o dominio do e-mail nao identifica a empresa (mesma lista de ob_enrich_candidates)
  c_free constant text[] := array['gmail.com','googlemail.com','hotmail.com','outlook.com','live.com',
                                  'yahoo.com','yahoo.com.br','icloud.com','me.com','aol.com','proton.me',
                                  'protonmail.com','uol.com.br','bol.com.br','terra.com.br','msn.com'];
  v_limit  integer := greatest(coalesce(p_limit, 50), 0);
  v_retry  integer := greatest(coalesce(p_retry_days, 90), 0);
  -- erro (contrato do Apollo ou gravacao) volta antes do prazo normal, mas nunca no dia seguinte:
  -- se o Apollo cobrou o casamento e a gravacao falhou, repetir todo dia gastaria todo dia.
  v_retry_erro integer := least(greatest(coalesce(p_retry_days, 90), 0), 7);
  v_out    jsonb;
begin
  with q as (
    select q.pk, q.lead_id, q.people_id, q.faixa, q.pts_30d, q.last_signal_at, q.phone,
           ob_norm_email(l.email) as n_email,
           ob_norm_linkedin(l.linkedin_url) as n_li,
           nullif(btrim(l.first_name), '') as first_name,
           nullif(btrim(l.last_name), '') as last_name,
           nullif(btrim(l.linkedin_url), '') as linkedin_url,
           nullif(btrim(l.company), '') as company,
           coalesce(ob_norm_domain(l.variables->>'domain'),
                    case when ob_norm_email(l.email) is not null
                          and split_part(ob_norm_email(l.email), '@', 2) <> all (c_free)
                         then nullif(split_part(ob_norm_email(l.email), '@', 2), '') end) as n_domain
      from ob_cold_call_queue q
      join ob_leads l on l.id = q.lead_id
  ),
  sem_tel as materialized (
    select * from q where q.phone is null
  ),
  ult as (
    -- tentativa mais recente da pessoa: casa por pk, pelo lead e por qualquer lead do mesmo
    -- people_id (o pk troca quando o enriquecimento cria a pessoa, e o lead representativo da
    -- fila pode ser outro lead da mesma pessoa)
    select s.pk, c.status, c.attempted_at
      from sem_tel s
      cross join lateral (
        select c.status, c.attempted_at
          from ob_cold_call_phone_enrich c
         where c.pk = s.pk
            or c.lead_id = s.lead_id
            or (s.people_id is not null
                and (c.people_id = s.people_id
                     or c.lead_id in (select x.id from ob_leads x where x.people_id = s.people_id)))
         order by c.attempted_at desc, c.pk
         limit 1
      ) c
  ),
  pe as materialized (
    -- people por e-mail e LinkedIn normalizados, uma leitura so
    select p.id, ob_norm_email(p.email) as n_email, ob_norm_linkedin(p.linkedin_page) as n_li,
           (ob_clean_phone(p.phones) is not null) as tem_tel, p.updated_at
      from people p
     where p.email is not null or p.linkedin_page is not null
  ),
  reuse as (
    -- religar sem custo: so para quem ainda nao tem people. Prefere a pessoa que ja tem telefone.
    -- Duas junções por igualdade (hash), nao uma busca por linha: a busca por linha levava 44 s.
    select distinct on (m.pk) m.pk, m.id, m.tem_tel
      from (select s.pk, pe.id, pe.tem_tel, pe.updated_at
              from sem_tel s join pe on pe.n_email = s.n_email
             where s.people_id is null
            union all
            select s.pk, pe.id, pe.tem_tel, pe.updated_at
              from sem_tel s join pe on pe.n_li = s.n_li
             where s.people_id is null) m
     order by m.pk, m.tem_tel desc, m.updated_at desc, m.id
  ),
  classif as (
    select s.*,
           u.status as ult_status,
           case
             when u.status = 'pending' and u.attempted_at > now() - make_interval(days => v_retry)
               then 'pendente'
             when u.status = 'error' and u.attempted_at > now() - make_interval(days => v_retry_erro)
               then 'erro_recente'
             when u.status is not null and u.status not in ('pending', 'error')
                  and u.attempted_at > now() - make_interval(days => v_retry)
               then 'tentado_no_prazo'
             when s.n_email is null and s.n_li is null
                  and not (s.first_name is not null and s.company is not null)
               then 'sem_identificador'
           end as fora,
           ru.id as reuse_people_id,
           coalesce(ru.tem_tel, false) as reuse_tem_tel
      from sem_tel s
      left join ult u on u.pk = s.pk
      left join reuse ru on ru.pk = s.pk
  ),
  ordem as (
    -- da mais quente para a mais fria; a mesma pessoa em duas linhas da fila (dois leads sem
    -- vinculo entre si) so vai uma vez ao Apollo: a outra linha religa no ciclo seguinte.
    select c.*,
           row_number() over (order by c.pts_30d desc, c.last_signal_at desc nulls last, c.pk) as prio,
           row_number() over (partition by coalesce(c.n_email, c.n_li, c.pk)
                              order by c.pts_30d desc, c.last_signal_at desc nulls last, c.pk) as rep,
           -- mesma pessoa com e-mails diferentes e o mesmo LinkedIn (achado m6 do review)
           case when c.n_li is not null then
             row_number() over (partition by c.n_li
                                order by c.pts_30d desc, c.last_signal_at desc nulls last, c.pk) else 1 end as rep_li
      from classif c
     where c.fora is null
  ),
  acao as (
    select o.*,
           case when o.rep > 1 or o.rep_li > 1 then 'duplicado'
                when o.reuse_tem_tel then 'religar'
                when o.reuse_people_id is not null then 'religar_e_apollo'
                else 'apollo' end as acao
      from ordem o
  ),
  lim as (
    select a.*,
           case when a.acao in ('religar_e_apollo', 'apollo')
                then row_number() over (partition by (a.acao in ('religar_e_apollo', 'apollo'))
                                        order by a.prio) end as n_apollo
      from acao a
     where a.acao <> 'duplicado'
  )
  select jsonb_build_object(
    'sem_telefone', (select count(*) from sem_tel),
    'elegiveis',    (select count(*) from lim),
    'n_religar',    (select count(*) from lim where acao = 'religar'),
    'n_apollo',     (select count(*) from lim where n_apollo <= v_limit),
    'restantes_apollo', (select count(*) from lim where n_apollo > v_limit),
    'fora', jsonb_build_object(
      'pendente',          (select count(*) from classif where fora = 'pendente'),
      'erro_recente',      (select count(*) from classif where fora = 'erro_recente'),
      'tentado_no_prazo',  (select count(*) from classif where fora = 'tentado_no_prazo'),
      'sem_identificador', (select count(*) from classif where fora = 'sem_identificador'),
      'duplicado',         (select count(*) from acao where acao = 'duplicado')),
    'parametros', jsonb_build_object('limit', v_limit, 'retry_days', v_retry, 'retry_erro_days', v_retry_erro),
    'candidatos', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
               'pk', l.pk, 'lead_id', l.lead_id, 'people_id', l.people_id,
               'faixa', l.faixa, 'pts_30d', l.pts_30d, 'acao', l.acao,
               'reuse_people_id', l.reuse_people_id,
               'details', case when l.acao in ('religar_e_apollo', 'apollo') then jsonb_strip_nulls(jsonb_build_object(
                   'email', l.n_email, 'first_name', l.first_name, 'last_name', l.last_name,
                   'linkedin_url', l.linkedin_url, 'organization_name', l.company, 'domain', l.n_domain)) end))
             order by l.prio)
        from lim l
       where l.acao = 'religar' or l.n_apollo <= v_limit), '[]'::jsonb)
  ) into v_out;

  return v_out;
end
$function$;

comment on function public.ob_cold_call_enrich_candidates(integer, integer) is
  'Cold call: quem da fila esta sem telefone, sem tentativa em aberto e fora do prazo de nova tentativa, por pts_30d e recencia. acao: religar (people com telefone, custo zero), religar_e_apollo, apollo. p_limit conta so quem vai ao Apollo. Leitura pura. So service_role.';

create or replace function public.ob_cold_call_phone_apply(
  p_rows    jsonb,
  p_dry_run boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_dry     boolean := coalesce(p_dry_run, true);
  r         jsonb;
  i         integer := -1;
  v_evento  text;
  v_status  text;
  v_lead    uuid;
  v_people  uuid;
  v_pk      text;
  v_ctl     public.ob_cold_call_phone_enrich%rowtype;
  v_achou   boolean;
  v_apollo  text;
  v_best    jsonb;
  v_phone   text;
  v_tipo    text;
  v_dnc     boolean;
  v_reserva text;
  v_n       integer;
  v_res     text;
  -- contadores
  n_tent int := 0; n_hook int := 0; n_people int := 0; n_ja_tinha int := 0; n_reserva int := 0;
  n_sem_tel int := 0; n_ja_resolvido int := 0; n_desconhecido int := 0;
  v_resultados jsonb := '[]'::jsonb;
  v_erros      jsonb := '[]'::jsonb;
begin
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'ob_cold_call_phone_apply: p_rows deve ser um array jsonb';
  end if;

  for r in select * from jsonb_array_elements(p_rows) loop
    i := i + 1;
  begin
    v_evento := r->>'evento';

    ------------------------------------------------------------------ TENTATIVA
    if v_evento = 'tentativa' then
      v_status := r->>'status';
      if v_status is null or v_status not in ('pending', 'found', 'no_match', 'not_found', 'error') then
        v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'status_invalido');
        continue;
      end if;
      v_lead := (r->>'lead_id')::uuid;
      select l.people_id into v_people from ob_leads l where l.id = v_lead;
      if not found then
        v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'lead_inexistente');
        continue;
      end if;
      v_pk := coalesce(v_people::text, v_lead::text);

      -- a linha de controle da pessoa, se houver: pelo pk atual, pelo lead, ou por qualquer lead
      -- do mesmo people_id
      select c.* into v_ctl
        from ob_cold_call_phone_enrich c
       where c.pk = v_pk
          or c.lead_id = v_lead
          or (v_people is not null
              and (c.people_id = v_people
                   or c.lead_id in (select x.id from ob_leads x where x.people_id = v_people)))
       order by (c.pk = v_pk) desc, c.attempted_at desc
       limit 1
       for update;
      v_achou := found;

      n_tent := n_tent + 1;
      if not v_dry then
        if not v_achou then
          insert into ob_cold_call_phone_enrich
                 (pk, lead_id, people_id, apollo_person_id, apollo_request_id, status,
                  attempted_at, resolved_at, attempts, credits_est, error_reason)
          values (v_pk, v_lead, v_people,
                  nullif(btrim(r->>'apollo_person_id'), ''), nullif(btrim(r->>'apollo_request_id'), ''),
                  v_status, now(), case when v_status = 'pending' then null else now() end, 1,
                  greatest(coalesce((r->>'credits_est')::int, 0), 0),
                  case when v_status = 'error' then coalesce(nullif(btrim(r->>'error_reason'), ''), 'nao_informado') end);
        else
          update ob_cold_call_phone_enrich c
             set pk                = v_pk,
                 lead_id           = v_lead,
                 people_id         = coalesce(v_people, c.people_id),
                 apollo_person_id  = nullif(btrim(r->>'apollo_person_id'), ''),
                 apollo_request_id = nullif(btrim(r->>'apollo_request_id'), ''),
                 status            = v_status,
                 attempted_at      = now(),
                 resolved_at       = case when v_status = 'pending' then null else now() end,
                 -- a marca "em voo" (antes da chamada ao Apollo) e a tentativa que a fecha sao uma
                 -- tentativa so
                 attempts          = c.attempts + case when c.error_reason = 'apollo_em_voo' then 0 else 1 end,
                 credits_est       = c.credits_est + greatest(coalesce((r->>'credits_est')::int, 0), 0),
                 error_reason      = case when v_status = 'error'
                                          then coalesce(nullif(btrim(r->>'error_reason'), ''), 'nao_informado') end
           where c.pk = v_ctl.pk;
        end if;
      end if;
      v_resultados := v_resultados || jsonb_build_object('indice', i,
                        'resultado', case when v_achou then 'tentativa_atualizada' else 'tentativa_criada' end);
      continue;
    end if;

    ------------------------------------------------------------------ WEBHOOK
    if v_evento = 'webhook' then
      v_apollo := nullif(btrim(r->>'apollo_person_id'), '');
      if v_apollo is null then
        v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'sem_apollo_person_id');
        continue;
      end if;
      n_hook := n_hook + 1;

      -- melhor numero: valido; FORA da lista de nao-ligar; celular > direto > outros > central;
      -- confianca; posicao. Numero marcado como invalido nao entra. A marca de nao-ligar vem antes do
      -- tipo (achado M4 do review): um direto limpo ganha de um celular na lista.
      select n into v_best
        from jsonb_array_elements(case when jsonb_typeof(r->'phone_numbers') = 'array'
                                       then r->'phone_numbers' else '[]'::jsonb end) as n
       where jsonb_typeof(n) = 'object'
         and ob_clean_phone(coalesce(nullif(btrim(n->>'sanitized_number'), ''), n->>'raw_number')) is not null
         and coalesce(n->>'status_cd', '') not ilike '%invalid%'
       order by (n->>'status_cd' = 'valid_number') desc nulls last,
                -- dnc_status_cd do Apollo: 'found' = na lista de nao-ligar; 'not_found' e 'pending' nao
                (lower(coalesce(n->>'dnc_status_cd', '')) = 'found'),
                case lower(coalesce(n->>'type_cd', ''))
                  when 'mobile' then 0 when 'work_direct' then 1 when 'direct' then 1
                  when 'work_hq' then 3 when 'hq' then 3 else 2 end,
                case lower(coalesce(n->>'confidence_cd', '')) when 'high' then 0 when 'medium' then 1 else 2 end,
                coalesce((n->>'position')::int, 999)
       limit 1;
      v_phone := ob_clean_phone(coalesce(nullif(btrim(v_best->>'sanitized_number'), ''), v_best->>'raw_number'));
      v_tipo  := lower(nullif(btrim(v_best->>'type_cd'), ''));
      v_dnc   := case when v_phone is null then null
                      else lower(coalesce(v_best->>'dnc_status_cd', '')) = 'found' end;

      v_achou := false;
      for v_ctl in
        select c.* from ob_cold_call_phone_enrich c
         where c.apollo_person_id = v_apollo
         order by c.attempted_at desc
         for update
      loop
        v_achou := true;

        -- reentrega: a tentativa ja foi fechada, nada muda
        if v_ctl.status <> 'pending' then
          n_ja_resolvido := n_ja_resolvido + 1;
          v_resultados := v_resultados || jsonb_build_object('indice', i, 'resultado', 'ja_resolvido');
          continue;
        end if;

        v_people := coalesce(v_ctl.people_id, (select l.people_id from ob_leads l where l.id = v_ctl.lead_id));
        v_reserva := null;

        if v_phone is null then
          n_sem_tel := n_sem_tel + 1;
          v_res := 'sem_telefone';
        elsif v_people is not null and exists (select 1 from people p where p.id = v_people) then
          -- nunca sobrescreve: so grava quando o campo esta vazio
          if v_dry then
            select count(*)::int into v_n from people p
             where p.id = v_people and nullif(btrim(p.phones), '') is null;
          else
            update people p set phones = v_phone
             where p.id = v_people and nullif(btrim(p.phones), '') is null;
            get diagnostics v_n = row_count;
          end if;
          if v_n > 0 then n_people := n_people + 1; v_res := 'gravado_people';
          else n_ja_tinha := n_ja_tinha + 1; v_res := 'people_ja_tinha'; end if;
        else
          -- sem people (a criacao falhou ou nao houve empresa): guarda na reserva, que a view le
          v_reserva := v_phone;
          n_reserva := n_reserva + 1;
          v_res := 'reserva';
        end if;

        if not v_dry then
          update ob_cold_call_phone_enrich c
             set status       = case when v_phone is null then 'not_found' else 'found' end,
                 resolved_at  = now(),
                 people_id    = coalesce(v_people, c.people_id),
                 pk           = case when v_people is not null
                                      and not exists (select 1 from ob_cold_call_phone_enrich o
                                                       where o.pk = v_people::text and o.pk <> c.pk)
                                     then v_people::text else c.pk end,
                 phone        = coalesce(v_reserva, c.phone),
                 phone_dnc    = v_dnc,
                 credits_est  = c.credits_est + case when v_tipo = 'mobile' then 8 else 0 end,
                 error_reason = null
           where c.pk = v_ctl.pk;
        end if;
        v_resultados := v_resultados || jsonb_build_object('indice', i, 'resultado', v_res);
      end loop;

      if not v_achou then
        n_desconhecido := n_desconhecido + 1;
        v_resultados := v_resultados || jsonb_build_object('indice', i, 'resultado', 'desconhecido');
      end if;
      continue;
    end if;

    v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'evento_invalido');
  exception when others then
    -- uma linha problematica nao derruba o lote; o motivo volta para quem chamou
    v_erros := v_erros || jsonb_build_object('indice', i, 'erro', SQLERRM);
  end;
  end loop;

  return jsonb_build_object(
    'dry_run',         v_dry,
    'tentativas',      n_tent,
    'webhooks',        n_hook,
    'gravados_people', n_people,
    'people_ja_tinha', n_ja_tinha,
    'reservas',        n_reserva,
    'sem_telefone',    n_sem_tel,
    'ja_resolvidos',   n_ja_resolvido,
    'desconhecidos',   n_desconhecido,
    'resultados',      v_resultados,
    'erros',           v_erros);
end
$function$;

comment on function public.ob_cold_call_phone_apply(jsonb, boolean) is
  'Cold call: unico escritor de ob_cold_call_phone_enrich e de people.phones nesta feature. evento tentativa (pending/found/no_match/not_found/error) ou webhook (apollo_person_id + phone_numbers do Apollo). Nunca sobrescreve people.phones; sem people, guarda na reserva. Reentrega nao muda nada. dry_run verdadeiro por padrao. Nunca devolve telefone. So service_role.';

create or replace function public.ob_cold_call_enrich_log_run(p jsonb)
returns bigint
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_id bigint;
begin
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'ob_cold_call_enrich_log_run: p deve ser um objeto jsonb';
  end if;
  -- com id: fecha a execucao aberta por ob_cold_call_enrich_start
  if p ? 'id' then
    update ob_cold_call_enrich_runs r
       set http_status  = coalesce((p->>'http_status')::int, 0),
           parou_por    = left(nullif(btrim(p->>'parou_por'), ''), 40),
           candidatos   = greatest(coalesce((p->>'candidatos')::int, 0), 0),
           religados    = greatest(coalesce((p->>'religados')::int, 0), 0),
           enviados     = greatest(coalesce((p->>'enviados')::int, 0), 0),
           casados      = greatest(coalesce((p->>'casados')::int, 0), 0),
           sem_match    = greatest(coalesce((p->>'sem_match')::int, 0), 0),
           pendentes    = greatest(coalesce((p->>'pendentes')::int, 0), 0),
           creditos_max = greatest(coalesce((p->>'creditos_max')::int, 0), 0),
           erros        = greatest(coalesce((p->>'erros')::int, 0), 0),
           motivo       = left(nullif(btrim(p->>'motivo'), ''), 200)
     where r.id = (p->>'id')::bigint
    returning r.id into v_id;
    if v_id is null then
      raise exception 'ob_cold_call_enrich_log_run: execucao % nao existe', p->>'id';
    end if;
    return v_id;
  end if;
  insert into ob_cold_call_enrich_runs
         (dry_run, http_status, parou_por, candidatos, religados, enviados, casados, sem_match,
          pendentes, creditos_max, erros, motivo)
  values (coalesce((p->>'dry_run')::boolean, true),
          coalesce((p->>'http_status')::int, 0),
          left(nullif(btrim(p->>'parou_por'), ''), 40),
          greatest(coalesce((p->>'candidatos')::int, 0), 0),
          greatest(coalesce((p->>'religados')::int, 0), 0),
          greatest(coalesce((p->>'enviados')::int, 0), 0),
          greatest(coalesce((p->>'casados')::int, 0), 0),
          greatest(coalesce((p->>'sem_match')::int, 0), 0),
          greatest(coalesce((p->>'pendentes')::int, 0), 0),
          greatest(coalesce((p->>'creditos_max')::int, 0), 0),
          greatest(coalesce((p->>'erros')::int, 0), 0),
          left(nullif(btrim(p->>'motivo'), ''), 200))
  returning id into v_id;
  return v_id;
end
$function$;

comment on function public.ob_cold_call_enrich_log_run(jsonb) is
  'Cold call: registra uma execucao da edge ob-cold-call-enrich em ob_cold_call_enrich_runs. So contagens e motivo (codigo), nunca dado pessoal. So service_role.';

create or replace function public.ob_cold_call_enrich_alerts()
returns table(alert_key text, severity text, title text, detail text, notify boolean)
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare
  v_n     integer;
  v_ult   timestamptz;
begin
  -- 1) telefone pedido ao Apollo ha mais de 48 h e o webhook nao chegou
  select count(*)::int into v_n
    from ob_cold_call_phone_enrich c
   where c.status = 'pending'
     -- janela (achado M3 do review): o pendente antigo nao fica abrindo o alerta para sempre e nao
     -- esconde um webhook que parou agora. Passados 7 dias o alerta fecha sozinho.
     and c.attempted_at < now() - interval '48 hours'
     and c.attempted_at > now() - interval '7 days';
  if v_n > 0 then
    alert_key := 'cold_call_enrich:pendente_48h'; severity := 'warn';
    title := 'Cold call - telefone do Apollo nao chegou';
    detail := v_n || ' pessoa(s) aguardam o telefone ha mais de 48 h (pedidos dos ultimos 7 dias). O webhook ob-cold-call-phone-webhook'
              || ' nao recebeu o retorno delas (ver logs da edge e a consulta de acompanhamento 011).';
    notify := true;
    return next;
  end if;

  -- 2) as duas ultimas execucoes reais terminaram em erro
  select count(*)::int into v_n
    from (select r.http_status, r.parou_por, r.at
            from ob_cold_call_enrich_runs r
           where not r.dry_run
           order by r.at desc
           limit 2) u
   where u.http_status >= 500 or u.parou_por like 'erro%'
      -- execucao que abriu e nunca fechou (a edge morreu no meio) tambem e' erro
      or (u.parou_por = 'em_andamento' and u.at < now() - interval '10 minutes');
  if v_n = 2 then
    alert_key := 'cold_call_enrich:erro_2_execucoes'; severity := 'error';
    title := 'Cold call - busca de telefone com erro duas vezes seguidas';
    detail := 'As duas ultimas execucoes de ob-cold-call-enrich terminaram em erro (ultimo motivo: '
              || coalesce((select coalesce(r.motivo, r.parou_por, 'http ' || r.http_status)
                             from ob_cold_call_enrich_runs r where not r.dry_run order by r.at desc limit 1), '?')
              || '). Ver ob_cold_call_enrich_runs e os logs da edge.';
    notify := true;
    return next;
  end if;

  -- 3) o cron rodou 2+ vezes e nenhuma execucao foi registrada depois (a edge nem registrou)
  select max(r.at) into v_ult from ob_cold_call_enrich_runs r where not r.dry_run;
  select count(*)::int into v_n
    from cron.job_run_details d
    join cron.job j on j.jobid = d.jobid
   where j.jobname = 'ob_cold_call_enrich_daily'
     and j.active
     and d.start_time > coalesce(v_ult, '-infinity'::timestamptz)
     and d.start_time < now() - interval '30 minutes';
  if v_n >= 2 then
    alert_key := 'cold_call_enrich:sem_execucao'; severity := 'error';
    title := 'Cold call - busca de telefone nao esta rodando';
    detail := 'O agendamento ob_cold_call_enrich_daily rodou ' || v_n || ' vez(es) desde a ultima execucao'
              || ' registrada da edge ob-cold-call-enrich. Conferir net._http_response, a chave'
              || ' OB_PUSH_SECRET e os logs da edge.';
    notify := true;
    return next;
  end if;
  return;
exception when others then
  -- a checagem nao pode derrubar o alerta do motor inteiro
  alert_key := 'cold_call_enrich:checagem_falhou'; severity := 'warn';
  title := 'Cold call - a checagem do enriquecimento falhou';
  detail := 'ob_cold_call_enrich_alerts: ' || sqlstate || ' ' || left(sqlerrm, 200);
  notify := true;
  return next;
end
$function$;

comment on function public.ob_cold_call_enrich_alerts() is
  'Cold call: condicoes de alerta do enriquecimento de telefone, no formato de ob_engine_alerts(). Entra no canal do motor por um ramo union all de ob_engine_alerts(). Nunca lanca.';

-- ---------------------------------------------------------------------------------------------
create or replace function public.ob_cold_call_enrich_start(p_dry_run boolean default true)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_dry  boolean := coalesce(p_dry_run, true);
  v_id   bigint;
  v_hoje integer;
begin
  -- serializa as aberturas: duas chamadas simultaneas nao passam juntas pela conferencia abaixo
  perform pg_advisory_xact_lock(hashtext('ob_cold_call_enrich_start'));

  if not v_dry and exists (
       select 1 from ob_cold_call_enrich_runs r
        where not r.dry_run and r.parou_por = 'em_andamento' and r.at > now() - interval '5 minutes') then
    return jsonb_build_object('ocupado', true);
  end if;

  -- creditos (pior caso) das execucoes reais ja fechadas hoje, no dia de Brasilia
  select coalesce(sum(r.creditos_max), 0)::int into v_hoje
    from ob_cold_call_enrich_runs r
   where not r.dry_run
     and r.parou_por is distinct from 'em_andamento'
     and (r.at at time zone 'America/Sao_Paulo')::date = (now() at time zone 'America/Sao_Paulo')::date;

  insert into ob_cold_call_enrich_runs (dry_run, http_status, parou_por)
  values (v_dry, 0, 'em_andamento')
  returning id into v_id;

  return jsonb_build_object('ocupado', false, 'id', v_id, 'creditos_hoje', v_hoje);
end
$function$;

comment on function public.ob_cold_call_enrich_start(boolean) is
  'Cold call: abre uma execucao da edge ob-cold-call-enrich (linha em_andamento). Recusa (ocupado) uma segunda execucao real com outra aberta ha menos de 5 min. Devolve os creditos de pior caso ja usados hoje em execucoes reais. So service_role.';

revoke all on function public.ob_cold_call_enrich_start(boolean) from public, anon, authenticated;
grant execute on function public.ob_cold_call_enrich_start(boolean) to service_role;

comment on function public.ob_engine_alerts() is
  'Detector de saude do motor: 19 condicoes. 1-18 do motor e do engajamento (ver engajamento/033); 19 = cold call, enriquecimento de telefone (union all com ob_cold_call_enrich_alerts(), feature /cold-call, migracao ob_cold_call_014). Reaplicar um arquivo antigo deste detector remove o ramo 19.';
