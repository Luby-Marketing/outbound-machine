-- =============================================================================
-- 031_ob_cx_build_review.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 7.0 (prd-campanha-conexoes) - TRATAMENTO DO REVIEW
-- (07_task_review.md, APROVADO COM RESSALVAS). Delta sobre 029/030: os corpos abaixo sao o ESTADO ATUAL de
-- ob_cx_status, ob_cx_build_campaign_exec e ob_cx_build_campaign; os arquivos 029/030 ficam como a v1.
--
-- M1/M2 - a supressao e o bloqueio eram conferidos UMA vez, na construcao. Agora:
--   ob_cx_carga_vetos(round)   - a regra unica de veto para quem ja passou da triagem (itens copy_pronto/carregado):
--                                bloqueio de empresa (a mesma ob_cx_block_match da triagem, sobre TODAS as empresas
--                                atuais do perfil + site, mais o veredito do dono por lead), opt-out (o dono
--                                ob_eng_lead_suppression sobre TODOS os leads da pessoa - os antigos e o proprio da
--                                feature) e ob_suppression por valor (linkedin_url pela chave canonica, domain).
--                                Diz tambem se o opt-out e 'explicito' (marca do_not_contact/unsubscribed num lead, ou
--                                linha em ob_suppression) ou 'inferido' (so pela matricula/evento - que o ob_tick
--                                tambem grava para BOUNCE, review m1).
--   ob_cx_build_campaign_exec  - usa os vetos no plano: empresa bloqueada sai 'suprimido'/'empresa_bloqueada'
--                                {fonte: carga}, sem lead (M2); opt-out vira lead do_not_contact e so o EXPLICITO grava
--                                linha permanente em ob_suppression (m1). Prioridade do CX-43: empresa > opt-out >
--                                ja_abordado.
--   ob_cx_recheck(round)       - SO LEITURA: os mesmos vetos contra os itens ja carregados com matricula em voo (ou
--                                copy_pronto antes da construcao). A skill (8.0) NAO oferece ativar com a_parar > 0.
--   ob_cx_sync_supressao(round, actor, dry_run DEFAULT true) - propaga o opt-out para o lead PROPRIO da feature
--                                (do_not_contact; linha em ob_suppression se explicito; item 'suprimido'
--                                {fonte: sincronizacao}). Escreve SO nas linhas que a feature criou (lead_id de
--                                ob_cx_round_items). Empresa bloqueada NAO e escrita aqui: parar e o /bloqueio
--                                (ob_block_stop_enrollments), decisao da dona. Quem chama: a skill antes de ativar e
--                                entre as mensagens; o cron que a chamaria sozinho esta PROPOSTO, nao instalado
--                                (032_ob_cx_sync_cron.proposta.sql).
-- m3 - trava TODAS as rodadas da oferta (inclusive a propria) numa instrucao so, em ordem de id, e so entao rele a
--      propria: duas construcoes da mesma oferta ao mesmo tempo esperam uma pela outra em vez de 40P01.
-- m4 - gravar com o autor default ('ob_cx_build_campaign') e recusado: autor_obrigatorio (quem disse "sim").
-- m5 - ob_cx_status: "em outra campanha" agora tambem AO VIVO (a definicao do CX-43, sem a propria campanha), a
--      estimativa conta as mensagens que FALTAM (por matricula em voo), e o resumo traz a reconferencia (M1/M2).
-- Desempenho: ob_cx_leads_da_pessoa (secao 0) acha os leads de cada pessoa sem calcular a chave canonica do pool
--      inteiro (1,5 s por passada); os vetos e o status a usam.
-- LGPD: nenhuma destas funcoes devolve nome de pessoa nem texto de mensagem.
--
-- Aplicada como ob_cx_build_review_v1 (sem a secao 0) e de novo como ob_cx_build_review_v1b_rapido (este arquivo
-- inteiro; o md5 de schema_migrations e o do disco).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) os leads de cada pessoa, pela chave canonica (CX-45), sem pagar a chave para o pool inteiro
-- -----------------------------------------------------------------------------
-- Calcular ob_cx_linkedin_ident nos 12,8 mil leads com URL custa ~1,5 s por passada (medido 15/10). O atalho: o
-- identificador em texto (o trecho depois de /in/, minusculo) casa direto quando e ASCII simples; so quem tem %XX,
-- acento ou outro caractere (186 leads em 15/10) passa pela chave canonica. Em todo caso a igualdade final e pela
-- CHAVE CANONICA - o atalho so escolhe os candidatos. Que ele nao perde ninguem esta provado sobre o pool inteiro
-- (0 de 12.829 leads com chave fora dos candidatos; asercao 27 da suite 030).
create or replace function public.ob_cx_leads_da_pessoa(p_keys text[])
returns table (k text, lead_id uuid, do_not_contact boolean, unsubscribed boolean)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with lk as materialized (
    select l.id, l.do_not_contact, l.unsubscribed, l.linkedin_url,
           lower(substring(l.linkedin_url from '/in/([^/?#]+)')) as raw
      from public.ob_leads l
     where l.linkedin_url ilike '%/in/%'
  ),
  cand as (
    select lk.id, lk.do_not_contact, lk.unsubscribed, lk.linkedin_url
      from lk join (select distinct u.k from unnest(p_keys) u(k)) u on u.k = lk.raw
    union
    select lk.id, lk.do_not_contact, lk.unsubscribed, lk.linkedin_url
      from lk where lk.raw ~ '[^a-z0-9_.-]'
  )
  select x.k, cand.id, cand.do_not_contact, cand.unsubscribed
    from cand
    cross join lateral (select public.ob_cx_linkedin_ident(cand.linkedin_url) as k) x
   where x.k = any (p_keys);
$$;

comment on function public.ob_cx_leads_da_pessoa(text[]) is
  'Tarefa 7.0 de conexoes (review): os leads do pool cuja chave canonica (ob_cx_linkedin_ident) esta em p_keys - com atalho pelo texto do identificador, provado sem perda sobre o pool inteiro.';

