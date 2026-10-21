-- =============================================================================
-- 013_ob_cx_screen.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 4.0 (prd-campanha-conexoes)
--
-- A TRIAGEM DETERMINISTICA: quem sai da rodada antes de gastar IA (RF-15/16/17).
--
--   ob_cx_linkedin_ident   - a chave de pessoa de uma URL de LinkedIn de ob_leads, pela
--                            normalizacao do MOTOR (ob_norm_linkedin) + a forma canonica
--                            da 3.0 (ob_cx_ident_canon). Nenhum normalizador novo: so
--                            tira o identificador de depois do /in/.
--   ob_cx_site_domain      - o dominio de um site, limpo (norm_domain + sem ?query/#/:porta).
--   ob_cx_block_match      - a regra de EMPRESA para quem nao tem lead (decisao 10):
--                            le block_company + norm_name/norm_domain direto, como o dono.
--   ob_cx_screen_verdicts  - o veredito por item, SEM escrever (a lista nominal da 5.0).
--   ob_cx_screen           - aplica o veredito, anda a rodada para 'triada', grava o evento.
--
-- NADA VIVO MUDA (decisao 10, contrato CX-10): ob_eng_lead_suppression e ob_lead_opt_out
-- sao CHAMADAS como estao. Item que tem lead em ob_leads (casado por linkedin_url) passa
-- pelo dono unico - opt-out, descadastro, nao-contatar, ja-respondeu e o casamento de
-- empresa pelo e-mail/empresa do LEAD, com a prioridade dele (#41) intacta.
-- O casamento de empresa existe agora em DOIS lugares (dono e ob_cx_block_match): quem os
-- mantem honestos e a suite de paridade 014. A segunda porta do dono fica como DIVIDA.
--
-- DECISOES DA 4.1 (Karime Kumagai, 14/10/2026 - contratos CX-42..CX-47 no README):
--   (a) A LUBY ENTRA NO block_company (motivo 'empresa do grupo'), nao numa regra propria
--       da triagem: vale para TODAS as campanhas e para a rotina v1. Por isso nao ha motivo
--       'luby' - colega e cortado como 'empresa_bloqueada'. A insercao esta no fim deste
--       arquivo (ja aplicada por execute_sql; idempotente).
--   (b) PRIORIDADE (uma pessoa conta UMA vez na contagem):
--         empresa_bloqueada > opt_out > ja_abordado_nesta_oferta > sem_empresa
--       - para quem tem lead, entre bloqueada e opt-out decide o DONO (ele devolve um so
--         motivo por lead); a ordem dele e a mesma.
--   (c) SEM EMPRESA depois do enriquecimento sai como sem_dado/'sem_empresa' (RF-10): sem
--       empresa, o bloqueio nao tem como casar e a nota nao tem o que afirmar. "Sem empresa"
--       e NENHUM nome (perfil nem pagina) em branco - nao norm_name nulo, que zeraria nome
--       escrito so em alfabeto nao latino.
--   (d) O SITE DA PAGINA DA EMPRESA TAMBEM BLOQUEIA: norm_domain(website) = domain_norm, nivel
--       'dominio' (certeza). Vale para TODOS os itens, com ou sem lead.
--   (e) Bounce de e-mail NAO corta (nao foi escolhido): o dono nao o olha, e bounce de e-mail
--       nao diz nada sobre o LinkedIn.
--
-- O QUE CORTA x O QUE MARCA:
--   corta (status 'suprimido'): empresa_bloqueada, opt_out, ja_abordado_nesta_oferta (RF-32,
--         CX-26: QUALQUER rodada da mesma offer_id que nao esteja abortada, com o item em
--         aprovado/copy_pronto/carregado - duas contas podem rodar a mesma oferta juntas).
--   corta (status 'sem_dado'): sem_empresa.
--   MARCA e nao corta (decisao 22, RF-17): ja_respondeu (os contatos mais quentes da rede) e
--         em_campanha (campanha + estado, matricula em andamento - a mesma definicao do
--         ob_block_scan_enrollments: enrolled/active/waiting/paused_sender/error em campanha
--         que nao esta archived/completed). A decisao e do usuario, linha a linha.
--   O corte POR NOTA nao e daqui (decisao 21): vive na 5.0.
--
-- REGRA DE EMPRESA, os dois lados (bloqueio-empresas.md par. 4):
--   * para TODO item: ob_cx_block_match sobre TODAS as empresas atuais do perfil (a principal e
--     cada experiencia sem fim / 'Present'): nome, nome da pagina (provavel) e site (certeza).
--   * para item COM lead: alem disso, o veredito do dono (dominio do e-mail do lead quando
--     ha e-mail; nome em ob_leads.company quando nao ha).
--   NUNCA block_company.name_norm: e NULL sempre que a empresa tem dominio (CX-11).
--
-- PRE-CONDICAO: o enriquecimento da rodada TERMINOU - nenhum run aberto (inclusive
-- inicio_incerto sem custo), nenhum item 'listado' sem perfil, nenhuma empresa a buscar.
-- Sem isso a triagem julgaria "sem empresa" quem so nao foi lido ainda. E, como a 3.0,
-- recusa rodada cuja ultima listagem teve queda suspeita (relistar_antes).
--
-- IDEMPOTENCIA E DETERMINISMO: so item 'listado' e julgado; o que ja saiu (inclusive
-- 'removido' pela revisao) nunca e reaberto. Marca nao e apagada: ja_respondeu so liga, e
-- em_campanha so e trocada por uma lista nao vazia (a foto do momento da triagem fica).
-- A contagem devolvida e da RODADA INTEIRA depois da triagem (a soma de por_motivo +
-- aprovados fecha com o total), entao rodar duas vezes devolve os mesmos numeros.
--
-- SUPRESSAO POR VALOR (review M3): ob_suppression 'linkedin_url' (chave ob_cx_linkedin_ident,
-- qualquer reason - a trava do ob_tick no LinkedIn) e 'domain' (site das empresas atuais e dominio
-- do e-mail dos leads; reason unsubscribe/complaint/manual). 'email' e do dono, por lead. -> opt_out.
-- LIMITE (review M1, CX-48): opt-out em lead SEM linkedin_url nao alcanca a pessoa da rede.
--
-- O ITEM GUARDA DE ONDE VEIO O CORTE (review M4): motivo_detalhe = {fonte perfil|lead,
-- block_company_id, nivel nome|dominio} | {fonte lead|supressao_linkedin_url|supressao_dominio} |
-- {round_id}. A lista nominal da 5.0 e ob_cx_round_items, nao o verdicts.
--
-- Fases aceitas: listada (rede inteira ja em cache - 2a oferta), enriquecendo, triada
-- (de novo). A partir de pontuada, fase_invalida: a 7.0 reconfere na carga (CX-09/CX-26).
--
-- ESTE ARQUIVO E O ESTADO ATUAL: v1 (migration ob_cx_screen_v1) + o review (016_ob_cx_screen_review.sql,
-- migrations ob_cx_screen_v2_review e ob_cx_screen_v2_verdicts). A verdicts da v1 ficou no banco
-- renomeada como ob_cx_screen_verdicts_v1_obsoleta (fechada), a apagar pelo SQL Editor.
-- =============================================================================

-- ------------------------------------------------------------------ chave de pessoa
-- A mesma normalizacao do motor (ob_norm_linkedin: protocolo, www, barra final, query,
-- ancora - e minusculas), e a forma canonica da 3.0 (ob_cx_ident_canon: %XX decodificado,
-- NFC). O que se acrescenta e so TIRAR o identificador de depois de 'linkedin.com/in/':
-- subdominio de idioma (br.linkedin.com) e sufixo de idioma (/in/x/pt) caem fora porque o
-- identificador vai ate a proxima barra. URL que nao e /in/ devolve NULL (nao casa).
create or replace function public.ob_cx_linkedin_ident(p_url text)
returns text
language sql immutable
set search_path = public, pg_temp
as $$
  select nullif(public.ob_cx_ident_canon(
           substring(public.ob_norm_linkedin(p_url) from '(?:^|\.)linkedin\.com/in/([^/]+)')), '')
$$;

alter table public.ob_cx_round_items add column if not exists motivo_detalhe jsonb;
alter table public.ob_cx_round_items add constraint ob_cx_round_items_motivo_detalhe_check
  check (motivo_detalhe is null or (jsonb_typeof(motivo_detalhe) = 'object' and char_length(motivo_detalhe::text) <= 512));
comment on column public.ob_cx_round_items.motivo_detalhe is
  'Tarefa 4.0: de onde veio o corte - {fonte, block_company_id, nivel} | {fonte} | {round_id}. Nunca nome de pessoa.';

-- ------------------------------------------------------------------ dominio do site
create or replace function public.ob_cx_site_domain(p text)
returns text
language sql immutable
set search_path = public, pg_temp
as $$
  select nullif(regexp_replace(coalesce(public.norm_domain(p), ''), '[?#:].*$', ''), '')
$$;

-- ------------------------------------------------------------------ regra de empresa
create or replace function public.ob_cx_block_match(p_names text[], p_website text default null)
returns table (block_company_id uuid, nivel text)
language sql stable
set search_path = public, pg_temp
as $$
  with entrada as (
    select array(select distinct s.n
                   from unnest(coalesce(p_names, '{}'::text[])) u(x)
                   cross join lateral (select public.norm_name(u.x) as n) s
                  where s.n is not null) as nomes,
           public.ob_cx_site_domain(p_website) as dominio
  ),
  casou as (
    -- NUNCA b.name_norm: e NULL sempre que a empresa tem dominio (CX-11) - o nivel
    -- "provavel" nunca casaria e a triagem diria que ninguem esta bloqueado.
    select b.id,
           case when b.domain_norm is not null and b.domain_norm = e.dominio then 'dominio' else 'nome' end as nivel
      from public.block_company b, entrada e
     where b.blocked
       and ((b.domain_norm is not null and b.domain_norm = e.dominio)
            or public.norm_name(b.company_name) = any (e.nomes))
  )
  select c.id, c.nivel from casou c order by (c.nivel = 'dominio') desc, c.id limit 1
$$;

-- ------------------------------------------------------------------ veredito
-- Nao escreve nada e so ve item 'listado' - por isso NAO e a lista nominal depois de gravar (essa
-- sai de ob_cx_round_items: status, motivo, motivo_detalhe). E NAO tem a pre-condicao da triagem:
-- antes do enriquecimento terminar, quem nao foi lido aparece como 'sem_empresa' (review m2).
create or replace function public.ob_cx_screen_verdicts(p_round_id uuid)
returns table (item_id uuid, public_identifier text, lead_ids uuid[], motivo text, motivo_detalhe jsonb,
               ja_respondeu boolean, em_campanha jsonb)
language sql stable
set search_path = public, pg_temp
as $$
  with it as materialized (
    select i.id, i.public_identifier, public.ob_cx_ident_canon(i.public_identifier) as k,
           p.company_name, p.company_slug, p.experience
      from public.ob_cx_round_items i
      left join public.ob_cx_profiles p on p.public_identifier = i.public_identifier
     where i.round_id = p_round_id and i.status = 'listado'
  ),
  -- M2: TODA empresa atual - a do perfil (currentPosition[0]) e cada experiencia sem fim ou
  -- com fim 'Present' -, com o nome e o site da pagina de cada uma.
  emp as materialized (
    select it.id as item_id, x.nome, c.name as page_name, c.website
      from it
      cross join lateral (
        select it.company_name, it.company_slug
        union all
        select e->>'empresa', nullif(btrim(e->>'empresa_slug'), '')
          from jsonb_array_elements(case when jsonb_typeof(it.experience) = 'array' then it.experience else '[]'::jsonb end) e
         where e->>'fim' is null or btrim(e->>'fim') ~* '^present$'
      ) x(nome, slug)
      left join public.ob_cx_companies c on c.company_slug = x.slug
  ),
  cur as (
    select emp.item_id,
           array_remove(array_agg(emp.nome) || array_agg(emp.page_name), null) as nomes,
           array_remove(array_agg(distinct public.ob_cx_site_domain(emp.website)), null) as sites,
           bool_or(nullif(btrim(coalesce(emp.nome, '')), '') is not null
                   or nullif(btrim(coalesce(emp.page_name, '')), '') is not null) as tem_empresa
      from emp group by emp.item_id
  ),
  -- regra de empresa pelo PERFIL: o melhor casamento entre os nomes e os sites (dominio ganha)
  bm as (
    select cur.item_id, m.block_company_id, m.nivel
      from cur
      cross join lateral (
        select z.block_company_id, z.nivel from (
          select b.block_company_id, b.nivel from public.ob_cx_block_match(cur.nomes, null) b
          union all
          select b.block_company_id, b.nivel
            from unnest(cur.sites) s(site)
            cross join lateral public.ob_cx_block_match(null, s.site) b
        ) z order by (z.nivel = 'dominio') desc, z.block_company_id limit 1) m
  ),
  -- a chave de cada lead calculada UMA vez (senao o planner pode avaliar a funcao por par)
  lk as materialized (
    select l.id as lead_id, public.ob_cx_linkedin_ident(l.linkedin_url) as k
      from public.ob_leads l
     where l.linkedin_url is not null
  ),
  ld as (
    select distinct it.id as item_id, lk.lead_id from it join lk on lk.k = it.k
  ),
  -- O DONO UNICO, chamado como esta (CX-10): um motivo por lead, na prioridade dele (#41).
  dono as (
    select s.lead_id, s.motivo
      from public.ob_eng_lead_suppression(array(select distinct ld.lead_id from ld)) s
  ),
  pi as (
    select ld.item_id,
           array_agg(distinct ld.lead_id) as lead_ids,
           coalesce(bool_or(d.motivo = 'empresa_bloqueada'), false) as bloq,
           coalesce(bool_or(d.motivo = 'opt_out'), false)           as opt,
           coalesce(bool_or(d.motivo = 'ja_respondeu'), false)      as resp
      from ld left join dono d on d.lead_id = ld.lead_id
     group by ld.item_id
  ),
  -- M4: QUAL empresa o dono bloqueou (so para mostrar): a mesma regra dele - dominio do e-mail
  -- quando ha e-mail, nome em ob_leads.company quando nao ha.
  ldx as (
    select distinct on (ld.item_id) ld.item_id, m.block_company_id, m.nivel
      from ld
      join dono d on d.lead_id = ld.lead_id and d.motivo = 'empresa_bloqueada'
      join public.ob_leads l on l.id = ld.lead_id
      cross join lateral public.ob_cx_block_match(
             case when nullif(lower(btrim(l.email)), '') is null then array[l.company] end,
             case when nullif(lower(btrim(l.email)), '') is not null then split_part(lower(btrim(l.email)), '@', 2) end) m
     order by ld.item_id, (m.nivel = 'dominio') desc, m.block_company_id
  ),
  -- M3: a lista de supressao do motor por VALOR (o 'email' e do dono, por lead).
  sup as (
    select it.id as item_id, 'supressao_linkedin_url' as fonte
      from it
      join public.ob_suppression s on s.type = 'linkedin_url' and public.ob_cx_linkedin_ident(s.value) = it.k
    union
    select cur.item_id, 'supressao_dominio'
      from cur
      join public.ob_suppression s
        on s.type = 'domain' and s.reason in ('unsubscribe','complaint','manual')
       and public.ob_cx_site_domain(s.value) = any (cur.sites)
    union
    select ld.item_id, 'supressao_dominio'
      from ld
      join public.ob_leads l on l.id = ld.lead_id
      join public.ob_suppression s
        on s.type = 'domain' and s.reason in ('unsubscribe','complaint','manual')
       and public.ob_cx_site_domain(s.value) = public.ob_cx_site_domain(split_part(lower(btrim(l.email)), '@', 2))
  ),
  supx as (
    select sup.item_id, min(sup.fonte) as fonte from sup group by sup.item_id
  ),
  -- em_campanha: matricula em andamento (a definicao do ob_block_scan_enrollments).
  camp as (
    select s.item_id, jsonb_agg(s.obj order by s.campanha, s.campaign_id, s.status_matricula) as em_campanha
      from (select distinct ld.item_id, c.id as campaign_id, c.name as campanha, e.status as status_matricula,
                   jsonb_build_object('campaign_id', c.id, 'campanha', c.name,
                                      'status_campanha', c.status, 'status_matricula', e.status) as obj
              from ld
              join public.ob_enrollments e on e.lead_id = ld.lead_id
              join public.ob_campaigns   c on c.id = e.campaign_id
             where e.status in ('enrolled','active','waiting','paused_sender','error')
               and c.status not in ('archived','completed')) s
     group by s.item_id
  ),
  -- RF-32 / CX-26: a mesma pessoa ja aprovada (ou adiante) em OUTRA rodada da mesma oferta
  -- que nao foi abortada - inclusive uma que roda ao mesmo tempo, por outra conta.
  outros as materialized (
    select public.ob_cx_ident_canon(o.public_identifier) as k, ro.id as round_id
      from public.ob_cx_round_items o
      join public.ob_cx_rounds ro on ro.id = o.round_id
     where ro.id <> p_round_id
       and ro.phase <> 'abortada'
       and ro.offer_id = (select r0.offer_id from public.ob_cx_rounds r0 where r0.id = p_round_id)
       and o.status in ('aprovado','copy_pronto','carregado')
  ),
  ab as (
    select it.id as item_id, min(o.round_id::text) as round_id
      from it join outros o on o.k = it.k group by it.id
  ),
  v as (
    select it.id, it.public_identifier, pi.lead_ids, bm.block_company_id as bm_id, bm.nivel as bm_nivel,
           ldx.block_company_id as ld_id, ldx.nivel as ld_nivel, supx.fonte as sup_fonte, ab.round_id as ab_round,
           case when coalesce(pi.bloq, false) or bm.item_id is not null then 'empresa_bloqueada'
                when coalesce(pi.opt, false) or supx.item_id is not null then 'opt_out'
                when ab.item_id is not null then 'ja_abordado_nesta_oferta'
                when not coalesce(cur.tem_empresa, false) then 'sem_empresa'
           end as motivo,
           coalesce(pi.opt, false) as opt_lead,
           coalesce(pi.resp, false) as resp,
           cm.em_campanha
      from it
      left join cur  on cur.item_id = it.id
      left join bm   on bm.item_id = it.id
      left join pi   on pi.item_id = it.id
      left join ldx  on ldx.item_id = it.id
      left join supx on supx.item_id = it.id
      left join ab   on ab.item_id = it.id
      left join camp cm on cm.item_id = it.id
  )
  select v.id, v.public_identifier, v.lead_ids, v.motivo,
         case v.motivo
           when 'empresa_bloqueada' then
             case when v.bm_id is not null
                  then jsonb_build_object('fonte', 'perfil', 'block_company_id', v.bm_id, 'nivel', v.bm_nivel)
                  else jsonb_strip_nulls(jsonb_build_object('fonte', 'lead', 'block_company_id', v.ld_id, 'nivel', v.ld_nivel)) end
           when 'opt_out' then jsonb_build_object('fonte', case when v.opt_lead then 'lead' else v.sup_fonte end)
           when 'ja_abordado_nesta_oferta' then jsonb_build_object('round_id', v.ab_round)
         end,
         v.resp,
         v.em_campanha
    from v
   order by v.id
$$;

-- ------------------------------------------------------------------ a triagem
create or replace function public.ob_cx_screen(
  p_round_id uuid,
  p_actor    text    default 'ob_cx_screen',
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round      public.ob_cx_rounds%rowtype;
  v_actor      text := btrim(coalesce(p_actor, ''));
  v_queda      boolean;
  v_runs       integer;
  v_sem_perfil integer;
  v_empresas   integer;
  v_ver        jsonb;
  v_res        jsonb;
  v_agora      jsonb;
  v_limites    jsonb;
  v_cortados   integer := 0;
  v_marcas     integer := 0;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem pediu a triagem' using errcode = '22023';
  end if;

  -- m7: so quem grava trava a rodada.
  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase not in ('listada','enriquecendo','triada') then
    raise exception 'fase_invalida: a triagem roda com a rodada em listada, enriquecendo ou triada (esta em %)', v_round.phase
      using errcode = '22023';
  end if;

  -- CX-33/N2: a mesma trava da 3.0 - a ultima listagem pode ter deixado gente que saiu da rede.
  select coalesce((data->>'queda_suspeita')::boolean, false) into v_queda
    from public.ob_cx_events where round_id = p_round_id and event_type = 'rede_listada'
   order by id desc limit 1;
  if coalesce(v_queda, false) then
    raise exception 'relistar_antes: a ultima listagem da rodada % teve queda suspeita - relistar antes da triagem', p_round_id
      using errcode = '22023';
  end if;

  -- O enriquecimento TERMINOU (a mesma conta do 'enriquecimento_concluido' da 3.0, mais o
  -- inicio_incerto ainda preso e a pessoa sem perfil). Sem empresa porque ninguem leu ainda
  -- nao e "sem empresa".
  select count(*) into v_runs from public.ob_cx_enrich_runs r
   where r.round_id = p_round_id
     and (r.status in ('iniciado','rodando','sucedido') or (r.error_code = 'inicio_incerto' and r.cost_usd is null));
  select count(*) into v_sem_perfil from public.ob_cx_round_items it
   where it.round_id = p_round_id and it.status = 'listado'
     and not exists (select 1 from public.ob_cx_profiles p where p.public_identifier = it.public_identifier);
  select count(*) into v_empresas from public.ob_cx_enrich_candidates(p_round_id, 'company');
  if v_runs > 0 or v_sem_perfil > 0 or v_empresas > 0 then
    raise exception 'enriquecimento_incompleto: % run(s) aberto(s), % pessoa(s) sem perfil, % empresa(s) a buscar - termine o enriquecimento antes da triagem',
      v_runs, v_sem_perfil, v_empresas using errcode = '22023';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('item_id', v.item_id, 'motivo', v.motivo, 'motivo_detalhe', v.motivo_detalhe,
                                               'ja_respondeu', v.ja_respondeu, 'em_campanha', v.em_campanha,
                                               'com_lead', v.lead_ids is not null) order by v.item_id), '[]'::jsonb)
    into v_ver
    from public.ob_cx_screen_verdicts(p_round_id) v;

  -- A rodada inteira como fica depois desta triagem (o mesmo numero em dry_run e gravando).
  with ver as (
    select * from jsonb_to_recordset(v_ver)
      as x(item_id uuid, motivo text, ja_respondeu boolean, em_campanha jsonb, com_lead boolean)
  ),
  fim as (
    select case when ver.motivo = 'sem_empresa' then 'sem_dado'
                when ver.motivo is not null      then 'suprimido'
                else it.status end                                   as status,
           coalesce(ver.motivo, it.motivo)                            as motivo,
           it.ja_respondeu or coalesce(ver.ja_respondeu, false)       as ja_resp,
           coalesce(ver.em_campanha, it.em_campanha)                  as em_camp
      from public.ob_cx_round_items it
      left join ver on ver.item_id = it.id
     where it.round_id = p_round_id
  )
  select jsonb_build_object(
           'total',      count(*),
           'aprovados',  count(*) filter (where f.status = 'listado'),
           'suprimidos', count(*) filter (where f.status = 'suprimido'),
           'sem_dado',   count(*) filter (where f.status = 'sem_dado'),
           'outros',     count(*) filter (where f.status not in ('listado','suprimido','sem_dado')),
           'por_motivo', coalesce((select jsonb_object_agg(m.motivo, m.n order by m.motivo)
                                     from (select f2.motivo, count(*) as n from fim f2
                                            where f2.status in ('suprimido','sem_dado') group by f2.motivo) m), '{}'::jsonb),
           'marcados', jsonb_build_object(
              'ja_respondeu', count(*) filter (where f.status = 'listado' and f.ja_resp),
              'em_campanha',  count(*) filter (where f.status = 'listado' and f.em_camp is not null),
              'total',        count(*) filter (where f.status = 'listado' and (f.ja_resp or f.em_camp is not null))))
    into v_res
    from fim f;

  select jsonb_build_object(
           'triados',  count(*),
           'cortados', count(*) filter (where x.motivo is not null),
           'com_lead', count(*) filter (where x.com_lead),
           'por_motivo', coalesce((select jsonb_object_agg(m.motivo, m.n order by m.motivo)
                                     from (select y.motivo, count(*) as n
                                             from jsonb_to_recordset(v_ver) as y(motivo text)
                                            where y.motivo is not null group by y.motivo) m), '{}'::jsonb))
    into v_agora
    from jsonb_to_recordset(v_ver) as x(motivo text, com_lead boolean);

  -- M1 (limite assumido, CX-48): opt-out gravado em lead SEM linkedin_url nao alcanca a pessoa
  -- da rede (conexao nao traz e-mail). O tamanho desse universo vai junto, para ninguem supor zero.
  select jsonb_build_object('leads_opt_out_sem_linkedin',
           (select count(*) from public.ob_leads l
             where l.linkedin_url is null and (l.do_not_contact or l.unsubscribed)))
    into v_limites;

  if not p_dry_run then
    update public.ob_cx_round_items it
       set status = case when x.motivo = 'sem_empresa' then 'sem_dado' else 'suprimido' end,
           motivo = x.motivo,
           motivo_detalhe = x.motivo_detalhe
      from jsonb_to_recordset(v_ver) as x(item_id uuid, motivo text, motivo_detalhe jsonb)
     where it.id = x.item_id and it.round_id = p_round_id and it.status = 'listado' and x.motivo is not null;
    get diagnostics v_cortados = row_count;

    -- Marca so liga / so troca por lista nao vazia: nunca apaga a de uma triagem anterior.
    update public.ob_cx_round_items it
       set ja_respondeu = it.ja_respondeu or x.ja_respondeu,
           em_campanha  = coalesce(x.em_campanha, it.em_campanha)
      from jsonb_to_recordset(v_ver) as x(item_id uuid, motivo text, ja_respondeu boolean, em_campanha jsonb)
     where it.id = x.item_id and it.round_id = p_round_id and it.status = 'listado' and x.motivo is null
       and ((x.ja_respondeu and not it.ja_respondeu)
            or (x.em_campanha is not null and x.em_campanha is distinct from it.em_campanha));
    get diagnostics v_marcas = row_count;

    if v_round.phase <> 'triada' then
      update public.ob_cx_rounds set phase = 'triada' where id = p_round_id;
    end if;

    -- Trilha: so numeros (nunca nome ou empresa de ninguem).
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, 'triada', 'triagem_concluida', v_actor,
            v_res || jsonb_build_object('fase_anterior', v_round.phase, 'agora', v_agora, 'limites', v_limites,
                                        'itens_cortados', v_cortados, 'marcas_gravadas', v_marcas));
  end if;

  return jsonb_build_object('dry_run', p_dry_run, 'round_id', p_round_id,
                            'fase', case when p_dry_run then v_round.phase else 'triada' end,
                            'fase_anterior', v_round.phase, 'agora', v_agora, 'limites', v_limites)
         || v_res;
end;
$$;

-- ------------------------------------------------------------------ permissoes
revoke all on function public.ob_cx_linkedin_ident(text) from public, anon, authenticated;
revoke all on function public.ob_cx_site_domain(text) from public, anon, authenticated;
revoke all on function public.ob_cx_block_match(text[], text) from public, anon, authenticated;
revoke all on function public.ob_cx_screen_verdicts(uuid) from public, anon, authenticated;
revoke all on function public.ob_cx_screen(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_screen(uuid, text, boolean) to service_role;

comment on function public.ob_cx_screen(uuid, text, boolean) is
  'Tarefa 4.0 de conexoes/: triagem deterministica (supressoes e marcas, sem nota). dry_run default true. Ver 013_ob_cx_screen.sql.';
comment on function public.ob_cx_block_match(text[], text) is
  'Regra de empresa da triagem para quem nao tem lead: block_company por nome normalizado ou dominio do site. Paridade com ob_eng_lead_suppression provada pela suite 014 (CX-10).';

-- =============================================================================
-- DADO (decisao 4.1-a): a propria Luby na lista de bloqueio, para TODAS as campanhas.
-- JA APLICADO por execute_sql em 14/10/2026 ~22:50 de Brasilia (15/10 01:50 UTC) (ids 3cc7dca6-... 'Luby' e 457a78ff-...
-- 'Luby US'); reaplicar nao faz nada (where not exists). 'Luby LLC' e 'Luby Software'
-- normalizam para 'luby'; 'Luby US' fica em linha propria porque norm_name da 'luby us'.
-- =============================================================================
insert into public.block_company (company_name, domain, motivo, market, blocked, origem, atualizado_por, nota)
select v.company_name, v.domain, 'empresa do grupo', v.market, true, 'manual', 'Karime Kumagai',
       'A própria Luby: colega não entra em campanha. Decisão da Karime na tarefa 4.0 de conexoes/ (14/10/2026) — vale para todas as campanhas e para a rotina v1.'
  from (values ('Luby', 'luby.com.br', 'br'), ('Luby US', null, 'us')) v(company_name, domain, market)
 where not exists (select 1 from public.block_company b
                    where (v.domain is not null and b.domain_norm = public.norm_domain(v.domain))
                       or public.norm_name(b.company_name) = public.norm_name(v.company_name));
