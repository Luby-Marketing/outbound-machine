-- Cold call (tarefa 4.0): desempenho de ob_cold_call_enrich_candidates. Mesmo contrato e mesma saida
-- da 007; muda so como a pessoa ja existente em people e' achada.
-- Medido em 14/10/2026: a 007 levava 11,5 s por chamada (a busca em people era refeita para cada linha
-- da fila; isolada, 44 s). Aqui vira duas juncoes por igualdade sobre people lida uma vez.
-- Rollback: reaplicar o bloco da funcao em 007_ob_cold_call_enrich_rpcs.sql.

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
