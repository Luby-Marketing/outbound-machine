-- ob_block_stop_enrollments(uuid, uuid[], text): para as matriculas de uma empresa bloqueada,
-- SO nas campanhas escolhidas pelo usuario (aplicado 28/08/2026)
-- Migracao M3b de 6 do pacote "lista de bloqueio" (plugins/tarefas/bloqueio-empresas/, T07).
--
-- ⛔ SO AS CAMPANHAS EM p_campaign_ids. Nunca "todas" por default, nunca p_campaign_ids null
-- significando todas: isso transformaria um engano de digitacao em parada em massa de producao.
-- Array vazio/null -> excecao.
--
-- ⛔ Talent Pool 5edf6958-02a2-42b0-b51e-7165678b57bc barrada no where DA PROPRIA FUNCAO, nao so
-- na skill. Passar o id dela em p_campaign_ids nao altera nada.
--
-- ⛔ NAO mexe em ob_leads.do_not_contact. Marcar o lead pararia a pessoa tambem nas campanhas que
-- o usuario mandou SEGUIR - o oposto do que ele pediu. Quem marca o lead e' ob_block_apply_decision
-- (caso nunca_contatar), que e' outra decisao.
--
-- p_por e' OBRIGATORIO: acao que para envio em producao precisa de dono. Nunca preenchido pela IA.
--
-- error_reason fica EXATAMENTE 'bloqueio:<uuid>' - e' a chave de reversao da T08. Nao concatenar
-- mais nada, nao traduzir, nao adicionar espaco.
--
-- next_run_at e' PRESERVADO de proposito: o ob_tick seleciona
-- `status IN ('active','waiting') AND next_run_at <= NOW()`, entao o status novo ja tira a
-- matricula da fila, e o agendamento preservado e' o que permite a T08 devolver a matricula ao
-- ponto em que ela estava.
--
-- O conjunto de pessoas e' EXATAMENTE o mesmo do ob_block_scan_enrollments (T06): mesmos dois
-- niveis de casamento, mesmos status paraveis, mesma exclusao de campanha encerrada e da Talent
-- Pool. Se os dois divergirem, o usuario decide sobre uma lista e outra e' executada.
--
-- Rollback: drop function public.ob_block_stop_enrollments(uuid,uuid[],text);
--           matriculas ja paradas voltam por ob_block_reactivate_enrollments (T08), pelo marcador,
--           nunca por update manual.

create or replace function public.ob_block_stop_enrollments(
  p_block_id     uuid,
  p_campaign_ids uuid[],
  p_por          text
) returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_campanhas     jsonb;
  v_total_paradas int;
begin
  -- ---- valida ANTES de escrever qualquer coisa ----
  if p_block_id is null then
    raise exception 'ob_block_stop_enrollments: a empresa (p_block_id) e obrigatoria';
  end if;

  if p_campaign_ids is null or array_length(p_campaign_ids, 1) is null then
    raise exception 'ob_block_stop_enrollments: escolha ao menos uma campanha. Lista vazia nao significa "todas".';
  end if;

  if p_por is null or btrim(p_por) = '' then
    raise exception 'ob_block_stop_enrollments: informe quem esta pedindo a parada (p_por).';
  end if;

  if not exists (select 1 from block_company b where b.id = p_block_id) then
    raise exception 'ob_block_stop_enrollments: empresa % nao existe na lista de bloqueio', p_block_id;
  end if;

  -- ---- para, so onde foi mandado ----
  with pessoas as (
    select distinct o.id as lead_id
      from ob_leads o
      join block_company b on b.id = p_block_id
     where (b.domain_norm is not null
            and norm_domain(split_part(lower(o.email), '@', 2)) = b.domain_norm)
        or (norm_name(b.company_name) is not null
            and norm_name(o.company) = norm_name(b.company_name))
  ),
  upd as (
    update ob_enrollments e
       set status       = 'do_not_contact',
           error_reason = 'bloqueio:' || p_block_id::text,
           error_at     = now()
      from ob_campaigns c
     where c.id = e.campaign_id
       and e.campaign_id = any(p_campaign_ids)
       and e.campaign_id is distinct from '5edf6958-02a2-42b0-b51e-7165678b57bc'::uuid
       and c.status not in ('archived','completed')
       and e.status in ('enrolled','active','waiting','paused_sender','error')
       and e.lead_id in (select lead_id from pessoas)
    returning e.campaign_id
  ),
  agg as (
    select u.campaign_id, c.name as campaign_name, count(*)::int as paradas
      from upd u
      join ob_campaigns c on c.id = u.campaign_id
     group by 1, 2
  )
  select coalesce(
           jsonb_agg(
             jsonb_build_object(
               'campaign_id',   a.campaign_id,
               'campaign_name', a.campaign_name,
               'paradas',       a.paradas
             ) order by a.paradas desc, a.campaign_name
           ),
           '[]'::jsonb
         ),
         coalesce(sum(a.paradas), 0)::int
    into v_campanhas, v_total_paradas
    from agg a;

  -- ---- rastro de quem pediu (mesmo quando parou zero: registra que alguem rodou) ----
  update block_company
     set atualizado_por = p_por,
         last_update    = now()
   where id = p_block_id;

  return jsonb_build_object(
    'block_company_id', p_block_id,
    'total_paradas',    v_total_paradas,
    'campanhas',        v_campanhas
  );
end
$function$;

comment on function public.ob_block_stop_enrollments(uuid,uuid[],text) is
  'Para as matriculas das pessoas de uma empresa bloqueada, SOMENTE nas campanhas passadas em p_campaign_ids, marcando status=do_not_contact e error_reason=bloqueio:<id> (a chave de reversao da T08). Exige p_por. Nao toca em ob_leads. Talent Pool barrada no proprio where.';

-- O default do Supabase daria EXECUTE a PUBLIC (e portanto a anon). Nunca anon.
revoke all on function public.ob_block_stop_enrollments(uuid,uuid[],text) from public;
revoke all on function public.ob_block_stop_enrollments(uuid,uuid[],text) from anon;
grant execute on function public.ob_block_stop_enrollments(uuid,uuid[],text) to service_role, authenticated;
