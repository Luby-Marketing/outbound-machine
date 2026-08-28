-- ob_block_undo(uuid) + ob_block_reactivate_enrollments(uuid,uuid[],text) (aplicado 28/08/2026)
-- Migracao M3c de 6 do pacote "lista de bloqueio" (plugins/tarefas/bloqueio-empresas/, T08).
--
-- Desfaz SO o que o bloqueio criou, e nunca mais que isso.
--
-- REGRA QUE NAO PODE FALHAR: liberar quem pediu opt-out e violacao de consentimento.
-- O filtro e DUPLO - _dnc_origem = 'block_company' E _dnc_block_id = <este bloqueio>.
-- So a primeira condicao liberaria gente marcada por OUTRO bloqueio; nenhuma das duas libera
-- quem esta do_not_contact por vontade propria. Nao simplifique este where.
--
-- Sao DUAS funcoes de proposito (adicao ao PRD, que define o undo como "lista e nao reativa" mas
-- nao diz COMO reativar; sem a segunda, a skill rodaria UPDATE solto em producao):
--   ob_block_undo                   libera os leads e LISTA as matriculas paradas. Nao reativa nada.
--   ob_block_reactivate_enrollments reativa, so nas campanhas escolhidas, so o que este bloqueio parou.
--
-- DUAS PERDAS DE INFORMACAO DELIBERADAS no reactivate, que a skill precisa dizer em portugues:
--   1. O status volta sempre como 'active'. Quem estava em waiting/paused_sender/error nao volta ao
--      status original - inclusive quem estava travado por sender pausado volta como normal.
--   2. next_run_at vira now(), descartando o agendamento que a T07 preservou. Quem estava agendado
--      para daqui a dois dias dispara no PROXIMO CICLO.
-- Por isso o retorno carrega um campo `aviso`: campanha no ar volta a enviar em minutos.
--
-- Talent Pool 5edf6958-02a2-42b0-b51e-7165678b57bc barrada dentro da funcao.
-- Nenhuma das duas altera ob_campaigns.status.
--
-- Rollback: drop function public.ob_block_undo(uuid);
--           drop function public.ob_block_reactivate_enrollments(uuid,uuid[],text);

-- =====================================================================
-- 1) ob_block_undo: libera os leads deste bloqueio e LISTA as matriculas
-- =====================================================================
create or replace function public.ob_block_undo(p_block_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_liberados  int;
  v_matriculas jsonb;
begin
  if p_block_id is null then
    raise exception 'ob_block_undo: p_block_id e obrigatorio';
  end if;

  if not exists (select 1 from block_company b where b.id = p_block_id) then
    raise exception 'ob_block_undo: empresa % nao existe na lista de bloqueio', p_block_id;
  end if;

  -- Libera SO os leads marcados por ESTE bloqueio. As duas condicoes juntas, sempre.
  update ob_leads
     set do_not_contact = false,
         variables      = (variables - '_dnc_origem') - '_dnc_block_id'
   where variables->>'_dnc_origem'   = 'block_company'
     and variables->>'_dnc_block_id' = p_block_id::text;

  get diagnostics v_liberados = row_count;

  -- LISTA as matriculas paradas por este bloqueio. Nao altera nenhuma.
  select coalesce(
           jsonb_agg(
             jsonb_build_object(
               'campaign_id',     x.campaign_id,
               'campaign_name',   x.campaign_name,
               'status_campanha', x.status_campanha,
               'pessoas',         x.pessoas
             ) order by x.pessoas desc, x.campaign_name
           ),
           '[]'::jsonb
         )
    into v_matriculas
    from (
      select e.campaign_id,
             c.name   as campaign_name,
             c.status as status_campanha,
             count(distinct e.lead_id)::int as pessoas
        from ob_enrollments e
        join ob_campaigns c on c.id = e.campaign_id
       where e.status       = 'do_not_contact'
         and e.error_reason = 'bloqueio:' || p_block_id::text
         and e.campaign_id is distinct from '5edf6958-02a2-42b0-b51e-7165678b57bc'::uuid
       group by 1, 2, 3
    ) x;

  return jsonb_build_object(
    'block_company_id',   p_block_id,
    'leads_liberados',    v_liberados,
    'matriculas_paradas', v_matriculas
  );
end
$function$;

comment on function public.ob_block_undo(uuid) is
  'Desfaz o bloqueio de UMA empresa: libera SO os leads marcados por este bloqueio (filtro duplo _dnc_origem + _dnc_block_id, para nunca liberar quem pediu opt-out) e LISTA as matriculas que este bloqueio parou. Nao reativa nada - quem decide e o usuario, por campanha.';

-- =====================================================================
-- 2) ob_block_reactivate_enrollments: reativa, so onde foi mandado
-- =====================================================================
create or replace function public.ob_block_reactivate_enrollments(
  p_block_id     uuid,
  p_campaign_ids uuid[],
  p_por          text
) returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_campanhas jsonb;
  v_total     int;