-- -----------------------------------------------------------------------------
-- 1) a regra de veto da carga (e da reconferencia)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_carga_vetos(p_round_id uuid)
returns table (item_id uuid, public_identifier text, motivo text, detalhe jsonb, unsub boolean)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with it as materialized (
    select i.id, i.public_identifier, public.ob_cx_ident_canon(i.public_identifier) as k,
           p.company_name, p.company_slug, p.experience
      from public.ob_cx_round_items i
      left join public.ob_cx_profiles p on p.public_identifier = i.public_identifier
     where i.round_id = p_round_id and i.status in ('copy_pronto', 'carregado')
  ),
  -- toda empresa atual (a do perfil e cada experiencia sem fim ou 'Present'), com nome e site da pagina - a regra da 4.0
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
           array_remove(array_agg(distinct public.ob_cx_site_domain(emp.website)), null) as sites
      from emp group by emp.item_id
  ),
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
  -- TODOS os leads da pessoa, inclusive o proprio da feature (pela chave canonica, com o atalho de 0)
  lk as materialized (
    select p.k, p.lead_id, p.do_not_contact, p.unsubscribed
      from public.ob_cx_leads_da_pessoa(array(select distinct it.k from it)) p
  ),
  ld as (
    select distinct it.id as item_id, lk.lead_id, lk.do_not_contact, lk.unsubscribed from it join lk on lk.k = it.k
  ),
  dono as (
    select s.lead_id, s.motivo
      from public.ob_eng_lead_suppression(array(select distinct ld.lead_id from ld)) s
  ),
  pi as (
    select ld.item_id,
           coalesce(bool_or(d.motivo = 'empresa_bloqueada'), false) as bloq,
           coalesce(bool_or(d.motivo = 'opt_out'), false)           as opt,
           bool_or(ld.do_not_contact or ld.unsubscribed)            as marca,
           bool_or(ld.unsubscribed)                                 as unsub
      from ld left join dono d on d.lead_id = ld.lead_id
     group by ld.item_id
  ),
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
  sup as (
    select it.id as item_id, 'supressao_linkedin_url' as fonte
      from it
      join public.ob_suppression s on s.type = 'linkedin_url' and public.ob_cx_linkedin_ident(s.value) = it.k
    union
    select cur.item_id, 'supressao_dominio'
      from cur
      join public.ob_suppression s
        on s.type = 'domain' and s.reason in ('unsubscribe', 'complaint', 'manual')
       and public.ob_cx_site_domain(s.value) = any (cur.sites)
  ),
  supx as (
    select sup.item_id, min(sup.fonte) as fonte from sup group by sup.item_id
  )
  select it.id, it.public_identifier,
         case when coalesce(pi.bloq, false) or bm.item_id is not null then 'empresa_bloqueada' else 'opt_out' end,
         case when coalesce(pi.bloq, false) or bm.item_id is not null then
                case when bm.item_id is not null
                     then jsonb_build_object('fonte', 'perfil', 'block_company_id', bm.block_company_id, 'nivel', bm.nivel)
                     else jsonb_strip_nulls(jsonb_build_object('fonte', 'lead', 'block_company_id', ldx.block_company_id, 'nivel', ldx.nivel)) end
              else jsonb_build_object('fonte', case when coalesce(pi.opt, false) then 'lead' else supx.fonte end,
                                      'marca', case when coalesce(pi.marca, false) or supx.item_id is not null
                                                    then 'explicita' else 'inferida' end) end,
         coalesce(pi.unsub, false)
    from it
    left join bm   on bm.item_id = it.id
    left join pi   on pi.item_id = it.id
    left join ldx  on ldx.item_id = it.id
    left join supx on supx.item_id = it.id
   where coalesce(pi.bloq, false) or bm.item_id is not null or coalesce(pi.opt, false) or supx.item_id is not null;
$$;

comment on function public.ob_cx_carga_vetos(uuid) is
  'Tarefa 7.0 de conexoes (review M1/M2): quem, entre os itens copy_pronto/carregado, esta vetado AGORA - empresa bloqueada (regra da triagem) ou opt-out (dono + ob_suppression), com marca explicita/inferida. Sem nome, sem texto.';

-- -----------------------------------------------------------------------------
-- 2) a reconferencia (so leitura)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_recheck(p_round_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_round public.ob_cx_rounds%rowtype;
  v_res   jsonb;
begin
  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;

  with v as (
    select x.item_id, x.motivo, x.detalhe, x.unsub, it.lead_id, it.status,
           case when it.status = 'copy_pronto' then true
                else exists (select 1 from public.ob_enrollments e
                              where e.lead_id = it.lead_id and e.campaign_id = v_round.campaign_id
                                and e.status in ('enrolled', 'active', 'waiting', 'paused_sender', 'error')) end as em_voo
      from public.ob_cx_carga_vetos(p_round_id) x
      join public.ob_cx_round_items it on it.id = x.item_id
  )
  select jsonb_build_object(
           'round_id', p_round_id,
           'campaign_id', v_round.campaign_id,
           'conferidos', (select count(*) from public.ob_cx_round_items
                           where round_id = p_round_id and status in ('copy_pronto', 'carregado')),
           'a_parar', count(*) filter (where v.em_voo),
           'sincronizaveis', count(*) filter (where v.em_voo and v.motivo = 'opt_out' and v.status = 'carregado'),
           'pendentes_de_bloqueio', count(*) filter (where v.em_voo and v.motivo = 'empresa_bloqueada'),
           'por_motivo', coalesce((select jsonb_object_agg(y.motivo, y.n)
                                     from (select v2.motivo, count(*) as n from v v2 where v2.em_voo group by 1) y), '{}'::jsonb),
           'itens', coalesce(jsonb_agg(jsonb_build_object('item_id', v.item_id, 'lead_id', v.lead_id, 'status', v.status,
                                                          'motivo', v.motivo, 'detalhe', v.detalhe, 'unsub', v.unsub)
                                       order by v.item_id) filter (where v.em_voo), '[]'::jsonb))
    into v_res
    from v;
  return v_res;
end;
$$;

comment on function public.ob_cx_recheck(uuid) is
  'Tarefa 7.0 de conexoes (review M1/M2), SO LEITURA: os vetos de agora contra quem esta na lista (copy_pronto) ou carregado com matricula em voo. a_parar > 0 = nao ativar. Sem nome, sem texto.';

-- -----------------------------------------------------------------------------
-- 3) a sincronizacao do opt-out (so nos leads da feature)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_sync_supressao(
  p_round_id uuid, p_actor text default 'ob_cx_sync_supressao', p_dry_run boolean default true)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_actor text := btrim(coalesce(p_actor, ''));
  v_round public.ob_cx_rounds%rowtype;
  v_chk   jsonb;
  v_it    jsonb;
  v_url   text;
  v_n     int := 0;
  v_supr  int := 0;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem sincroniza' using errcode = '22023';
  end if;
  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.campaign_id is null then
    raise exception 'sem_campanha: a rodada % ainda nao tem campanha - antes dela, a construcao ja aplica os vetos', p_round_id
      using errcode = '22023';
  end if;

  v_chk := public.ob_cx_recheck(p_round_id);
  if not p_dry_run then
    for v_it in select e from jsonb_array_elements(v_chk->'itens') e
                 where e->>'motivo' = 'opt_out' and e->>'status' = 'carregado' loop
      update public.ob_leads
         set do_not_contact = true, unsubscribed = unsubscribed or coalesce((v_it->>'unsub')::boolean, false), updated_at = now()
       where id = (v_it->>'lead_id')::uuid
      returning linkedin_url into v_url;
      if v_it->'detalhe'->>'marca' = 'explicita' and v_url is not null then
        insert into public.ob_suppression (type, value, reason)
        values ('linkedin_url', lower(btrim(v_url)), case when (v_it->>'unsub')::boolean then 'unsubscribe' else 'manual' end)
        on conflict (type, value) do nothing;
        v_supr := v_supr + 1;
      end if;
      update public.ob_cx_round_items
         set status = 'suprimido', motivo = 'opt_out',
             motivo_detalhe = jsonb_build_object('fonte', 'sincronizacao', 'origem', v_it->'detalhe'->>'fonte',
                                                 'marca', v_it->'detalhe'->>'marca', 'copy_aprovado_em', copy_aprovado_em),
             copy_md5 = null, copy_aprovado_em = null, updated_at = now()
       where id = (v_it->>'item_id')::uuid and status = 'carregado';
      v_n := v_n + 1;
    end loop;
    if v_n > 0 then
      insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
      values (p_round_id, v_round.phase, 'supressao_sincronizada', v_actor,
              jsonb_build_object('marcados', v_n, 'linhas_ob_suppression', v_supr,
                                 'pendentes_de_bloqueio', (v_chk->>'pendentes_de_bloqueio')::int));
    end if;
  end if;

  return jsonb_build_object(
    'dry_run', p_dry_run, 'round_id', p_round_id, 'campaign_id', v_round.campaign_id,
    'a_marcar', (v_chk->>'sincronizaveis')::int, 'marcados', v_n,
    'pendentes_de_bloqueio', (v_chk->>'pendentes_de_bloqueio')::int,
    'aviso', case when (v_chk->>'pendentes_de_bloqueio')::int > 0
                  then 'ha pessoa de empresa bloqueada na campanha: parar e pelo /bloqueio (decisao da dona), nao por aqui' end);
