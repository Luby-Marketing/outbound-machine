-- ob_import_enroll: passa a respeitar a decisao de bloqueio (aplicado 28/08/2026)
-- Migracao M2d de 6 do pacote "lista de bloqueio" (plugins/tarefas/bloqueio-empresas/, T05).
--
-- A mudanca e' UMA LINHA no where:
--     and coalesce(s.block_decision,'') not in ('excluir_campanha','nunca_contatar')
-- Todo o resto e' identico a definicao anterior.
--
-- ⛔ ASSINATURA CONGELADA. A edge ob-ingest-leads chama esta funcao em producao por parametro
-- nomeado (p_job_id, p_campaign_id, p_dry_run) e le a chave `load_result` do retorno. Mudar nome,
-- parametros, tipo de retorno ou chaves do JSON quebra a ingestao de TODAS as campanhas ao vivo.
-- A edge NAO foi republicada nesta migracao.
--
-- Quem continua entrando: block_decision null (o caso normal - ninguem bloqueado) e 'ignorar'.
-- Quem fica de fora: 'excluir_campanha' e 'nunca_contatar'.
-- 'nunca_contatar' fica coberto DUAS vezes de proposito: aqui, e no ob_load_campaign, que ja pula
-- lead com do_not_contact. Redundancia deliberada - sao dois caminhos independentes de entrada.
--
-- Rollback: reaplicar a definicao anterior (sem a linha do block_decision), preservada em
--           scratchpad/ROLLBACK-ob_import_enroll-antes-T05.sql e transcrita na T05.

CREATE OR REPLACE FUNCTION public.ob_import_enroll(p_job_id uuid, p_campaign_id uuid, p_dry_run boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_ids uuid[]; v_res jsonb;
begin
  select coalesce(array_agg(distinct o.id), '{}') into v_ids
  from ob_import_staging s
  join ob_leads o on (
       (s.email_norm is not null and s.email_norm <> '' and lower(o.email) = s.email_norm)
    or (s.li_norm    is not null and s.li_norm    <> '' and o.linkedin_url  = s.li_norm)
  )
  where s.job_id = p_job_id and s.is_valid
    and coalesce(s.block_decision,'') not in ('excluir_campanha','nunca_contatar');

  v_res := ob_load_campaign(p_campaign_id, v_ids, p_dry_run);
  return jsonb_build_object('lead_ids_matched', coalesce(array_length(v_ids, 1), 0), 'load_result', v_res);
end $function$;
