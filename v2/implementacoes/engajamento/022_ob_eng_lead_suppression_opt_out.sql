-- =============================================================================
-- 022_ob_eng_lead_suppression_opt_out.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 3.0
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- Contratos: #35 (fontes), #41 (prioridade), #53 (par simetrico), #84 e #111 (patch
-- conferido por md5)
--
-- A ob_eng_lead_suppression (rotina do v1, 009) passa a tirar o opt-out do dono
-- unico, ob_lead_opt_out (021). SO o predicado de opt-out muda:
--   - sai a coluna `opt_out` da CTE base, que so ele usava;
--   - sai a CTE `sup`, que so ele usava;
--   - a CTE `parou` vira uma chamada a ob_lead_opt_out(p_lead_ids).
-- Assinatura, atributos, grants, as CTEs de bloqueio e de resposta e a PRIORIDADE
-- (empresa_bloqueada > opt_out > ja_respondeu, #41) ficam como estavam. O resultado
-- tem de ser o mesmo para todo lead: a suite 022 compara, linha a linha, este corpo
-- com uma copia congelada do corpo de antes, num lote sintetico com toda combinacao
-- de motivos, nos leads das rotinas e em TODOS os leads de ob_leads.
--
-- ESTE ARQUIVO E A MIGRATION, e tem tres partes:
--   1. GUARDA. Recusa aplicar se o corpo vivo nao for o corpo de onde o patch foi
--      derivado (md5 normalizado 679718446b7b4d28d86d053153fc02d1, lido do banco em
--      2026-09-16 e igual ao do 009) nem o corpo novo. Um patch aplicado sobre um
--      corpo que mudou por fora apagaria a mudanca em silencio (#84). Recusa tambem
--      se os ATRIBUTOS vivos (security definer, volatilidade, search_path, retorno,
--      argumentos) nao forem os deste arquivo: o `create or replace` regrava todos,
--      e um `alter function` feito por fora sumiria do mesmo jeito.
--   2. O corpo novo, inteiro, com comentario e grants. E a referencia da
--      conferencia arquivo = banco (#111): a partir desta tarefa, a
--      ob_eng_lead_suppression viva e ESTA, nao a do 009.
--   3. PROVA, no fim, depois dos grants. Confere no banco que o corpo vivo e este
--      arquivo, que fora do predicado de opt-out ele e igual ao de antes, e que os
--      atributos e os grants sao os esperados. Se nao for, a migration inteira volta
--      atras.
-- Normalizacao (a mesma do #111): tira `--` ate o fim da linha e colapsa espaco.
-- Recorte "fora do predicado": no texto normalizado, apaga a coluna opt_out da base
-- e tudo entre o fim da CTE bloq e o inicio da CTE respondeu.
--
-- APLICADO em 2026-09-16 como ob_eng_lead_suppression_opt_out_v1. A conferencia de
-- atributos e de grants (na guarda e na prova) e a prova depois dos grants vieram do
-- review da 3.0 (m2): o texto aplicado conferia so o corpo. Corpo, comentario e grants
-- sao os mesmos do texto aplicado. As duas partes novas foram rodadas contra o banco
-- no mesmo dia, sem escrever nada, e passaram.
--
-- Aplicar em banco novo: 009, depois 021, depois este.
-- =============================================================================

-- 1. GUARDA ------------------------------------------------------------------
do $guarda$
declare
  c_antes  constant text := '679718446b7b4d28d86d053153fc02d1';
  c_depois constant text := 'b9fc849155a062b4bbaf8b51bc636561';
  v_nmd5 text;
  v_atributos text;
begin
  if to_regprocedure('public.ob_lead_opt_out(uuid[])') is null then
    raise exception 'ob_eng_lead_suppression_opt_out: ob_lead_opt_out(uuid[]) nao existe; aplique a 021 antes';
  end if;

  select md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g'))),
         format('secdef=%s volatil=%s config=%s retorno=%s args=%s', p.prosecdef, p.provolatile,
                p.proconfig, pg_get_function_result(p.oid), pg_get_function_arguments(p.oid))
    into v_nmd5, v_atributos
    from pg_proc p
   where p.oid = 'public.ob_eng_lead_suppression(uuid[])'::regprocedure;

  if v_nmd5 is distinct from c_antes and v_nmd5 is distinct from c_depois then
    raise exception 'ob_eng_lead_suppression_opt_out: o corpo vivo divergiu (md5 normalizado %). O patch foi derivado do corpo %. Releia o banco e refaca o patch.',
      v_nmd5, c_antes;
  end if;

  if v_atributos is distinct from
     'secdef=t volatil=s config={search_path=public} retorno=TABLE(lead_id uuid, motivo text) args=p_lead_ids uuid[]' then
    raise exception 'ob_eng_lead_suppression_opt_out: os atributos vivos divergiram (%). O create or replace os regravaria; releia o banco antes.',
      v_atributos;
  end if;
end $guarda$;

-- 2. O CORPO NOVO -------------------------------------------------------------
create or replace function public.ob_eng_lead_suppression(p_lead_ids uuid[])
returns table (lead_id uuid, motivo text)
language sql
stable
security definer
set search_path to 'public'
as $$
  with base as (
    select l.id,
           nullif(lower(btrim(l.email)), '') as email_norm,
           public.norm_domain(split_part(lower(btrim(l.email)), '@', 2)) as email_dom,
           public.norm_name(l.company) as comp_norm
      from public.ob_leads l
     where l.id = any(p_lead_ids)
  ),
  bc as (
    -- NUNCA use a coluna gerada block_company.name_norm: ela e NULL sempre que a
    -- empresa tem dominio (52 de 54), entao o nivel "provavel" nunca casaria e a
    -- consulta devolveria zero PARECENDO que ninguem esta bloqueado.
    select public.norm_name(company_name) as nome_norm, domain_norm
      from public.block_company where blocked
  ),
  bloq as (
    -- os dois niveis da secao 4 de bloqueio-empresas.md: com e-mail casa por
    -- DOMINIO (certeza), sem e-mail casa por NOME (provavel).
    select b.id as lead_id from base b join bc on bc.domain_norm = b.email_dom
     where b.email_norm is not null
    union
    select b.id from base b join bc on bc.nome_norm = b.comp_norm
     where b.email_norm is null
  ),
  parou as (
    -- UM dono so (tarefa 3.0): as quatro fontes do contrato #35 moram em
    -- ob_lead_opt_out, que os passos de engajamento da cadencia tambem chamam. Assim
    -- a rotina e o passo nunca discordam sobre quem pediu para parar. A PRIORIDADE
    -- entre os motivos continua sendo desta funcao (select final, #41).
    select o.lead_id from public.ob_lead_opt_out(p_lead_ids) as o(lead_id)
  ),
  respondeu as (
    -- TRES fontes (contrato #35). messages_received.lead_id e TEXT e boa parte
    -- das linhas nem e uuid: o cast tem de ser b.id::text, nunca m.lead_id::uuid,
    -- que estoura com 22P02 (contrato #34).
    select b.id as lead_id
      from base b join public.ob_activities ac on ac.lead_id = b.id
     where ac.event_type in ('enrollment_stopped_reply', 'reply_received_no_stop')
    union
    select b.id
      from base b join public.ob_enrollments en on en.lead_id = b.id
     where en.status = 'replied'
    union
    select b.id
      from base b join public.messages_received m on m.lead_id = b.id::text
     where coalesce(m.reply_type, '') not in ('auto_reply', 'bounce_report')
  )
  -- mesma prioridade da 5.0 (contrato #41): bloqueio > opt-out > respondeu.
  select b.id,
         case when bl.lead_id is not null then 'empresa_bloqueada'
              when pa.lead_id is not null then 'opt_out'
              else 'ja_respondeu'
         end
    from base b
    left join bloq      bl on bl.lead_id = b.id
    left join parou     pa on pa.lead_id = b.id
    left join respondeu rp on rp.lead_id = b.id
   where bl.lead_id is not null or pa.lead_id is not null or rp.lead_id is not null;
$$;

comment on function public.ob_eng_lead_suppression(uuid[]) is
'RF-09 em runtime: dado um lote de leads, devolve quem NAO pode ser engajado e por que (prioridade empresa_bloqueada > opt_out > ja_respondeu, contrato #41). O opt-out vem de ob_lead_opt_out, o dono unico das quatro fontes do contrato #35 (tarefa 3.0 de prd-comentarios-linkedin); bloqueio e resposta continuam aqui. GUARDAS CONTRA DIVERGENCIA: a asercao 77 da suite 009 roda o MESMO lote pela ob_eng_load_targets (dry-run) e por esta funcao e exige contagem igual nos tres motivos; a 28 da 021 compara o opt-out da carga com o do dono; a 022 compara esta funcao, linha a linha, com o corpo anterior ao patch. Mexeu em um lado, tem de mexer no outro.';

revoke all on function public.ob_eng_lead_suppression(uuid[]) from public, anon, authenticated;
grant execute on function public.ob_eng_lead_suppression(uuid[]) to service_role;

-- 3. PROVA (no fim, depois dos grants) ----------------------------------------
do $prova$
declare
  c_depois constant text := 'b9fc849155a062b4bbaf8b51bc636561';
  c_fora   constant text := '656c58f6d49f3627165b6a443efee28c';
  c_proc   constant regprocedure := 'public.ob_eng_lead_suppression(uuid[])'::regprocedure;
  v_norm text; v_fora text; v_chamadas int; v_atributos text;
begin
  select btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')),
         format('secdef=%s volatil=%s config=%s retorno=%s args=%s', p.prosecdef, p.provolatile,
                p.proconfig, pg_get_function_result(p.oid), pg_get_function_arguments(p.oid))
    into v_norm, v_atributos
    from pg_proc p
   where p.oid = c_proc;

  v_fora := md5(regexp_replace(
              replace(v_norm, '(l.do_not_contact or l.unsubscribed) as opt_out, ', ''),
              '(where b\.email_norm is null \), ).*?(respondeu as \()', '\1\2'));
  select count(*) into v_chamadas from regexp_matches(v_norm, 'public\.ob_lead_opt_out\(', 'g');

  if md5(v_norm) <> c_depois then
    raise exception 'ob_eng_lead_suppression_opt_out: o corpo gravado (md5 normalizado %) nao e o deste arquivo (%)',
      md5(v_norm), c_depois;
  end if;
  if v_fora <> c_fora then
    raise exception 'ob_eng_lead_suppression_opt_out: fora do predicado de opt-out o corpo mudou (md5 do recorte % <> %)',
      v_fora, c_fora;
  end if;
  if v_chamadas <> 1 then
    raise exception 'ob_eng_lead_suppression_opt_out: esperava 1 chamada a ob_lead_opt_out, achou %', v_chamadas;
  end if;
  if v_atributos is distinct from
     'secdef=t volatil=s config={search_path=public} retorno=TABLE(lead_id uuid, motivo text) args=p_lead_ids uuid[]' then
    raise exception 'ob_eng_lead_suppression_opt_out: os atributos gravados nao sao os deste arquivo (%)', v_atributos;
  end if;
  if not has_function_privilege('service_role', c_proc, 'EXECUTE')
     or has_function_privilege('anon', c_proc, 'EXECUTE')
     or has_function_privilege('authenticated', c_proc, 'EXECUTE')
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) a where p.oid = c_proc and a.grantee = 0) then
    raise exception 'ob_eng_lead_suppression_opt_out: grants fora do contrato #117 (so service_role executa)';
  end if;
end $prova$;