end;
$$;

comment on function public.ob_cx_sync_supressao(uuid, text, boolean) is
  'Tarefa 7.0 de conexoes (review M1): propaga o opt-out de agora para o lead PROPRIO da feature (do_not_contact, ob_suppression se explicito, item suprimido). dry_run DEFAULT true. Empresa bloqueada fica com o /bloqueio.';

-- -----------------------------------------------------------------------------
-- 4) o executor, com os vetos no plano (M2, m1) e a trava unica (m3)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_build_campaign_exec(
  p_round_id uuid, p_cadencia jsonb, p_nome text, p_actor text, p_simulacao boolean)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round     public.ob_cx_rounds%rowtype;
  v_snd       public.li_senders%rowtype;
  v_mc        public.li_market_config%rowtype;
  v_offer     text;
  v_nome      text := btrim(coalesce(p_nome, ''));
  v_actor     text := btrim(coalesce(p_actor, ''));
  v_prefix    text;
  v_toques    int;
  v_int       int[];
  v_lim_over  int;
  v_k         text;
  v_n         int;
  v_i         int;
  v_chave     text;
  v_tpl       text;
  v_motivo    text;
  v_maior     int[];
  v_limite    int[];
  v_itens     int;
  v_ruins     int;
  v_cid       uuid;
  v_seq       uuid;
  v_ord       int;
  v_steps     jsonb := '[]';
  v_plano     jsonb;
  v_p         jsonb;
  v_lead      uuid;
  v_vars      jsonb;
  v_leads     uuid[] := '{}';
  v_n_supr    int := 0;
  v_n_conf    int := 0;
  v_n_blq     int := 0;
  v_esperado  int;
  v_dry       jsonb;
  v_real      jsonb;
  v_cf        jsonb;
  v_passo     jsonb;
  v_falhas    text[] := '{}';
  v_url       text;