begin
  if p_block_id is null then
    raise exception 'ob_block_reactivate_enrollments: a empresa (p_block_id) e obrigatoria';
  end if;

  if p_campaign_ids is null or array_length(p_campaign_ids, 1) is null then
    raise exception 'ob_block_reactivate_enrollments: escolha ao menos uma campanha. Lista vazia nao significa "todas".';
  end if;

  if p_por is null or btrim(p_por) = '' then
    raise exception 'ob_block_reactivate_enrollments: informe quem esta pedindo a reativacao (p_por).';
  end if;

  if not exists (select 1 from block_company b where b.id = p_block_id) then
    raise exception 'ob_block_reactivate_enrollments: empresa % nao existe na lista de bloqueio', p_block_id;
  end if;

  with upd as (
    update ob_enrollments e
       set status       = 'active',
           error_reason = null,
           error_at     = null,
           next_run_at  = now()
     where e.campaign_id = any(p_campaign_ids)
       and e.campaign_id is distinct from '5edf6958-02a2-42b0-b51e-7165678b57bc'::uuid
       and e.status       = 'do_not_contact'
       and e.error_reason = 'bloqueio:' || p_block_id::text   -- so o que ESTE bloqueio parou
    returning e.campaign_id
  ),
  agg as (
    select u.campaign_id, c.name as campaign_name, count(*)::int as reativadas
      from upd u
      join ob_campaigns c on c.id = u.campaign_id
     group by 1, 2
  )
  select coalesce(
           jsonb_agg(
             jsonb_build_object(
               'campaign_id',   a.campaign_id,
               'campaign_name', a.campaign_name,
               'reativadas',    a.reativadas
             ) order by a.reativadas desc, a.campaign_name
           ),
           '[]'::jsonb
         ),
         coalesce(sum(a.reativadas), 0)::int
    into v_campanhas, v_total
    from agg a;

  update block_company
     set atualizado_por = p_por,
         last_update    = now()
   where id = p_block_id;

  return jsonb_build_object(
    'block_company_id', p_block_id,
    'total_reativadas', v_total,
    'campanhas',        v_campanhas,
    'aviso',            'Campanhas no ar voltam a enviar no proximo ciclo. As matriculas voltam como ativas, agendadas para agora - o status anterior (esperando, remetente pausado) nao e restaurado.'
  );
end
$function$;

comment on function public.ob_block_reactivate_enrollments(uuid,uuid[],text) is
  'Reativa as matriculas que ESTE bloqueio parou (error_reason=bloqueio:<id>), somente nas campanhas passadas em p_campaign_ids. Exige p_por. Volta com status=active e next_run_at=now(): campanha no ar dispara no proximo ciclo. Talent Pool barrada. Nao altera ob_campaigns.';

-- O default do Supabase daria EXECUTE a PUBLIC (e portanto a anon). Nunca anon.
revoke all on function public.ob_block_undo(uuid) from public;
revoke all on function public.ob_block_undo(uuid) from anon;
grant execute on function public.ob_block_undo(uuid) to service_role, authenticated;

revoke all on function public.ob_block_reactivate_enrollments(uuid,uuid[],text) from public;
revoke all on function public.ob_block_reactivate_enrollments(uuid,uuid[],text) from anon;
grant execute on function public.ob_block_reactivate_enrollments(uuid,uuid[],text) to service_role, authenticated;
