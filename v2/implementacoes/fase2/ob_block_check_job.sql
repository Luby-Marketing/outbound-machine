-- ob_block_check_job(uuid): cruza um lote de ingestao com a lista de bloqueio (aplicado 28/08/2026)
-- Migracao M2b de 6 do pacote "lista de bloqueio" (plugins/tarefas/bloqueio-empresas/, T03).
--
-- O que faz: le o lote em ob_import_staging, acha quem pertence a empresa bloqueada, CARIMBA o
-- staging (block_company_id + block_match) e devolve o resumo AGREGADO POR EMPRESA. Nao decide
-- nada e nao para ninguem - a decisao e' da T04 (ob_block_apply_decision).
--
-- ⚠️ GOTCHA QUE JA CUSTOU CARO: usamos norm_name(b.company_name) CALCULADO NA HORA, nunca a coluna
-- gerada b.name_norm. name_norm e' `CASE WHEN norm_domain(domain) IS NULL THEN norm_name(company_name)
-- ELSE NULL END` - ou seja, fica NULL sempre que a empresa tem dominio: 52 das 54 linhas hoje.
-- Com name_norm o nivel "provavel" NUNCA casaria, e a funcao devolveria zero PARECENDO que ninguem
-- esta bloqueado. Zero silencioso e' pior que erro.
--
-- Dois niveis de casamento (uma linha de staging casa com no maximo UMA empresa):
--   dominio (certeza)  norm_domain(split_part(email_norm,'@',2)) = b.domain_norm   -> rank 1
--   nome    (provavel) norm_name(company)                        = norm_name(b.company_name) -> rank 2
-- Lead so de LinkedIn nao tem dominio: so casa por nome. Por isso o nivel existe.
--
-- Sem filtro de market de proposito: bloqueio vale nas duas verticais (market e' cadastro, nao escopo).
-- Nao vaza PII: o retorno e' agregado por empresa, nunca nome/e-mail de pessoa.
--
-- Rollback: drop function public.ob_block_check_job(uuid);
--           (o carimbo em staging e' inocuo enquanto a T05 nao existir)

create or replace function public.ob_block_check_job(p_job_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_existe        boolean;
  v_empresas      jsonb;
  v_total_pessoas int;
  v_total_empresas int;
begin
  if p_job_id is null then
    raise exception 'ob_block_check_job: p_job_id e obrigatorio';
  end if;

  -- Job inexistente tem que ser ERRO, nao zero silencioso: quem chama precisa
  -- distinguir "rodou e nao achou" de "rodou no lote errado".
  select exists(select 1 from ob_import_jobs j where j.id = p_job_id) into v_existe;
  if not v_existe then
    raise exception 'ob_block_check_job: job % nao existe', p_job_id;
  end if;

  -- 1) Carimba o staging. Idempotente: so escreve quando o valor muda.
  with alvo as (
    select s.id, s.email_norm, s.company
      from ob_import_staging s
     where s.job_id = p_job_id
       and s.is_valid
       and s.block_decision is null      -- decisao ja tomada nao reaparece
  ),
  casou as (
    select a.id as staging_id, b.id as block_company_id,
           1 as rank, 'dominio'::text as match, b.company_name
      from alvo a
      join block_company b
        on b.blocked
       and b.domain_norm is not null
       and b.domain_norm = norm_domain(split_part(a.email_norm, '@', 2))
    union all
    select a.id, b.id,
           2, 'nome', b.company_name
      from alvo a
      join block_company b
        on b.blocked
       and norm_name(b.company_name) is not null
       and norm_name(b.company_name) = norm_name(a.company)
  ),
  escolhido as (
    -- dominio ganha de nome; desempate estavel por company_name
    select distinct on (staging_id) staging_id, block_company_id, match
      from casou
     order by staging_id, rank, company_name
  )
  update ob_import_staging s
     set block_company_id = e.block_company_id,
         block_match      = e.match
    from escolhido e
   where s.id = e.staging_id
     and (s.block_company_id is distinct from e.block_company_id
       or s.block_match      is distinct from e.match);

  -- 2) Agrega por empresa. Uma empresa aparece UMA vez: se qualquer pessoa dela
  --    casou por dominio, a empresa e' reportada como 'dominio'.
  with agg as (
    select s.block_company_id,
           b.company_name,
           b.motivo,
           b.market,
           case when bool_or(s.block_match = 'dominio') then 'dominio' else 'nome' end as match,
           count(*)::int as pessoas
      from ob_import_staging s
      join block_company b on b.id = s.block_company_id
     where s.job_id = p_job_id
       and s.is_valid
       and s.block_decision is null
       and s.block_company_id is not null
     group by 1, 2, 3, 4
  )
  select coalesce(
           jsonb_agg(
             jsonb_build_object(
               'block_company_id', a.block_company_id,
               'company_name',     a.company_name,
               'motivo',           a.motivo,          -- null volta null: a skill mostra "nao informado"
               'market',           a.market,
               'match',            a.match,
               'pessoas',          a.pessoas
             )
             order by a.pessoas desc, a.company_name
           ),
           '[]'::jsonb
         ),
         coalesce(sum(a.pessoas), 0)::int,
         count(*)::int
    into v_empresas, v_total_pessoas, v_total_empresas
    from agg a;

  -- Nunca devolve null: [] e 0 sao respostas legitimas de "rodou e nao achou".
  return jsonb_build_object(
    'job_id',         p_job_id,
    'total_empresas', v_total_empresas,
    'total_pessoas',  v_total_pessoas,
    'empresas',       v_empresas
  );
end
$function$;

comment on function public.ob_block_check_job(uuid) is
  'Cruza o lote de ingestao (ob_import_staging) com a lista de bloqueio (block_company), carimba block_company_id/block_match no staging e devolve o resumo agregado por empresa. Nao decide nem para ninguem - isso e ob_block_apply_decision.';

-- O default do Supabase daria EXECUTE a PUBLIC (e portanto a anon). Nunca anon.
revoke all on function public.ob_block_check_job(uuid) from public;
revoke all on function public.ob_block_check_job(uuid) from anon;
grant execute on function public.ob_block_check_job(uuid) to service_role, authenticated;