begin
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem constroi a campanha' using errcode = '22023';
  end if;

  -- m3: TODAS as rodadas da oferta (inclusive a propria) numa instrucao so, em ordem de id; depois reler a propria
  select offer_id into v_offer from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  perform 1 from public.ob_cx_rounds
   where offer_id = v_offer and (phase <> 'abortada' or id = p_round_id)
   order by id for update;
  select * into v_round from public.ob_cx_rounds where id = p_round_id;

  -- idempotencia: rodada ja construida devolve o que existe, sem escrever
  if v_round.campaign_id is not null then
    return jsonb_build_object('acao', 'ja_construida', 'round_id', p_round_id, 'campaign_id', v_round.campaign_id,
                              'nome', (select name from public.ob_campaigns where id = v_round.campaign_id),
                              'resumo', public.ob_cx_status(p_round_id));
  end if;
  if v_round.phase <> 'revisao2' then
    raise exception 'fase_invalida: a campanha so e construida depois da revisao 2 aprovada (rodada em %)', v_round.phase
      using errcode = '22023';
  end if;

  -- nome
  if v_nome = '' then
    raise exception 'nome_obrigatorio: diga o nome da campanha' using errcode = '22023';
  end if;
  if char_length(v_nome) > 120 then
    raise exception 'nome_longo: o nome da campanha vai ate 120 caracteres (veio %)', char_length(v_nome) using errcode = '22023';
  end if;
  if exists (select 1 from public.ob_campaigns where lower(btrim(name)) = lower(v_nome)) then
    raise exception 'nome_em_uso: ja existe campanha chamada "%"', v_nome using errcode = '22023';
  end if;

  -- cadencia: {toques, intervalo_dias_uteis | intervalos[], msg_char_limit?}
  if p_cadencia is null or jsonb_typeof(p_cadencia) <> 'object' then
    raise exception 'cadencia_invalida: mande {"toques": N, "intervalo_dias_uteis": D}' using errcode = '22023';
  end if;
  select string_agg(k, ', ') into v_k from jsonb_object_keys(p_cadencia) k
   where k not in ('toques', 'intervalo_dias_uteis', 'intervalos', 'msg_char_limit');
  if v_k is not null then
    raise exception 'cadencia_invalida: chave desconhecida (%)', v_k using errcode = '22023';
  end if;
  v_toques := case when jsonb_typeof(p_cadencia->'toques') = 'number' and (p_cadencia->>'toques') ~ '^\d{1,2}$'
                   then (p_cadencia->>'toques')::int end;
  if v_toques is null or v_toques <> coalesce(v_round.copy_toques, -1) then
    raise exception 'cadencia_invalida: a copy desta rodada foi escrita e aprovada para % mensagem(ns) - toques tem de ser esse numero (veio %)',
      v_round.copy_toques, coalesce(p_cadencia->>'toques', 'nada') using errcode = '22023';
  end if;
  if v_toques > 1 then
    if p_cadencia ? 'intervalos' and p_cadencia ? 'intervalo_dias_uteis' then
      raise exception 'cadencia_invalida: mande intervalo_dias_uteis OU intervalos, nao os dois' using errcode = '22023';
    elsif jsonb_typeof(p_cadencia->'intervalos') = 'array' then
      select array_agg(case when jsonb_typeof(e) = 'number' and e::text ~ '^\d{1,2}$' then e::text::int end order by o)
        into v_int from jsonb_array_elements(p_cadencia->'intervalos') with ordinality t(e, o);
    elsif jsonb_typeof(p_cadencia->'intervalo_dias_uteis') = 'number' and (p_cadencia->>'intervalo_dias_uteis') ~ '^\d{1,2}$' then
      v_int := array_fill((p_cadencia->>'intervalo_dias_uteis')::int, array[v_toques - 1]);
    end if;
    if v_int is null or coalesce(array_length(v_int, 1), 0) <> v_toques - 1
       or exists (select 1 from unnest(v_int) d where d is null or d not between 1 and 30) then
      raise exception 'cadencia_invalida: com % mensagens sao % intervalo(s), cada um de 1 a 30 dias uteis', v_toques, v_toques - 1
        using errcode = '22023';
    end if;
  elsif p_cadencia ? 'intervalos' or p_cadencia ? 'intervalo_dias_uteis' then
    raise exception 'cadencia_invalida: com uma mensagem so nao ha intervalo' using errcode = '22023';
  end if;
  if p_cadencia ? 'msg_char_limit' then
    v_lim_over := case when jsonb_typeof(p_cadencia->'msg_char_limit') = 'number' and (p_cadencia->>'msg_char_limit') ~ '^\d{1,4}$'
                       then (p_cadencia->>'msg_char_limit')::int end;
    if v_lim_over is null or v_lim_over not between 100 and 8000 then
      raise exception 'cadencia_invalida: msg_char_limit vai de 100 a 8000' using errcode = '22023';
    end if;
  end if;

  -- conta e janela
  select * into v_snd from public.li_senders where unipile_account_id = v_round.unipile_account_id;
  if not found or not v_snd.active then
    raise exception 'conta_inativa: a conta % da rodada nao esta ativa no motor', v_round.unipile_account_id using errcode = '22023';
  end if;
  select * into v_mc from public.li_market_config where market = lower(v_snd.market);
  if not found or not v_mc.active then
    raise exception 'janela_indefinida: o mercado "%" da conta nao tem janela ativa em li_market_config', v_snd.market
      using errcode = '22023';
  end if;

  -- o que vai: copy_pronto com md5 de aprovacao, forma t1..tN e a regra de formato de novo (CX-57)
  select count(*),
         count(*) filter (where copy_md5 is null or not public.ob_cx_copy_forma_ok(copy)
                            or (select count(*) from jsonb_object_keys(copy)) <> v_toques
                            or exists (select 1 from generate_series(1, v_toques) g
                                        where public.ob_cx_copy_formato(copy->>('t' || g), v_round.copy_char_limit) is not null))
    into v_itens, v_ruins
    from public.ob_cx_round_items where round_id = p_round_id and status = 'copy_pronto';
  if v_itens = 0 then
    raise exception 'ninguem_para_carregar: a rodada nao tem ninguem com mensagem aprovada' using errcode = '22023';
  end if;
  if v_ruins > 0 then
    raise exception 'texto_fora_da_regra: % pessoa(s) com mensagem sem aprovacao, com toque faltando ou fora da regra de formato', v_ruins
      using errcode = '22023';
  end if;

  -- a chave, o token, o limite (C1 + corte silencioso)
  v_prefix := v_round.copy_slug_prefix;
  v_maior := '{}'; v_limite := '{}';
  for v_n in 1..v_toques loop
    v_chave := v_prefix || '_t' || v_n;
    v_tpl := '{' || v_chave || '}';
    v_motivo := public.ob_cx_copy_template_ok(v_tpl, v_chave);
    if v_motivo is not null then
      raise exception '%: o corpo do toque % seria "%" - o gerador so substitui {[A-Za-z0-9_]+} e mandaria o token literal',
        v_motivo, v_n, v_tpl using errcode = '22023';
    end if;
    if exists (select 1 from public.prompts where id = v_chave) or exists (select 1 from public.prompt_configs where prompt_id = v_chave) then
      raise exception 'slug_em_uso: ja existe prompt "%" - a chave da rodada nao pode ser reaproveitada', v_chave using errcode = '22023';
    end if;
    -- tamanho como o gerador conta (String.length = unidades UTF-16: astral conta 2)
    select max(char_length(it.copy->>('t' || v_n))
               + (select count(*) from regexp_matches(it.copy->>('t' || v_n), '[\U00010000-\U0010FFFF]', 'g'))::int)
      into v_i from public.ob_cx_round_items it where it.round_id = p_round_id and it.status = 'copy_pronto';
    v_maior := v_maior || v_i;
    v_limite := v_limite || coalesce(v_lim_over, ceil(v_i * 1.1)::int);
    if v_limite[v_n] < v_i then
      raise exception 'limite_abaixo_do_texto: o toque % tem mensagem de % caracteres e o limite pedido e % - o gerador cortaria em silencio',
        v_n, v_i, v_limite[v_n] using errcode = '22023';
    end if;
  end loop;

  -- o plano por pessoa: dados do lead, vetos de AGORA (empresa, opt-out - M1/M2) e conflito com outra rodada (CX-26)
  with itens as (
    select it.id, it.public_identifier, it.copy, it.copy_aprovado_em
      from public.ob_cx_round_items it
     where it.round_id = p_round_id and it.status = 'copy_pronto'
  ),
  vetos as materialized (
    select * from public.ob_cx_carga_vetos(p_round_id)
  ),
  conflito as (
    select distinct on (i.id) i.id as item_id, o.round_id
      from itens i
      join public.ob_cx_round_items o on o.public_identifier = i.public_identifier and o.round_id <> p_round_id
                                     and o.status = 'carregado'
      join public.ob_cx_rounds r on r.id = o.round_id and r.offer_id = v_round.offer_id and r.phase <> 'abortada'
     order by i.id, o.round_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'item_id', i.id, 'pid', i.public_identifier, 'copy', i.copy, 'aprovado_em', i.copy_aprovado_em,
           'first_name', n.first_name, 'last_name', n.last_name,
           'url', coalesce(n.public_profile_url, 'https://www.linkedin.com/in/' || i.public_identifier || '/'),
           'company', p.company_name, 'title', p.title,
           'conflito', c.round_id,
           'bloqueio', case when v.motivo = 'empresa_bloqueada' then v.detalhe end,
           'opt_out_lead', coalesce(v.motivo = 'opt_out', false),
           'marca', v.detalhe->>'marca',
           'origem', v.detalhe->>'fonte',
           'unsub', coalesce(v.unsub, false))
         order by i.public_identifier), '[]')
    into v_plano
    from itens i
    left join public.ob_cx_network n on n.unipile_account_id = v_round.unipile_account_id and n.public_identifier = i.public_identifier
    left join public.ob_cx_profiles p on p.public_identifier = i.public_identifier
    left join conflito c on c.item_id = i.id
    left join vetos v on v.item_id = i.id;

  if exists (select 1 from jsonb_array_elements(v_plano) e
              where public.ob_cx_linkedin_ident(e->>'url') is distinct from e->>'pid') then
    raise exception 'url_divergente: a URL de perfil de alguma pessoa nao casa com a chave dela - a supressao por valor nao pegaria'
      using errcode = '22023';
  end if;

  -- campanha, sender, sequencia, as tres linhas por toque
  insert into public.ob_campaigns (name, description, status, timezone, active_days, start_hour, end_hour,
                                   stop_on_reply, stop_on_bounce, invite_note_mode, created_by)
  values (v_nome,
          format('Conexoes de 1o grau de %s - oferta %s (rodada %s). Copy fixa aprovada na revisao 2; sai pelo modo template.',
                 coalesce(v_snd.display_name, v_round.unipile_account_id), v_round.offer_snapshot->>'name', p_round_id),
          'paused', v_mc.business_tz,
          case when v_mc.days_mon_fri then '{1,2,3,4,5}'::int[] else '{0,1,2,3,4,5,6}'::int[] end,
          v_mc.hour_start, least(v_mc.hour_end, 23), true, true, 'none', v_actor)
  returning id into v_cid;

  insert into public.ob_campaign_senders (campaign_id, linkedin_account_id) values (v_cid, v_round.unipile_account_id);
  insert into public.ob_sequences (campaign_id, name, version) values (v_cid, 'Conexoes - copy fixa', 'A') returning id into v_seq;

  v_ord := 0;
  for v_n in 1..v_toques loop
    v_chave := v_prefix || '_t' || v_n;
    if v_n > 1 then
      insert into public.ob_steps (sequence_id, sort_order, type, content)
      values (v_seq, v_ord, 'wait', jsonb_build_object('days', v_int[v_n - 1]));
      v_steps := v_steps || jsonb_build_object('ordem', v_ord, 'tipo', 'wait', 'days', v_int[v_n - 1]);
      v_ord := v_ord + 1;
    end if;
    insert into public.prompts (id, prompt)
    values (v_chave, format('copy fixa da rodada %s (conexoes de 1o grau): modo template, o texto de cada pessoa esta em ob_leads.variables->%s',
                            p_round_id, v_chave));
    insert into public.prompt_configs (prompt_id, channel, mode, template_message, msg_char_limit, active, notes)
    values (v_chave, 'linkedin', 'template', '{' || v_chave || '}', v_limite[v_n], true,
            format('conexoes: rodada %s, toque %s; limite = ceil(%s x 1,1)', p_round_id, v_n, v_maior[v_n]));
    insert into public.ob_steps (sequence_id, sort_order, type, content)
    values (v_seq, v_ord, 'linkedin_message',
            jsonb_build_object('prompt_id', v_chave, 'language', v_round.language, 'days', 0));
    v_steps := v_steps || jsonb_build_object('ordem', v_ord, 'tipo', 'linkedin_message', 'modo', 'template', 'slug', v_chave,
                                             'language', v_round.language, 'msg_char_limit', v_limite[v_n], 'maior_texto', v_maior[v_n]);
    v_ord := v_ord + 1;
  end loop;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_seq, v_ord, 'end', '{}');
  v_steps := v_steps || jsonb_build_object('ordem', v_ord, 'tipo', 'end');

  -- invariantes que a conferencia da copy fixa NAO enxerga: um remetente so (RF-02) e idioma em todo toque (RF-26).
  -- (o prompt_id fica de proposito para a conferencia: e o caso que ela tem de pegar - C2 - e a suite prova)
  if (select count(*) from public.ob_campaign_senders where campaign_id = v_cid and is_active) <> 1
     or exists (select 1 from public.ob_campaign_senders where campaign_id = v_cid
                 and (email_sender_id is not null or linkedin_account_id is distinct from v_round.unipile_account_id)) then
    raise exception 'remetente_unico: a campanha tem de ter exatamente um remetente, a conta da rodada (RF-02)' using errcode = '22023';
  end if;
  if exists (select 1 from public.ob_steps s where s.sequence_id = v_seq and s.type = 'linkedin_message'
              and (s.content->>'language' is distinct from v_round.language or s.content->>'days' is distinct from '0'))
     or (select count(*) from public.ob_steps s where s.sequence_id = v_seq and s.type = 'linkedin_message') <> v_toques
     or exists (select 1 from public.ob_steps s where s.sequence_id = v_seq and s.type not in ('linkedin_message', 'wait', 'end')) then
    raise exception 'idioma_ou_cadencia_invalidos: todo toque de mensagem tem de ter content.language = % e content.days = 0, e so mensagem/wait/end',
      v_round.language using errcode = '22023';
  end if;

  -- os leads: proprio por pessoa, people_id nulo, texto aprovado na chave da rodada.
  -- Prioridade do CX-43: empresa bloqueada (sem lead) > opt-out (lead do_not_contact) > ja abordado nesta oferta (sem lead).
  for v_p in select e from jsonb_array_elements(v_plano) e loop
    if v_p->'bloqueio' is not null and jsonb_typeof(v_p->'bloqueio') = 'object' then
      update public.ob_cx_round_items
         set status = 'suprimido', motivo = 'empresa_bloqueada',
             motivo_detalhe = (v_p->'bloqueio') || jsonb_build_object('carga', true, 'copy_aprovado_em', v_p->>'aprovado_em'),
             copy_md5 = null, copy_aprovado_em = null, updated_at = now()
       where id = (v_p->>'item_id')::uuid;
      v_n_blq := v_n_blq + 1;
      continue;
    end if;
    if v_p->>'conflito' is not null and not (v_p->>'opt_out_lead')::boolean then
      update public.ob_cx_round_items
         set status = 'suprimido', motivo = 'ja_abordado_nesta_oferta',
             motivo_detalhe = jsonb_build_object('fonte', 'carga', 'round_id', v_p->>'conflito', 'copy_aprovado_em', v_p->>'aprovado_em'),
             copy_md5 = null, copy_aprovado_em = null, updated_at = now()
       where id = (v_p->>'item_id')::uuid;
      v_n_conf := v_n_conf + 1;
      continue;
    end if;

    v_vars := jsonb_build_object('_src', v_round.batch_label);
    for v_n in 1..v_toques loop
      v_vars := v_vars || jsonb_build_object(v_prefix || '_t' || v_n, v_p->'copy'->>('t' || v_n));
    end loop;
    v_url := v_p->>'url';

    insert into public.ob_leads (people_id, first_name, last_name, email, linkedin_url, company, title, variables,
                                 do_not_contact, unsubscribed, hard_bounced)
    values (null, v_p->>'first_name', v_p->>'last_name', null, v_url, v_p->>'company', v_p->>'title', v_vars,
            (v_p->>'opt_out_lead')::boolean, (v_p->>'unsub')::boolean, false)
    returning id into v_lead;
    v_leads := v_leads || v_lead;

    if (v_p->>'opt_out_lead')::boolean then
      -- m1: so o opt-out EXPLICITO vira linha permanente; o inferido (matricula/evento, que o ob_tick tambem grava
      -- para bounce) deixa so o lead do_not_contact
      if v_p->>'marca' = 'explicita' then
        insert into public.ob_suppression (type, value, reason)
        values ('linkedin_url', lower(btrim(v_url)), case when (v_p->>'unsub')::boolean then 'unsubscribe' else 'manual' end)
        on conflict (type, value) do nothing;
      end if;
      update public.ob_cx_round_items
         set lead_id = v_lead, status = 'suprimido', motivo = 'opt_out',
             motivo_detalhe = jsonb_build_object('fonte', 'carga', 'origem', v_p->>'origem', 'marca', v_p->>'marca',
                                                 'copy_aprovado_em', v_p->>'aprovado_em'),
             copy_md5 = null, copy_aprovado_em = null, updated_at = now()
       where id = (v_p->>'item_id')::uuid;
      v_n_supr := v_n_supr + 1;
    else
      update public.ob_cx_round_items set lead_id = v_lead, updated_at = now() where id = (v_p->>'item_id')::uuid;
    end if;
  end loop;

  -- o texto gravado e o aprovado, byte a byte (CX-59): md5 de cada chave = copy_md5 do item
  select count(*) into v_i
    from public.ob_cx_round_items it
    join public.ob_leads l on l.id = it.lead_id
    cross join generate_series(1, v_toques) g
   where it.round_id = p_round_id and it.status = 'copy_pronto'
     and (md5(l.variables->>(v_prefix || '_t' || g)) is distinct from it.copy_md5->>('t' || g)
          or l.people_id is not null);
  if v_i > 0 then
    raise exception 'texto_divergente: % mensagem(ns) gravada(s) no lead nao batem com o md5 aprovado', v_i using errcode = '22023';
  end if;

  -- a carga: o par dry -> real, com os numeros esperados
  v_esperado := cardinality(v_leads) - v_n_supr;
  if v_esperado = 0 then
    raise exception 'ninguem_para_carregar: todas as % pessoa(s) com mensagem foram vetadas agora (empresa %, opt-out %, ja abordadas %)',
      v_itens, v_n_blq, v_n_supr, v_n_conf using errcode = '22023';
  end if;
  v_dry := public.ob_load_campaign(v_cid, v_leads, true);
  if (v_dry->>'enrolled')::int <> v_esperado or (v_dry->>'skipped')::int <> v_n_supr
     or (v_dry->>'errors')::int <> 0 or (v_dry->>'skipped_pessoa_duplicada')::int <> 0 then
    raise exception 'carga_divergente: a simulacao da carga deu % (esperado enrolled=%, skipped=%)', v_dry, v_esperado, v_n_supr
      using errcode = '22023';
  end if;
  v_real := public.ob_load_campaign(v_cid, v_leads, false);
  if (v_real->>'enrolled')::int <> v_esperado or (v_real->>'skipped')::int <> v_n_supr
     or (v_real->>'errors')::int <> 0 or (v_real->>'skipped_pessoa_duplicada')::int <> 0
     or (v_real->>'li_pool_slots')::int <> 1 then
    raise exception 'carga_divergente: a carga deu % (esperado enrolled=%, skipped=%, 1 conta no pool)', v_real, v_esperado, v_n_supr
      using errcode = '22023';
  end if;

  update public.ob_cx_round_items it set status = 'carregado', updated_at = now()
   where it.round_id = p_round_id and it.status = 'copy_pronto'
     and exists (select 1 from public.ob_enrollments e where e.lead_id = it.lead_id and e.campaign_id = v_cid);
  get diagnostics v_i = row_count;
  if v_i <> v_esperado then
    raise exception 'carga_divergente: % item(ns) carregado(s), esperado %', v_i, v_esperado using errcode = '22023';
  end if;

  -- a conferencia da copy fixa contra as matriculas de verdade (CX-08: TRES numeros, nao um)
  v_cf := public.ob_copy_fixa_status(v_cid);
  if (v_cf->>'passos_template')::int <> v_toques then
    v_falhas := array_append(v_falhas, format('passos_template=%s (esperado %s)', v_cf->>'passos_template', v_toques));
  end if;
  if (v_cf->>'bloqueia')::int <> 0 then
    v_falhas := array_append(v_falhas, format('bloqueia=%s', v_cf->>'bloqueia'));
  end if;
  if (v_cf->>'leads_em_voo')::int <> v_esperado then
    v_falhas := array_append(v_falhas, format('leads_em_voo=%s (esperado %s)', v_cf->>'leads_em_voo', v_esperado));
  end if;
  for v_passo in select e from jsonb_array_elements(v_cf->'passos') e loop
    if not (v_passo->>'copy_fixa')::boolean
       or v_passo->'tokens' <> jsonb_build_array(v_passo->>'prompt_id')
       or (v_passo->>'token_sem_valor')::int <> 0
       or (v_passo->>'leads_conferidos')::int <> v_esperado then
      v_falhas := array_append(v_falhas, format('passo %s: copy_fixa=%s tokens=%s sem_valor=%s conferidos=%s',
                                                v_passo->>'prompt_id', v_passo->>'copy_fixa', v_passo->'tokens',
                                                v_passo->>'token_sem_valor', v_passo->>'leads_conferidos'));
    end if;
  end loop;
  if cardinality(v_falhas) > 0 then
    raise exception 'copia_fixa_nao_confere: % - nada foi gravado', array_to_string(v_falhas, '; ') using errcode = '22023';
  end if;

  -- nada sai: pausada e sem li_outbox
  if (select status from public.ob_campaigns where id = v_cid) <> 'paused'
     or exists (select 1 from public.li_outbox o join public.ob_enrollments e on e.id = o.ob_enrollment_id where e.campaign_id = v_cid) then
    raise exception 'campanha_nao_pausada: a campanha % sairia do ar ou ja teria rascunho de envio', v_cid using errcode = '22023';
  end if;

  -- registro (sql-receitas §8) e a rodada
  insert into public.ob_campaign_registry (campaign_id, created_by, channels, market, objective, senders_snapshot,
                                           sequence_summary, lead_batch_label, lead_count, enrichment, profile_analysis, notes)
  values (v_cid, v_actor, array['linkedin'], v_snd.market,
          format('Conexoes de 1o grau - oferta %s', v_round.offer_snapshot->>'name'),
          jsonb_build_array(jsonb_build_object('tipo', 'linkedin', 'nome', v_snd.display_name, 'conta', v_snd.unipile_account_id,
                                               'daily_message_cap', v_snd.daily_message_cap)),
          v_steps, v_round.batch_label, v_esperado, false, false,
          format('conexoes: rodada %s; copy fixa aprovada na revisao 2 (template %s_t1..t%s); enriquecimento sem sessao (Apify), nao Apollo',
                 p_round_id, v_prefix, v_toques));

  update public.ob_cx_rounds set campaign_id = v_cid, phase = 'campanha_pausada' where id = p_round_id;

  if not p_simulacao then
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, 'campanha_pausada', 'campanha_construida', v_actor,
            jsonb_build_object('campaign_id', v_cid, 'toques', v_toques, 'intervalos', to_jsonb(v_int),
                               'msg_char_limit', to_jsonb(v_limite), 'matriculados', v_esperado,
                               'fora_na_carga', jsonb_build_object('empresa_bloqueada', v_n_blq, 'opt_out', v_n_supr,
                                                                   'ja_abordado_nesta_oferta', v_n_conf),
                               'copia_fixa', jsonb_build_object('passos_template', (v_cf->>'passos_template')::int,
                                                                'bloqueia', (v_cf->>'bloqueia')::int)));
  end if;

  return jsonb_build_object(
    'acao', 'construida', 'round_id', p_round_id, 'campaign_id', v_cid, 'nome', v_nome, 'status', 'paused',
    'janela', jsonb_build_object('fuso', v_mc.business_tz, 'inicio', v_mc.hour_start, 'fim', least(v_mc.hour_end, 23),
                                 'dias', case when v_mc.days_mon_fri then '[1,2,3,4,5]'::jsonb else '[0,1,2,3,4,5,6]'::jsonb end),
    'cadencia', jsonb_build_object('toques', v_toques, 'intervalos_dias_uteis', to_jsonb(v_int), 'passos', v_steps),
    'carga', jsonb_build_object('simulada', v_dry, 'real', v_real),
    'pessoas', jsonb_build_object('aprovadas', v_itens, 'matriculadas', v_esperado,
                                  'fora_na_carga', jsonb_build_object('empresa_bloqueada', v_n_blq, 'opt_out', v_n_supr,
                                                                      'ja_abordado_nesta_oferta', v_n_conf)),
    'copia_fixa', jsonb_build_object('passos_template', (v_cf->>'passos_template')::int, 'bloqueia', (v_cf->>'bloqueia')::int,
                                     'tokens', (select coalesce(jsonb_agg(t), '[]') from jsonb_array_elements(v_cf->'passos') p,
                                                  jsonb_array_elements(p->'tokens') t),
                                     'resumo', v_cf->>'resumo'),
    'resumo', public.ob_cx_status(p_round_id));
