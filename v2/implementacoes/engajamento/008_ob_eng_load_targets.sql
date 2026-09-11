-- =============================================================================
-- ob_eng_load_targets  |  Tarefa 5.0  -  carga de alvos (rodizio + supressao)
--
-- Transforma leads (lista explicita de CSV ja importado, ou os leads da campanha
-- ob_* de origem) em ob_eng_targets: aplica as supressoes do RF-09, deduplica, e
-- distribui os aprovados entre as contas da rotina mantendo UMA CONTA FIXA POR
-- LEAD (RF-06). E a analoga do ob_load_campaign, e segue o mesmo par dry-run ->
-- real: o dry-run e a fonte dos numeros do resumo de confirmacao (RF-16).
--
-- POR QUE ELA TAMBEM REDISTRIBUI (RF-12): remover uma conta da rotina deixa os
-- leads dela orfaos, e a regra de "1 conta por lead" so vale enquanto alguem
-- reatribui esses leads. Em vez de uma segunda RPC que repetiria o criterio de
-- distribuicao (e divergiria dele com o tempo), TODA chamada redistribui os
-- orfaos antes de carregar os novos. Sem orfao, e no-op. O ob_eng_edit_* da 7.0
-- so precisa chamar isto com p_lead_ids = '{}'.
--
-- Chamada pela skill /engajamento (9.0) na criacao e na edicao da rotina.
-- Aplicada em 2026-09-10; migration corrente: ob_eng_load_targets_v4_review.
-- Testes: 008_load_targets.test.sql (rodam no proprio banco).
--
-- A v4 aplica o review da 5.0. O que mudou, e por que:
--   C1  "parou" (opt-out) tinha UMA fonte contra TRES de "respondeu". Um lead com
--       ob_enrollments.status='unsubscribed' mas ob_leads.unsubscribed=false
--       passava - 6 pessoas reais hoje. Agora sao quatro fontes.
--   M1  daily_react_cap=0 (o gesto de "essa conta nao reage") virava peso 1 e a
--       conta continuava no rodizio, e o resumo do RF-16 mostrava cap 1 onde o
--       banco diz 0. Agora sai do pool com motivo proprio.
--   M2  ob_suppression nunca era consultada, e o hard_bounced ficava de fora SEM
--       contador. Agora a lista entra em "parou" (so unsubscribe/complaint/manual)
--       e o bounce vira numero informativo, nao supressao.
--   M3  o peso era o teto GLOBAL da conta e a carga era LOCAL da rotina. Duas
--       rotinas com contas parcialmente compartilhadas sobrecarregavam a conta em
--       comum. A carga agora e global, como o ob_eng_health ja conta.
--   M8  p_lead_ids nao pode ter NULL como default: o argumento omitido puxava a
--       campanha inteira. O default agora e o inerte ('{}'), e falta de origem e
--       recusa explicita em vez de sucesso com zero.
--   m1  lead_inexistente era conta de subtracao (absorveria em silencio qualquer
--       linha perdida na classificacao). Agora e contado direto e ha invariante.
--   m3  conta de mercado diferente do da rotina agora vira aviso.
-- =============================================================================

-- A carga por conta passou a ser GLOBAL (M3): a busca deixou de ter routine_id na
-- frente e o indice (routine_id, assigned_account_id) nao serve mais para ela.
create index if not exists idx_ob_eng_targets_account_status
  on public.ob_eng_targets (assigned_account_id, status);

