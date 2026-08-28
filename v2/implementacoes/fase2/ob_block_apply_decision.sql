-- ob_block_apply_decision(uuid,uuid,text): grava a decisao do usuario sobre UMA empresa do lote
-- (aplicado 28/08/2026)
-- Migracao M2c de 6 do pacote "lista de bloqueio" (plugins/tarefas/bloqueio-empresas/, T04).
--
-- Decisoes possiveis:
--   excluir_campanha  nao entra nesta campanha (a T05 filtra no enroll). Nao mexe em ob_leads.
--   nunca_contatar    marca do_not_contact no lead, com marcador de origem para permitir desfazer.
--   ignorar           so registra a escolha; nao tira ninguem, nao marca nada.
--
-- ⚠️ do_not_contact NAO e' rotulo passivo: o ob_tick vira a matricula para status='do_not_contact'
-- com next_run_at=NULL, e o ob_load_campaign pula o lead. Ou seja, 'nunca_contatar' PARA o envio
-- de verdade, em qualquer campanha em que a pessoa esteja, no proximo tick.
--
-- ⚠️ QUEM PEDIU OPT-OUT NAO PODE SER RESSUSCITADO. So marcamos lead que esta limpo
-- (do_not_contact = false) ou que ja e' nosso (_dnc_origem = 'block_company').
-- Um lead que ja esta do_not_contact por outro motivo - inclusive sem marcador nenhum -
-- NAO recebe _dnc_origem='block_company'; se recebesse, o ob_block_undo (T08) o liberaria
-- depois, e liberar um opt-out e' violacao de consentimento.
-- (Por isso NAO usamos o coalesce(...,'block_company') sugerido no PRD: ele adotaria
--  justamente os dnc sem marcador.)
--
-- O join lead<->staging e' o MESMO do ob_import_enroll (email_norm ou li_norm). Se divergir,
-- o enroll e a marcacao passam a falar de conjuntos diferentes.
--
-- Escopo: sempre restrito a p_job_id + p_block_id. Um where sem job_id marcaria gente de outros
-- lotes como "nunca contatar" - dano silencioso e dificil de achar.
--
-- Contadores do retorno sao o ESTADO FINAL (nao "linhas afetadas nesta rodada"), para que rodar
-- 2x devolva o mesmo numero.
--
-- Rollback: drop function public.ob_block_apply_decision(uuid,uuid,text);
--           leads ja marcados se desfazem pelo marcador via ob_block_undo (T08).

create or replace function public.ob_block_apply_decision(
  p_job_id   uuid,
  p_block_id uuid,
  p_decisao  text
) returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_linhas         int;
  v_leads_marcados int := 0;
begin
  if p_job_id is null or p_block_id is null then
    raise exception 'ob_block_apply_decision: job e empresa sao obrigatorios';
  end if;

  -- Valida o enum no plpgsql: nao confiar so no check da tabela.
  if p_decisao is null or p_decisao not in ('excluir_campanha','nunca_contatar','ignorar') then
    raise exception 'ob_block_apply_decision: decisao invalida "%". Use excluir_campanha, nunca_contatar ou ignorar', p_decisao;
  end if;

  if not exists (select 1 from block_company b where b.id = p_block_id) then
    raise exception 'ob_block_apply_decision: empresa % nao existe na lista de bloqueio', p_block_id;
  end if;

  if not exists (select 1 from ob_import_jobs j where j.id = p_job_id) then
    raise exception 'ob_block_apply_decision: job % nao existe', p_job_id;
  end if;

  -- 1) Grava a decisao nas linhas que a T03 ja carimbou. NAO refazer o join aqui:
  --    se os dois lados calcularem o casamento, eles podem discordar.
  update ob_import_staging s
     set block_decision = p_decisao
   where s.job_id           = p_job_id
     and s.block_company_id = p_block_id
     and s.block_decision is distinct from p_decisao;

  -- 2) So 'nunca_contatar' toca em ob_leads.
  if p_decisao = 'nunca_contatar' then
    update ob_leads o
       set do_not_contact = true,
           variables = coalesce(o.variables, '{}'::jsonb)
                       || jsonb_build_object(
                            '_dnc_origem',   'block_company',
                            '_dnc_block_id', p_block_id::text
                          )
     where (o.do_not_contact = false
            or o.variables->>'_dnc_origem' = 'block_company')   -- nunca adota dnc de terceiro
       and exists (
             select 1
               from ob_import_staging s
              where s.job_id           = p_job_id
                and s.block_company_id = p_block_id
                and s.is_valid
                and (
                     (s.email_norm is not null and s.email_norm <> '' and lower(o.email) = s.email_norm)
                  or (s.li_norm    is not null and s.li_norm    <> '' and o.linkedin_url = s.li_norm)
                )
           );
  end if;

  -- 3) Contadores de ESTADO FINAL (estaveis entre rodadas).
  select count(*)::int into v_linhas
    from ob_import_staging s
   where s.job_id           = p_job_id
     and s.block_company_id = p_block_id
     and s.block_decision   = p_decisao;

  if p_decisao = 'nunca_contatar' then
    select count(*)::int into v_leads_marcados
      from ob_leads o
     where o.do_not_contact
       and o.variables->>'_dnc_origem'   = 'block_company'
       and o.variables->>'_dnc_block_id' = p_block_id::text
       and exists (
             select 1
               from ob_import_staging s
              where s.job_id           = p_job_id
                and s.block_company_id = p_block_id
                and s.is_valid
                and (
                     (s.email_norm is not null and s.email_norm <> '' and lower(o.email) = s.email_norm)
                  or (s.li_norm    is not null and s.li_norm    <> '' and o.linkedin_url = s.li_norm)
                )
           );
  end if;

  return jsonb_build_object(
    'decisao',        p_decisao,
    'linhas',         v_linhas,
    'leads_marcados', v_leads_marcados
  );
end
$function$;

comment on function public.ob_block_apply_decision(uuid,uuid,text) is
  'Grava a decisao (excluir_campanha | nunca_contatar | ignorar) para UMA empresa bloqueada dentro de UM lote de ingestao. So nunca_contatar marca do_not_contact em ob_leads, sempre com _dnc_origem/_dnc_block_id, e nunca por cima de um do_not_contact de outra origem. Nao mexe em ob_enrollments nem em ob_campaigns.';

-- O default do Supabase daria EXECUTE a PUBLIC (e portanto a anon). Nunca anon.
revoke all on function public.ob_block_apply_decision(uuid,uuid,text) from public;
revoke all on function public.ob_block_apply_decision(uuid,uuid,text) from anon;
grant execute on function public.ob_block_apply_decision(uuid,uuid,text) to service_role, authenticated;