end;
$$;

-- -----------------------------------------------------------------------------
-- 5) a RPC (m4: gravar exige dizer quem disse "sim")
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_build_campaign(
  p_round_id uuid, p_cadencia jsonb, p_nome text,
  p_actor text default 'ob_cx_build_campaign', p_dry_run boolean default true)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_res jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if not p_dry_run then
    if btrim(coalesce(p_actor, '')) in ('', 'ob_cx_build_campaign') then
      raise exception 'autor_obrigatorio: para gravar, diga quem disse "sim" (p_actor)' using errcode = '22023';
    end if;
    return public.ob_cx_build_campaign_exec(p_round_id, p_cadencia, p_nome, p_actor, false)
           || jsonb_build_object('dry_run', false);
  end if;

  -- simulacao: tudo de verdade, e desfeito. As recusas (22023) atravessam o bloco como estao.
  begin
    v_res := public.ob_cx_build_campaign_exec(p_round_id, p_cadencia, p_nome, p_actor, true);
    raise exception 'ob_cx_simulacao_desfeita' using errcode = 'P0001';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'ob_cx_simulacao_desfeita' then
      raise;
    end if;
  end;
  if v_res->>'acao' = 'construida' then
    -- os ids da simulacao sao de linhas que ja foram desfeitas: nao devolver nenhum, para ninguem usa-los
    v_res := v_res || jsonb_build_object(
      'acao', 'simulada', 'campaign_id', null, 'status', null,
      'carga', jsonb_build_object('simulada', (v_res->'carga'->'simulada') - 'campaign_id' - 'sequence_id',
                                  'real',     (v_res->'carga'->'real') - 'campaign_id' - 'sequence_id'),
      'resumo', jsonb_set(v_res->'resumo', '{campanha,campaign_id}', 'null'::jsonb));
  end if;
  return v_res || jsonb_build_object('dry_run', true);
