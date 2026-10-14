-- Cold call (tarefa 4.0, subtarefas 4.1 e 4.3): RPCs do enriquecimento de telefone.
--
--   ob_cold_call_enrich_candidates (le)  ->  edge ob-cold-call-enrich  ->  Apollo
--   Apollo (webhook)  ->  edge ob-cold-call-phone-webhook  ->  ob_cold_call_phone_apply (escreve)
--
-- * ob_cold_call_phone_apply e' o UNICO escritor da tabela de controle e de people.phones nesta
--   feature. Dois eventos: 'tentativa' (abre ou fecha a tentativa sem telefone do Apollo: pending,
--   no_match, error, found por religacao) e 'webhook' (o telefone chegou). people.phones so e'
--   preenchido quando esta vazio; nunca sobrescreve. Sem people, o numero fica na reserva
--   (ob_cold_call_phone_enrich.phone), que a view ja le.
-- * ob_cold_call_enrich_candidates e' leitura pura: quem da fila esta sem telefone, sem tentativa
--   em aberto e sem tentativa dentro do prazo, da faixa mais quente para a mais fria.
-- * ob_cold_call_webhook_token devolve o segredo que vai no caminho do webhook (Vault
--   OB_COLD_CALL_WEBHOOK_TOKEN). Nulo = nao configurado; erro = falha transitoria. As edges
--   tratam os dois casos de forma diferente.
-- * ob_enrich_apply NAO e' alterada (decisao 4 da TechSpec): a edge a chama como esta.
-- As tres sao SECURITY DEFINER, search_path fixo, execute so para service_role.
--
-- Rollback:
--   drop function public.ob_cold_call_phone_apply(jsonb, boolean);
--   drop function public.ob_cold_call_enrich_candidates(integer, integer);
--   drop function public.ob_cold_call_webhook_token();
--   alter table public.ob_cold_call_phone_enrich drop column apollo_request_id;

-- correlacao com a consulta de resultado do Apollo (GET webhook_result/{request_id}), se o
-- webhook nao chegar. Preenchida so se a resposta sincrona trouxer o identificador.
alter table public.ob_cold_call_phone_enrich add column apollo_request_id text;

comment on column public.ob_cold_call_phone_enrich.apollo_request_id is
  'Identificador do pedido de telefone no Apollo (resposta sincrona do bulk_match), quando vier. Serve para consultar o resultado se o webhook nao chegar.';

-- ---------------------------------------------------------------------------------------------
create or replace function public.ob_cold_call_webhook_token()
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  select s.decrypted_secret
    from vault.decrypted_secrets s
   where s.name = 'OB_COLD_CALL_WEBHOOK_TOKEN'
   order by s.created_at desc
   limit 1
$function$;

comment on function public.ob_cold_call_webhook_token() is
  'Cold call: segredo que vai no caminho do webhook de telefone do Apollo (Vault OB_COLD_CALL_WEBHOOK_TOKEN). Nulo = nao configurado. So service_role.';

-- ---------------------------------------------------------------------------------------------
create or replace function public.ob_cold_call_enrich_candidates(
  p_limit      integer default 50,
  p_retry_days integer default 90
)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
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
  sem_tel as (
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
  pe as (
    -- people por e-mail e LinkedIn normalizados, uma leitura so
    select p.id, ob_norm_email(p.email) as n_email, ob_norm_linkedin(p.linkedin_page) as n_li,
           (ob_clean_phone(p.phones) is not null) as tem_tel, p.updated_at
      from people p
     where p.email is not null or p.linkedin_page is not null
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
      left join lateral (
        -- religar sem custo: so para quem ainda nao tem people. Prefere a pessoa que ja tem telefone.
        select pe.id, pe.tem_tel
          from pe
         where s.people_id is null
           and ((s.n_email is not null and pe.n_email = s.n_email)
             or (s.n_li is not null and pe.n_li = s.n_li))
         order by pe.tem_tel desc, pe.updated_at desc, pe.id
         limit 1
      ) ru on true
  ),
  ordem as (
    -- da mais quente para a mais fria; a mesma pessoa em duas linhas da fila (dois leads sem
    -- vinculo entre si) so vai uma vez ao Apollo: a outra linha religa no ciclo seguinte.
    select c.*,
           row_number() over (order by c.pts_30d desc, c.last_signal_at desc nulls last, c.pk) as prio,
           row_number() over (partition by coalesce(c.n_email, c.n_li, c.pk)
                              order by c.pts_30d desc, c.last_signal_at desc nulls last, c.pk) as rep
      from classif c
     where c.fora is null
  ),
  acao as (
    select o.*,
           case when o.rep > 1 then 'duplicado'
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

-- ---------------------------------------------------------------------------------------------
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
                 attempts          = c.attempts + 1,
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

      -- melhor numero: valido, celular, fora de lista de nao-ligar, confianca, posicao.
      -- numero marcado como invalido nao entra.
      select n into v_best
        from jsonb_array_elements(case when jsonb_typeof(r->'phone_numbers') = 'array'
                                       then r->'phone_numbers' else '[]'::jsonb end) as n
       where jsonb_typeof(n) = 'object'
         and ob_clean_phone(coalesce(nullif(btrim(n->>'sanitized_number'), ''), n->>'raw_number')) is not null
         and coalesce(n->>'status_cd', '') not ilike '%invalid%'
       order by (n->>'status_cd' = 'valid_number') desc nulls last,
                case lower(coalesce(n->>'type_cd', ''))
                  when 'mobile' then 0 when 'work_direct' then 1 when 'direct' then 1
                  when 'work_hq' then 3 when 'hq' then 3 else 2 end,
                (coalesce(n->>'dnc_status_cd', '') ilike '%dnc%'
                 and coalesce(n->>'dnc_status_cd', '') not ilike '%not%') ,
                case lower(coalesce(n->>'confidence_cd', '')) when 'high' then 0 when 'medium' then 1 else 2 end,
                coalesce((n->>'position')::int, 999)
       limit 1;
      v_phone := ob_clean_phone(coalesce(nullif(btrim(v_best->>'sanitized_number'), ''), v_best->>'raw_number'));
      v_tipo  := lower(nullif(btrim(v_best->>'type_cd'), ''));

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

-- ---------------------------------------------------------------------------------------------
revoke all on function public.ob_cold_call_webhook_token()                       from public, anon, authenticated;
revoke all on function public.ob_cold_call_enrich_candidates(integer, integer)   from public, anon, authenticated;
revoke all on function public.ob_cold_call_phone_apply(jsonb, boolean)           from public, anon, authenticated;
grant execute on function public.ob_cold_call_webhook_token()                     to service_role;
grant execute on function public.ob_cold_call_enrich_candidates(integer, integer) to service_role;
grant execute on function public.ob_cold_call_phone_apply(jsonb, boolean)         to service_role;
