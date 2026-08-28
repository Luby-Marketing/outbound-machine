-- ob_block_scan_enrollments(uuid): quem desta empresa ja esta dentro de alguma campanha
-- (aplicado 28/08/2026)
-- Migracao M3a de 6 do pacote "lista de bloqueio" (plugins/tarefas/bloqueio-empresas/, T06).
--
-- SOMENTE LEITURA. Nao para ninguem, nao escreve nada. Quem para e' ob_block_stop_enrollments (T07),
-- e so depois de um "sim" explicito com estes numeros na frente do usuario.
--
-- ⚠️ Mesmo gotcha da T03: norm_name(b.company_name) CALCULADO NA HORA, nunca a coluna gerada
-- b.name_norm (fica NULL quando a empresa tem dominio - 52 das 54 linhas). Com name_norm a
-- varredura devolveria zero PARECENDO que ninguem esta em campanha.
--
-- ⛔ A campanha Talent Pool 5edf6958-02a2-42b0-b51e-7165678b57bc e' excluida no where, sempre.
-- Ela nao aparece no retorno e nao e' mencionada - decisao explicita do pacote.
--
-- Matricula "paravel": enrolled, active, waiting, paused_sender, error. Quem ja esta
-- completed/replied/unsubscribed/do_not_contact/bounced/expired nao entra: nao ha o que parar.
-- Campanha considerada: status not in ('archived','completed').
--
-- ⚠️ total_pessoas e' DISTINCT, nao a soma das campanhas. Uma pessoa matriculada em duas campanhas
-- conta 1 em total_pessoas e 1 em cada campanha - somar a coluna "pessoas" dara um numero maior.
-- Quem exibe isso (a skill) precisa saber, senao relata gente demais.
--
-- Retorno agregado por campanha: nunca nome/e-mail de prospect.
--
-- Rollback: drop function public.ob_block_scan_enrollments(uuid);

create or replace function public.ob_block_scan_enrollments(p_block_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_company         text;
  v_campanhas       jsonb;
  v_total_pessoas   int;
  v_total_campanhas int;
begin
  if p_block_id is null then
    raise exception 'ob_block_scan_enrollments: p_block_id e obrigatorio';
  end if;

  -- id errado tem que ser ERRO, nao vazio: senao some a diferenca entre
  -- "nao achei ninguem" e "voce me deu o id errado".
  select b.company_name into v_company from block_company b where b.id = p_block_id;
  if not found then
    raise exception 'ob_block_scan_enrollments: empresa % nao existe na lista de bloqueio', p_block_id;
  end if;

  with pessoas as (
    -- mesmos dois niveis da T03: dominio (certeza) ou nome (provavel)
    select distinct o.id as lead_id
      from ob_leads o
      join block_company b on b.id = p_block_id
     where (b.domain_norm is not null
            and norm_domain(split_part(lower(o.email), '@', 2)) = b.domain_norm)
        or (norm_name(b.company_name) is not null
            and norm_name(o.company) = norm_name(b.company_name))
  ),
  matriculas as (
    select e.campaign_id, e.lead_id
      from ob_enrollments e
      join pessoas p on p.lead_id = e.lead_id
      join ob_campaigns c on c.id = e.campaign_id
     where e.status in ('enrolled','active','waiting','paused_sender','error')
       and c.status not in ('archived','completed')
       and e.campaign_id is distinct from '5edf6958-02a2-42b0-b51e-7165678b57bc'::uuid
  ),
  agg as (
    select m.campaign_id,
           c.name   as campaign_name,
           c.status as campaign_status,
           count(distinct m.lead_id)::int as pessoas,
           count(distinct m.lead_id) filter (
             where exists (
               select 1 from ob_activities a
                where a.campaign_id = m.campaign_id
                  and a.lead_id     = m.lead_id
                  and a.event_type in ('email_sent','li_invite_sent','li_message_sent','li_inmail_sent')
             )
           )::int as ja_receberam
      from matriculas m
      join ob_campaigns c on c.id = m.campaign_id
     group by 1, 2, 3
  )
  select coalesce(
           jsonb_agg(
             jsonb_build_object(
               'campaign_id',   a.campaign_id,
               'campaign_name', a.campaign_name,
               'status',        a.campaign_status,
               'pessoas',       a.pessoas,
               'ja_receberam',  a.ja_receberam
             )
             order by a.pessoas desc, a.campaign_name
           ),
           '[]'::jsonb
         ),
         count(*)::int
    into v_campanhas, v_total_campanhas
    from agg a;

  -- distinct de verdade: nao e' a soma das campanhas
  select count(distinct m.lead_id)::int into v_total_pessoas
    from ob_enrollments m
    join ob_campaigns c on c.id = m.campaign_id
   where m.status in ('enrolled','active','waiting','paused_sender','error')
     and c.status not in ('archived','completed')
     and m.campaign_id is distinct from '5edf6958-02a2-42b0-b51e-7165678b57bc'::uuid
     and m.lead_id in (
       select o.id
         from ob_leads o
         join block_company b on b.id = p_block_id
        where (b.domain_norm is not null
               and norm_domain(split_part(lower(o.email), '@', 2)) = b.domain_norm)
           or (norm_name(b.company_name) is not null
               and norm_name(o.company) = norm_name(b.company_name))
     );

  return jsonb_build_object(
    'block_company_id', p_block_id,
    'company_name',     v_company,
    'total_pessoas',    coalesce(v_total_pessoas, 0),
    'total_campanhas',  v_total_campanhas,
    'campanhas',        v_campanhas
  );
end
$function$;

comment on function public.ob_block_scan_enrollments(uuid) is
  'SOMENTE LEITURA: mostra quantas pessoas de uma empresa bloqueada ja estao matriculadas em campanhas em andamento, agrupado por campanha, com quantas ja receberam algum toque. Exclui a Talent Pool. Nao para ninguem - isso e ob_block_stop_enrollments.';

-- O default do Supabase daria EXECUTE a PUBLIC (e portanto a anon). Nunca anon.
revoke all on function public.ob_block_scan_enrollments(uuid) from public;
revoke all on function public.ob_block_scan_enrollments(uuid) from anon;
grant execute on function public.ob_block_scan_enrollments(uuid) to service_role, authenticated;