end;
$$;

-- -----------------------------------------------------------------------------
-- 6) o resumo do RF-30 (m5 + a reconferencia)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_status(p_round_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_round      public.ob_cx_rounds%rowtype;
  v_snd        public.li_senders%rowtype;
  v_mc         public.li_market_config%rowtype;
  v_camp       public.ob_campaigns%rowtype;
  v_total      int;
  v_lista      int;
  v_carregadas int;
  v_em_outra   int;
  v_toques     int;
  v_intervalos int[];
  v_cad_fonte  text;
  v_n_senders  int;
  v_restam     int;
  v_outras     jsonb;
  v_n_outras   int;
  v_cap        int;
  v_cap_div    int;
  v_msgs_total int;
  v_msgs       int;
  v_sem_nada   int;
  v_soma_int   int;
  v_dias       int;
  v_dias_div   int;
  v_supr       jsonb;
  v_fora       jsonb;
  v_campanhas  jsonb;
  v_agora      jsonb;
  v_n_agora    int;
  v_camp_j     jsonb;
  v_cf         jsonb;
  v_janela     jsonb;
  v_rechk      jsonb;
begin
  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  select * into v_snd from public.li_senders where unipile_account_id = v_round.unipile_account_id;
  select * into v_mc  from public.li_market_config where market = lower(v_snd.market);
  if v_round.campaign_id is not null then
    select * into v_camp from public.ob_campaigns where id = v_round.campaign_id;
  end if;

  -- 3 e 9: pessoas
  select count(*),
         count(*) filter (where status in ('aprovado', 'copy_pronto', 'carregado')),
         count(*) filter (where status = 'carregado'),
         count(*) filter (where status in ('aprovado', 'copy_pronto', 'carregado')
                            and jsonb_typeof(em_campanha) = 'array' and jsonb_array_length(em_campanha) > 0)
    into v_total, v_lista, v_carregadas, v_em_outra
    from public.ob_cx_round_items where round_id = p_round_id;

  -- 9a: a marca da TRIAGEM (o que a planilha mostrou)
  select coalesce(jsonb_agg(jsonb_build_object('campanha', x.campanha, 'pessoas', x.n) order by x.n desc, x.campanha), '[]')
    into v_campanhas
    from (select coalesce(e->>'campanha', 'campanha sem nome') as campanha, count(distinct it.id) as n
            from public.ob_cx_round_items it
            cross join lateral jsonb_array_elements(case when jsonb_typeof(it.em_campanha) = 'array'
                                                         then it.em_campanha else '[]'::jsonb end) e
           where it.round_id = p_round_id and it.status in ('aprovado', 'copy_pronto', 'carregado')
           group by 1) x;

  -- 9b (m5): AO VIVO - matricula em andamento em OUTRA campanha (a definicao do CX-43 / ob_block_scan_enrollments)
  if v_lista > 0 then
    with it as materialized (
      select i.id, i.lead_id, public.ob_cx_ident_canon(i.public_identifier) as k
        from public.ob_cx_round_items i
       where i.round_id = p_round_id and i.status in ('aprovado', 'copy_pronto', 'carregado')
    ),
    lk as materialized (
      select p.k, p.lead_id from public.ob_cx_leads_da_pessoa(array(select distinct it.k from it)) p
    ),
    m as (
      select distinct it.id as item_id, c.name
        from it
        join lk on lk.k = it.k
        join public.ob_enrollments e on e.lead_id = lk.lead_id
        join public.ob_campaigns c on c.id = e.campaign_id
       where e.status in ('enrolled', 'active', 'waiting', 'paused_sender', 'error')
         and c.status not in ('archived', 'completed')
         and c.id is distinct from v_round.campaign_id
    )
    select (select count(distinct item_id) from m),
           coalesce((select jsonb_agg(jsonb_build_object('campanha', y.name, 'pessoas', y.n) order by y.n desc, y.name)
                       from (select name, count(*) as n from m group by name) y), '[]'::jsonb)
      into v_n_agora, v_agora;
  else
    v_n_agora := 0; v_agora := '[]';
  end if;

  -- 8: quem saiu e por que (o texto legivel e o da planilha da 5.0)
  select coalesce(jsonb_agg(jsonb_build_object('status', x.status, 'motivo', x.motivo, 'por_que', x.legivel, 'pessoas', x.n)
                            order by x.n desc, x.motivo), '[]')
    into v_fora
    from (select it.status, it.motivo,
                 case when it.motivo = 'nota_abaixo_do_corte' then format('Nota abaixo do corte de %s', v_round.cut_score)
                      else public.ob_cx_motivo_legivel(it.motivo, null) end as legivel,
                 count(*) as n
            from public.ob_cx_round_items it
           where it.round_id = p_round_id and it.status in ('sem_dado', 'suprimido', 'cortado', 'removido')
           group by 1, 2, 3) x;
  select coalesce(jsonb_agg(f) filter (where f->>'status' = 'suprimido'), '[]') into v_supr
    from jsonb_array_elements(v_fora) f;

  -- 5: cadencia - da campanha, se ja existe; senao so os toques fixados no copy
  if v_camp.id is not null then
    v_cad_fonte := 'campanha';
    select count(*) filter (where s.type = 'linkedin_message'),
           array_agg(coalesce((s.content->>'days')::int, 1) order by s.sort_order) filter (where s.type = 'wait')
      into v_toques, v_intervalos
      from public.ob_steps s join public.ob_sequences q on q.id = s.sequence_id
     where q.campaign_id = v_camp.id and q.is_active and s.is_active;
    select count(*) into v_n_senders from public.ob_campaign_senders where campaign_id = v_camp.id and is_active;
    v_janela := jsonb_build_object('fuso', v_camp.timezone, 'inicio', v_camp.start_hour, 'fim', v_camp.end_hour,
                                   'dias', to_jsonb(v_camp.active_days), 'fonte', 'campanha');
  else
    v_cad_fonte := 'rodada';
    v_toques := v_round.copy_toques;
    v_intervalos := null;
    v_janela := case when v_mc.market is null then null
                     else jsonb_build_object('fuso', v_mc.business_tz, 'inicio', v_mc.hour_start, 'fim', v_mc.hour_end,
                                             'dias', case when v_mc.days_mon_fri then '[1,2,3,4,5]'::jsonb else '[0,1,2,3,4,5,6]'::jsonb end,
                                             'fonte', 'mercado_da_conta') end;
  end if;

  -- 6: teto e o que esta no ar nesta conta (para o teto contam so as campanhas ATIVAS que podem enviar)
  v_cap := v_snd.daily_message_cap;
  select b.messages_left into v_restam from public.ob_li_budget(v_round.unipile_account_id) b;
  select coalesce(jsonb_agg(jsonb_build_object('campanha', x.name, 'matriculas_em_andamento', x.n) order by x.n desc, x.name), '[]'),
         count(*)
    into v_outras, v_n_outras
    from (select c.name, count(*) as n
            from public.ob_enrollments e join public.ob_campaigns c on c.id = e.campaign_id
           where e.assigned_linkedin_account = v_round.unipile_account_id
             and c.status = 'active'
             and e.status in ('enrolled', 'active', 'waiting')
             and c.id is distinct from v_round.campaign_id
           group by c.id, c.name) x;

  -- 7 (m5): estimativa sobre o que FALTA - por matricula em voo, mensagens ainda nao enviadas
  if v_camp.id is not null then
    v_msgs_total := v_carregadas * coalesce(v_toques, 0);
    select coalesce(sum(greatest(coalesce(v_toques, 0) - s.n, 0)), 0), count(*) filter (where s.n = 0)
      into v_msgs, v_sem_nada
      from public.ob_enrollments e
      cross join lateral (select count(*)::int as n
                            from public.li_outbox o join public.li_outbox_steps x on x.outbox_id = o.id
                           where o.ob_enrollment_id = e.id and x.action = 'message' and x.status = 'sent') s
     where e.campaign_id = v_camp.id and e.status in ('enrolled', 'active', 'waiting');
  else
    v_msgs_total := v_lista * coalesce(v_toques, 0);
    v_msgs := v_msgs_total;
    v_sem_nada := v_lista;
  end if;
  v_soma_int := (select coalesce(sum(i), 0) from unnest(v_intervalos) i);
  if coalesce(v_cap, 0) > 0 and v_msgs > 0 then
    v_cap_div := greatest(1, v_cap / (v_n_outras + 1));
    v_dias := greatest(ceil(v_msgs::numeric / v_cap),
                       case when v_sem_nada > 0 then ceil(v_sem_nada::numeric / v_cap) + v_soma_int else 0 end)::int;
    v_dias_div := greatest(ceil(v_msgs::numeric / v_cap_div),
                           case when v_sem_nada > 0 then ceil(v_sem_nada::numeric / v_cap_div) + v_soma_int else 0 end)::int;
  end if;

  if v_camp.id is not null then
    v_cf := public.ob_copy_fixa_status(v_camp.id);
    v_camp_j := jsonb_build_object(
      'campaign_id', v_camp.id, 'nome', v_camp.name, 'status', v_camp.status,
      'matriculas', (select coalesce(jsonb_object_agg(x.status, x.n), '{}')
                       from (select status, count(*) as n from public.ob_enrollments where campaign_id = v_camp.id group by 1) x),
      'li_outbox', (select count(*) from public.li_outbox o join public.ob_enrollments e on e.id = o.ob_enrollment_id
                     where e.campaign_id = v_camp.id),
      'copia_fixa', jsonb_build_object(
        'passos_template', (v_cf->>'passos_template')::int,
        'bloqueia', (v_cf->>'bloqueia')::int,
        'tokens', (select coalesce(jsonb_agg(t), '[]') from jsonb_array_elements(v_cf->'passos') p,
                     jsonb_array_elements(p->'tokens') t),
        'leads_em_voo', (v_cf->>'leads_em_voo')::int,
        'resumo', v_cf->>'resumo'));
  end if;

  -- M1/M2: a reconferencia de agora (sem a lista de itens)
  if v_lista > 0 then
    v_rechk := public.ob_cx_recheck(p_round_id) - 'itens' - 'round_id' - 'campaign_id';
  end if;

  return jsonb_build_object(
    'round_id', p_round_id,
    'fase', v_round.phase,
    'conta', jsonb_build_object('unipile_account_id', v_round.unipile_account_id, 'nome', v_snd.display_name,
                                'mercado', v_snd.market, 'ativa', v_snd.active,
                                'remetente', 'a propria conta (dono da rede)',
                                'remetentes_na_campanha', v_n_senders),
    'oferta', jsonb_build_object('id', v_round.offer_id, 'nome', v_round.offer_snapshot->>'name',
                                 'versao', v_round.offer_snapshot->'version'),
    'idioma', v_round.language,
    'pessoas', jsonb_build_object('na_rodada', v_total, 'na_lista', v_lista, 'carregadas', v_carregadas),
    'cadencia', jsonb_build_object('toques', v_toques, 'intervalos_dias_uteis', to_jsonb(v_intervalos),
                                   'fonte', v_cad_fonte,
                                   'mecanismo', 'passo wait entre as mensagens (content.days = 0)'),
    'janela', v_janela,
    'teto_diario', jsonb_build_object('mensagens_por_dia', v_cap, 'restam_hoje', v_restam,
                                      'outras_campanhas_no_ar', v_outras),
    'esgota_em', jsonb_build_object('mensagens_total', v_msgs_total, 'mensagens_restantes', v_msgs,
                                    'pessoas_sem_nenhuma', v_sem_nada,
                                    'dias_uteis_sozinha', v_dias, 'dias_uteis_dividindo', v_dias_div,
                                    'campanhas_dividindo', v_n_outras + 1,
                                    'intervalo_a_definir', v_intervalos is null and coalesce(v_toques, 0) > 1),
    'suprimidos', jsonb_build_object('pessoas', (select coalesce(sum((f->>'pessoas')::int), 0) from jsonb_array_elements(v_supr) f),
                                     'por_motivo', v_supr),
    'fora_da_lista', jsonb_build_object('pessoas', (select coalesce(sum((f->>'pessoas')::int), 0) from jsonb_array_elements(v_fora) f),
                                        'por_motivo', v_fora),
    'em_outra_campanha', jsonb_build_object('pessoas', v_em_outra, 'campanhas', v_campanhas, 'fonte', 'triagem',
                                            'agora', jsonb_build_object('pessoas', v_n_agora, 'campanhas', v_agora)),
    'reconferencia', v_rechk,
    'campanha', v_camp_j);
end;
$$;

revoke all on function public.ob_cx_leads_da_pessoa(text[]) from public, anon, authenticated;
grant execute on function public.ob_cx_leads_da_pessoa(text[]) to service_role;
revoke all on function public.ob_cx_carga_vetos(uuid) from public, anon, authenticated;
revoke all on function public.ob_cx_recheck(uuid) from public, anon, authenticated;
revoke all on function public.ob_cx_sync_supressao(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_carga_vetos(uuid) to service_role;
grant execute on function public.ob_cx_recheck(uuid) to service_role;
grant execute on function public.ob_cx_sync_supressao(uuid, text, boolean) to service_role;