create or replace function public.ob_eng_load_targets(
  p_routine_id uuid,
  p_lead_ids   uuid[]  default '{}'::uuid[],   -- M8: o default e o INERTE
  p_dry_run    boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_routine    record;
  v_rec        record;
  v_leads      uuid[];
  v_origem     text;

  -- pool de contas: arrays paralelos, ordenados de forma deterministica
  v_acct       text[];
  v_name       text[];
  v_mkt        text[];
  v_weight     numeric[];      -- daily_react_cap (sempre > 0: cap 0 sai do pool)
  v_load       int[];          -- alvos ativos da conta em TODAS as rotinas (M3)
  v_base       int[];          -- copia de v_load antes desta carga (relatorio)
  v_local      int[];          -- alvos ativos da conta NESTA rotina (relatorio)
  v_novos      int[];
  v_redis      int[];
  v_k          int;
  v_best       int;
  i            int;

  -- orfaos (RF-12) e novos alvos
  v_orfaos     uuid[];
  v_orfao      uuid;
  v_redis_tid  uuid[] := '{}';
  v_redis_acct text[] := '{}';
  v_new_lead   uuid[] := '{}';
  v_new_acct   text[] := '{}';

  -- contadores (fieis: dry-run e real percorrem exatamente a mesma classificacao)
  v_entrada    int := 0;
  v_nao_existe int := 0;
  v_ja_alvo    int := 0;
  v_sem_li     int := 0;
  v_bloqueado  int := 0;
  v_optout     int := 0;
  v_respondeu  int := 0;
  v_dup        int := 0;
  v_eleg       int := 0;
  v_bounce     int := 0;       -- informativo, NAO suprime (M2)
  v_criados    int := 0;
  v_redist_n   int := 0;

  v_bloq_map   jsonb := '{}'::jsonb;   -- company_name -> {company_name, motivo, match, pessoas}
  v_key        text;
  v_match      text;
  v_fora       jsonb;
  v_avisos     jsonb := '[]'::jsonb;
begin
  -- ---------------------------------------------------------------------------
  -- 1) Rotina. Bloqueia a linha no caminho real para serializar duas cargas
  --    concorrentes (as duas leriam a mesma distribuicao e desbalanceariam).
  -- ---------------------------------------------------------------------------
  if p_dry_run then
    select * into v_routine from public.ob_eng_routines where id = p_routine_id;
  else
    select * into v_routine from public.ob_eng_routines where id = p_routine_id for no key update;
  end if;

  if v_routine.id is null then
    raise exception 'ob_eng_load_targets: rotina inexistente: %', p_routine_id
      using errcode = '22023';
  end if;

  -- Rotina encerrada nao roda no tick: criar alvo aqui seria um no-op silencioso
  -- com cara de sucesso. Recusa com motivo legivel - a skill oferece estender a
  -- duracao (RF-12) ou criar outra rotina.
  if v_routine.status = 'completed' then
    return jsonb_build_object(
      'ok', false, 'motivo', 'rotina_encerrada', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'routine_name', v_routine.name,
      'routine_status', v_routine.status);
  end if;

  -- M8: pedir "os leads da campanha de origem" a uma rotina que nao tem campanha
  -- de origem e um engano do chamador, nao uma carga de zero lead. Recusar aqui e
  -- o que distingue isso de p_lead_ids='{}', que e o "so redistribuir" legitimo.
  if p_lead_ids is null and v_routine.source_campaign_id is null then
    return jsonb_build_object(
      'ok', false, 'motivo', 'sem_origem', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'routine_name', v_routine.name,
      'routine_status', v_routine.status);
  end if;

  -- ---------------------------------------------------------------------------
  -- 2) Pool de contas.
  --
  --    Duas listas diferentes de proposito:
  --    - POOL de atribuicao = conta na rotina (is_active), viva no li_senders E
  --      com cota de reacao (daily_react_cap > 0). Hardening (a) do
  --      ob_load_campaign: conta que nao dispara no pool gera alvo que fica
  --      adiando para sempre. Cap 0 e permitido pelo CHECK e e justamente o gesto
  --      de "essa conta nao reage" - tem de sair do rodizio, nao virar peso 1.
  --    - ORFAO (passo 5) = so quem o USUARIO tirou da rotina. NAO reatribui por
  --      li_senders.active nem por cap: conta cai e volta, e o RF-06 exige conta
  --      fixa por lead - reatribuir no piscar do provedor trocaria a conta do lead
  --      a cada queda, que e exatamente o que "mesma conta sempre" proibe.
  -- ---------------------------------------------------------------------------
  select array_agg(ea.unipile_account_id order by s.display_name nulls last, ea.unipile_account_id),
         array_agg(s.display_name          order by s.display_name nulls last, ea.unipile_account_id),
         array_agg(lower(s.market)         order by s.display_name nulls last, ea.unipile_account_id),
         array_agg(coalesce(s.daily_react_cap, 80)::numeric
                                           order by s.display_name nulls last, ea.unipile_account_id)
    into v_acct, v_name, v_mkt, v_weight
    from public.ob_eng_accounts ea
    join public.li_senders s on s.unipile_account_id = ea.unipile_account_id
   where ea.routine_id = p_routine_id
     and ea.is_active and s.active
     and coalesce(s.daily_react_cap, 80) > 0;

  select jsonb_agg(jsonb_build_object(
           'unipile_account_id', ea.unipile_account_id,
           'display_name',       s.display_name,
           'daily_react_cap',    s.daily_react_cap,
           'motivo', case when not ea.is_active               then 'removida_da_rotina'
                          when not coalesce(s.active, false)  then 'desconectada'
                          else 'sem_cota_de_reacao' end)
         order by ea.unipile_account_id)
    into v_fora
    from public.ob_eng_accounts ea
    left join public.li_senders s on s.unipile_account_id = ea.unipile_account_id
   where ea.routine_id = p_routine_id
     and (not ea.is_active
          or not coalesce(s.active, false)
          or coalesce(s.daily_react_cap, 80) = 0);

  v_k := coalesce(array_length(v_acct, 1), 0);

  if v_k = 0 then
    return jsonb_build_object(
      'ok', false, 'motivo', 'sem_conta_disponivel', 'dry_run', p_dry_run,
      'routine_id', p_routine_id, 'routine_name', v_routine.name,
      'routine_status', v_routine.status,
      'contas_ativas', 0, 'contas_fora', coalesce(v_fora, '[]'::jsonb));
  end if;

  if v_fora is not null then
    v_avisos := v_avisos || to_jsonb('contas_fora_do_rodizio'::text);
  end if;
  if v_routine.status = 'active' then
    -- Gotcha #1 do motor, valendo aqui: alvo carregado em rotina no ar dispara no
    -- proximo tick. A skill tem de dizer isso ANTES de gravar.
    v_avisos := v_avisos || to_jsonb('rotina_no_ar_dispara_no_proximo_ciclo'::text);
  end if;
  if exists (select 1 from unnest(v_mkt) m where m is distinct from v_routine.market) then
    -- A JANELA e o fuso sao da CONTA (contrato #21), nao da rotina. Conta br numa
    -- rotina us reage em horario de Sao Paulo - decisao de negocio, o usuario tem
    -- de ver. O dado por conta esta em 'distribuicao'.
    v_avisos := v_avisos || to_jsonb('conta_de_outro_mercado'::text);
  end if;

  -- Carga por conta. GLOBAL (M3): daily_react_cap e teto por conta somando TODAS
  -- as rotinas - e assim que ob_eng_health.accounts_usage conta. Ponderar um teto
  -- global por uma carga local faz duas rotinas que compartilham parte das contas
  -- sobrecarregarem justamente a conta em comum, que e a de menos folga.
  -- Alvo 'active' e o unico que pesa (stopped/exhausted/no_profile nao consomem).
  select array_agg(coalesce(g.n, 0) order by u.ord), array_agg(coalesce(l.n, 0) order by u.ord)
    into v_load, v_local
    from unnest(v_acct) with ordinality u(acct, ord)
    left join lateral (
      select count(*)::int as n from public.ob_eng_targets t
       where t.assigned_account_id = u.acct and t.status = 'active') g on true
    left join lateral (
      select count(*)::int as n from public.ob_eng_targets t
       where t.assigned_account_id = u.acct and t.status = 'active'
         and t.routine_id = p_routine_id) l on true;

  v_base  := v_load;
  v_novos := array_fill(0, array[v_k]);
  v_redis := array_fill(0, array[v_k]);

  -- ---------------------------------------------------------------------------
  -- 3) Origem dos leads (RF-03).
  --    p_lead_ids preenchido  -> a lista (CSV ja importado, selecao manual)
  --    p_lead_ids NULO        -> os leads da campanha ob_* de origem da rotina
  --    p_lead_ids '{}'        -> nenhum lead novo: chamada so para redistribuir
  --
  --    A selecao pela campanha NAO filtra status de matricula de proposito: quem
  --    terminou a cadencia sem responder, ou cujo e-mail voltou, continua sendo um
  --    otimo alvo de aquecimento no LinkedIn. Quem pediu parada e barrado no passo
  --    6, pela supressao - que e onde essa regra tem de morar.
  -- ---------------------------------------------------------------------------
  if p_lead_ids is null then
    v_origem := 'campanha';
    select array_agg(distinct en.lead_id) into v_leads
      from public.ob_enrollments en
     where en.campaign_id = v_routine.source_campaign_id;
  elsif array_length(p_lead_ids, 1) > 0 then
    v_origem := 'lista';
    select array_agg(distinct x) into v_leads from unnest(p_lead_ids) x where x is not null;
  else
    v_origem := 'nenhuma';
  end if;

  v_leads   := coalesce(v_leads, '{}'::uuid[]);
  v_entrada := coalesce(array_length(v_leads, 1), 0);

  -- m1: contado DIRETO, nunca por subtracao. Como conta de sobra, ele absorveria
  -- em silencio qualquer linha que a classificacao viesse a perder.
  select count(*)::int into v_nao_existe
    from unnest(v_leads) x
   where not exists (select 1 from public.ob_leads l where l.id = x);

  -- ---------------------------------------------------------------------------
  -- 4) Redistribuicao dos orfaos (RF-12), ANTES dos novos: os leads que voltaram
  --    ao rodizio entram no balanceamento que os novos vao encontrar.
  -- ---------------------------------------------------------------------------
  select array_agg(t.id order by t.created_at, t.id)
    into v_orfaos
    from public.ob_eng_targets t
    left join public.ob_eng_accounts ea
      on ea.routine_id = t.routine_id and ea.unipile_account_id = t.assigned_account_id
   where t.routine_id = p_routine_id
     and t.status = 'active'
     and (t.assigned_account_id is null or coalesce(ea.is_active, false) = false);

  if v_orfaos is not null then
    foreach v_orfao in array v_orfaos loop
      -- guloso: a conta com menor carga RELATIVA ao proprio teto de reacoes.
      v_best := 1;
      for i in 2..v_k loop
        if v_load[i] / v_weight[i] < v_load[v_best] / v_weight[v_best] then v_best := i; end if;
      end loop;
      v_load[v_best]  := v_load[v_best]  + 1;
      v_redis[v_best] := v_redis[v_best] + 1;
      v_redis_tid  := v_redis_tid  || v_orfao;
      v_redis_acct := v_redis_acct || v_acct[v_best];
    end loop;
    v_redist_n := coalesce(array_length(v_redis_tid, 1), 0);
  end if;

  -- ---------------------------------------------------------------------------
  -- 5) Classificacao dos leads de entrada.
  --
  --    UMA passada so, e a MESMA no dry-run e no real - e o que faz os numeros do
  --    resumo de confirmacao (RF-16) serem os numeros que vao acontecer. Cada lead
  --    recebe UM motivo, por prioridade:
  --
  --      ja_no_alvo        ja e alvo desta rotina (nao ressuscita alvo parado)
  --      sem_linkedin      sem URL: a varredura nunca teria o que abrir
  --      empresa_bloqueada RF-09 - vem antes das outras supressoes porque e a
  --                        unica que o usuario precisa VER e decidir (bloco
  --                        canonico da secao 5 de bloqueio-empresas.md)
  --      opt_out           pediu para nao ser contatado (quatro fontes, ver abaixo)
  --      ja_respondeu      ja respondeu ao outbound (tres fontes)
  --      duplicado_pessoa  a MESMA pessoa em outra linha de ob_leads
  --      elegivel
  --
  --    'com_bounce' NAO e motivo: e um numero informativo sobre quem ENTRA. Bounce
  --    de e-mail nao e opt-out de LinkedIn - a pessoa pode so ter trocado de
  --    e-mail - mas o ob_load_campaign recusa esses leads, entao a divergencia tem
  --    de aparecer em algum lugar em vez de ser silenciosa.
  -- ---------------------------------------------------------------------------
  for v_rec in
    with base as (
      -- email_dom e comp_norm sao materializados AQUI, nao no join com a lista de
      -- bloqueio: norm_name sao tres regexp_replace, e calcula-lo dentro do join
      -- seria uma vez por (lead x empresa bloqueada) - 1,3M chamadas num lote de
      -- 24k leads contra as 54 empresas. Materializado, cada lado calcula uma vez
      -- e o casamento vira hash join.
      select l.id, l.people_id, l.created_at, l.hard_bounced,
             (l.do_not_contact or l.unsubscribed) as opt_out,
             nullif(lower(btrim(l.email)), '') as email_norm,
             public.norm_domain(split_part(lower(btrim(l.email)), '@', 2)) as email_dom,
             public.norm_name(l.company) as comp_norm,
             nullif(regexp_replace(lower(btrim(l.linkedin_url)),
                    '^https?://(www\.)?|/+$|\?.*$', '', 'g'), '') as url_norm
        from public.ob_leads l
       where l.id = any(v_leads)
    ),
    alvo as (
      -- sem filtro de status de proposito: quem foi PARADO na rotina (contrato #42)
      -- continua contando como "essa pessoa ja passou por aqui", entao a duplicata
      -- dela em outra linha de ob_leads tambem nao entra. Remover um lead nao pode
      -- ser desfeito por acidente carregando o clone dele.
      select t.lead_id, l.people_id,
             nullif(lower(btrim(l.email)), '') as email_norm,
             nullif(regexp_replace(lower(btrim(l.linkedin_url)),
                    '^https?://(www\.)?|/+$|\?.*$', '', 'g'), '') as url_norm
        from public.ob_eng_targets t
        join public.ob_leads l on l.id = t.lead_id
       where t.routine_id = p_routine_id
    ),
    bc as (
      -- norm_name calculado aqui, sobre as ~54 linhas da lista. NUNCA use a coluna
      -- bc.name_norm: ela e gerada como NULL sempre que a empresa tem dominio (52
      -- de 54 em 2026-09-10), entao o nivel "provavel" nunca casaria e a consulta
      -- devolveria zero PARECENDO que ninguem esta bloqueado (secao 4 de
      -- bloqueio-empresas.md).
      select id, company_name, motivo, domain_norm,
             public.norm_name(company_name) as nome_norm
        from public.block_company where blocked
    ),
    bloq as (
      -- Os DOIS niveis de casamento da secao 4 de bloqueio-empresas.md, cada um no
      -- seu ramo para virar hash join: com e-mail casa por DOMINIO (certeza); sem
      -- e-mail casa por NOME (provavel, admite homonimo). Os ramos sao mutuamente
      -- exclusivos por construcao; 'pri' garante dominio > nome de qualquer forma,
      -- e cada pessoa sai com no maximo UMA empresa.
      select distinct on (z.lead_id) z.lead_id, z.company_name, z.bloq_motivo, z.bloq_match
        from (
          select b.id as lead_id, bc.company_name, bc.motivo as bloq_motivo,
                 'dominio'::text as bloq_match, 1 as pri, bc.id as bc_id
            from base b join bc on bc.domain_norm = b.email_dom
           where b.email_norm is not null
          union all
          select b.id, bc.company_name, bc.motivo, 'nome'::text, 2, bc.id
            from base b join bc on bc.nome_norm = b.comp_norm
           where b.email_norm is null
        ) z
       order by z.lead_id, z.pri, z.company_name, z.bc_id
    ),
    sup as (
      -- a lista de supressao do motor e por e-mail (type='email'), gravada em
      -- minusculas - o mesmo formato de email_norm.
      select value, reason from public.ob_suppression where type = 'email'
    ),
    parou as (
      -- QUATRO fontes de "pediu parada". Os booleanos de ob_leads NAO sao
      -- preenchidos sempre: existem leads com matricula 'unsubscribed' e evento de
      -- descadastro cujo ob_leads.unsubscribed continua false (6 pessoas em
      -- 2026-09-10). Como a reacao e publica e IRREVERSIVEL, opt-out tem de ser
      -- pelo menos tao abrangente quanto "ja respondeu".
      -- 'bounce' NAO entra aqui: e-mail morto nao e recusa de contato (ver v_bounce).
      select b.id as lead_id from base b where b.opt_out
      union
      select b.id from base b join public.ob_enrollments en on en.lead_id = b.id
       where en.status in ('unsubscribed', 'do_not_contact')
      union
      select b.id from base b join public.ob_activities ac on ac.lead_id = b.id
       where ac.event_type in ('enrollment_stopped_unsubscribe', 'enrollment_stopped_complaint')
      union
      select b.id from base b join sup on sup.value = b.email_norm
       where sup.reason in ('unsubscribe', 'complaint', 'manual')
    ),
    bounce as (
      select b.id as lead_id from base b where b.hard_bounced
      union
      select b.id from base b join sup on sup.value = b.email_norm where sup.reason = 'bounce'
    ),
    respondeu as (
      -- TRES fontes, porque nenhuma sozinha cobre (medido em 2026-09-10: 95, 71 e
      -- 52 leads distintos, com interseccao parcial):
      --   ob_activities  - o evento da resposta. 'reply_received_no_stop' e resposta
      --                    igual: so quer dizer que a campanha nao tinha stop_on_reply.
      --   ob_enrollments - o status 'replied', que SO existe com stop_on_reply ligado.
      --   messages_received - a resposta em si; auto_reply (ferias/OOO) e bounce_report
      --                    NAO sao resposta de gente.
      --
      -- messages_received.lead_id e TEXT, nao uuid, e a maior parte das linhas nao e
      -- sequer uuid (vem de outra origem). O cast tem de ser b.id::text; o inverso
      -- (m.lead_id::uuid) estoura com 22P02 nessas linhas.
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
    ),
    pre as (
      select b.id, b.people_id, b.created_at, b.email_norm, b.url_norm,
             bq.company_name, bq.bloq_motivo, bq.bloq_match,
             (bo.lead_id is not null) as com_bounce,
             case
               when exists (select 1 from alvo a where a.lead_id = b.id) then 'ja_no_alvo'
               when b.url_norm is null                                   then 'sem_linkedin'
               when bq.lead_id is not null                               then 'empresa_bloqueada'
               when pr.lead_id is not null                               then 'opt_out'
               when rp.lead_id is not null                               then 'ja_respondeu'
               when exists (select 1 from alvo a
                             where a.lead_id <> b.id
                               and ( (b.email_norm is not null and a.email_norm = b.email_norm)
                                  or (b.url_norm   is not null and a.url_norm   = b.url_norm)
                                  or (b.people_id  is not null and a.people_id  = b.people_id) ))
                                                                         then 'duplicado_pessoa'
               else 'elegivel'
             end as motivo
        from base b
        left join bloq bq      on bq.lead_id = b.id
        left join parou pr     on pr.lead_id = b.id
        left join respondeu rp on rp.lead_id = b.id
        left join bounce bo    on bo.lead_id = b.id
    ),
    dedup as (
      -- Duplicata DENTRO do proprio lote. Sem isto o dry-run mentiria: no real a
      -- primeira ja estaria gravada e a segunda cairia no dedup por lead, entao os
      -- dois caminhos divergiriam justamente no numero que o usuario confirma.
      -- A particao so agrupa os elegiveis (os demais caem todos na particao NULL).
      select p.*,
             row_number() over (partition by case when p.motivo='elegivel' then p.email_norm end
                                order by p.created_at nulls last, p.id) as rn_email,
             row_number() over (partition by case when p.motivo='elegivel' then p.url_norm end
                                order by p.created_at nulls last, p.id) as rn_url,
             row_number() over (partition by case when p.motivo='elegivel' then p.people_id end
                                order by p.created_at nulls last, p.id) as rn_people
        from pre p
    )
    select d.id as lead_id, d.company_name, d.bloq_motivo, d.bloq_match, d.com_bounce,
           case when d.motivo = 'elegivel'
                 and ( (d.email_norm is not null and d.rn_email  > 1)
                    or (d.url_norm   is not null and d.rn_url    > 1)
                    or (d.people_id  is not null and d.rn_people > 1) )
                then 'duplicado_pessoa' else d.motivo end as motivo
      from dedup d
     order by d.created_at nulls last, d.id
  loop
    case v_rec.motivo
      when 'ja_no_alvo'       then v_ja_alvo   := v_ja_alvo   + 1;
      when 'sem_linkedin'     then v_sem_li    := v_sem_li    + 1;
      when 'opt_out'          then v_optout    := v_optout    + 1;
      when 'ja_respondeu'     then v_respondeu := v_respondeu + 1;
      when 'duplicado_pessoa' then v_dup       := v_dup       + 1;
      when 'empresa_bloqueada' then
        v_bloqueado := v_bloqueado + 1;
        v_key   := coalesce(v_rec.company_name, '(sem nome)');
        -- 'dominio' e certeza e nunca e rebaixado para 'nome' pelo lead seguinte
        v_match := case when v_bloq_map -> v_key ->> 'match' = 'dominio' then 'dominio'
                        else v_rec.bloq_match end;
        v_bloq_map := v_bloq_map || jsonb_build_object(v_key, jsonb_build_object(
          'company_name', v_key,
          'motivo',       v_rec.bloq_motivo,
          'match',        v_match,
          'pessoas',      coalesce((v_bloq_map -> v_key ->> 'pessoas')::int, 0) + 1));
      else
        v_eleg := v_eleg + 1;
        if v_rec.com_bounce then v_bounce := v_bounce + 1; end if;
        v_best := 1;
        for i in 2..v_k loop
          if v_load[i] / v_weight[i] < v_load[v_best] / v_weight[v_best] then v_best := i; end if;
        end loop;
        v_load[v_best]  := v_load[v_best]  + 1;
        v_novos[v_best] := v_novos[v_best] + 1;
        v_new_lead := v_new_lead || v_rec.lead_id;
        v_new_acct := v_new_acct || v_acct[v_best];
    end case;
  end loop;

  -- m1: invariante de caixa. Todo lead que existe recebe exatamente um motivo; se
  -- algum dia a classificacao perder ou duplicar uma linha, isto estoura em vez de
  -- virar um numero errado no resumo que o usuario confirma.
  if v_ja_alvo + v_sem_li + v_bloqueado + v_optout + v_respondeu + v_dup + v_eleg
     <> v_entrada - v_nao_existe then
    raise exception 'ob_eng_load_targets: classificacao inconsistente (entrada=%, inexistentes=%, classificados=%)',
      v_entrada, v_nao_existe,
      v_ja_alvo + v_sem_li + v_bloqueado + v_optout + v_respondeu + v_dup + v_eleg
      using errcode = 'XX000';
  end if;

  -- ---------------------------------------------------------------------------
  -- 6) Escrita. Nada acima tocou o banco.
  -- ---------------------------------------------------------------------------
  if p_dry_run then
    v_criados := v_eleg;
  else
    if v_redist_n > 0 then
      update public.ob_eng_targets t
         set assigned_account_id = x.acct
        from unnest(v_redis_tid, v_redis_acct) as x(tid, acct)
       where t.id = x.tid;
      get diagnostics v_redist_n = row_count;
    end if;

    if v_eleg > 0 then
      insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id,
                                         provider_id, status, next_poll_at)
      select p_routine_id, x.lead, x.acct, null, 'active', now()
        from unnest(v_new_lead, v_new_acct) as x(lead, acct)
      -- rede contra carga concorrente; o dedup de verdade e o passo 5. NUNCA vira
      -- upsert: ressuscitaria um alvo que o usuario mandou parar (contrato #42).
      on conflict (routine_id, lead_id) do nothing;
      get diagnostics v_criados = row_count;
    end if;
  end if;

  return jsonb_build_object(
    'ok',               true,
    'dry_run',          p_dry_run,
    'routine_id',       p_routine_id,
    'routine_name',     v_routine.name,
    'routine_status',   v_routine.status,
    'origem',           v_origem,
    'entrada',          v_entrada,
    'elegiveis',        v_eleg,
    'criados',          v_criados,
    'ja_no_alvo',       v_ja_alvo,
    'redistribuidos',   v_redist_n,
    'lead_inexistente', v_nao_existe,
    -- informativo, FORA de suprimidos: essas pessoas ENTRAM. E a divergencia
    -- deliberada em relacao ao ob_load_campaign, que recusa lead com bounce.
    'com_bounce',       v_bounce,
    'suprimidos_total', v_sem_li + v_bloqueado + v_optout + v_respondeu + v_dup,
    'suprimidos',       jsonb_build_object(
                          'empresa_bloqueada', v_bloqueado,
                          'opt_out',           v_optout,
                          'ja_respondeu',      v_respondeu,
                          'sem_linkedin',      v_sem_li,
                          'duplicado_pessoa',  v_dup),
    'empresas_bloqueadas', coalesce(
       (select jsonb_agg(e.value order by (e.value->>'pessoas')::int desc, e.value->>'company_name')
          from jsonb_each(v_bloq_map) e), '[]'::jsonb),
    'contas_ativas',    v_k,
    'contas_fora',      coalesce(v_fora, '[]'::jsonb),
    -- 'market' vai junto de proposito: o teto e a JANELA sao da conta, nao da
    -- rotina (contrato #21). E 'carga_total_*' e a carga da conta em TODAS as
    -- rotinas, que e o que o teto do provedor enxerga.
    'distribuicao',     coalesce(
       (select jsonb_agg(jsonb_build_object(
                 'unipile_account_id',  v_acct[ord],
                 'display_name',        v_name[ord],
                 'market',              v_mkt[ord],
                 'daily_react_cap',     v_weight[ord]::int,
                 'ja_tinha',            v_local[ord],
                 'novos',               v_novos[ord],
                 'redistribuidos',      v_redis[ord],
                 'nesta_rotina',        v_local[ord] + v_novos[ord] + v_redis[ord],
                 'carga_total_antes',   v_base[ord],
                 'carga_total_depois',  v_load[ord])
               order by ord)
          from generate_series(1, v_k) as ord), '[]'::jsonb),
    'avisos',           v_avisos);
end;
$$;

comment on function public.ob_eng_load_targets(uuid, uuid[], boolean) is
  'Carrega leads como alvos de uma rotina de engajamento (RF-03/06/09/12/16). '
  'Origem: p_lead_ids preenchido = a lista; NULL = os leads da campanha de origem '
  'da rotina; array vazio (o default) = so redistribuir. Aplica supressao (empresa '
  'bloqueada nos dois niveis, opt-out em quatro fontes, ja respondeu em tres, sem '
  'LinkedIn) e dedup por lead e por PESSOA, distribui por rodizio guloso ponderado '
  'por daily_react_cap com carga global por conta, mantendo 1 conta fixa por lead, e '
  'redistribui os orfaos das contas removidas da rotina. Bounce de e-mail NAO suprime: '
  'sai no contador informativo com_bounce. Dry-run percorre a mesma classificacao e '
  'nao escreve - os contadores sao os do resumo de confirmacao.';

-- SECURITY DEFINER que escreve alvo: so o service_role (a skill, via execute_sql).
revoke all on function public.ob_eng_load_targets(uuid, uuid[], boolean)
  from public, anon, authenticated;
grant execute on function public.ob_eng_load_targets(uuid, uuid[], boolean) to service_role;
