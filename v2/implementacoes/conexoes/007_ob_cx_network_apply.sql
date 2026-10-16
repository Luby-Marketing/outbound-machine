-- =============================================================================
-- 007_ob_cx_network_apply.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 2.0 (prd-campanha-conexoes)
--
-- Os escritores da listagem da rede (edge ob-cx-list). A edge e adaptador fino:
-- pagina a Unipile e entrega cada pagina CRUA (so os campos que a lista devolve,
-- CX-02) a estas RPCs. Tipo, minusculas, teto de texto e data saem daqui - um
-- lugar so para a regra.
--
--   ob_cx_network_apply  - UMA pagina: upsert em ob_cx_network (por conta) e
--                          insert-or-nothing em ob_cx_round_items (por rodada)
--   ob_cx_list_finish    - fecha a listagem: confere que TODO identificador visto
--                          esta na rede e na rodada, e anda criada -> listada
--   ob_cx_list_fail      - grava na trilha por que a listagem nao fechou
--
-- RETOMADA (RF-03, contrato CX-28 -> CX-29): a listagem e RELISTADA DO ZERO, o
-- cursor da Unipile nao e guardado. Razoes: a rede inteira sai em ~4 s (811
-- conexoes, 3 paginas); o cursor e opaco e da sessao do provedor (nada garante
-- que ele vale amanha); e relistar e idempotente por construcao - por isso a
-- edge grava CADA pagina, e uma interrupcao no meio so custa as paginas de novo.
-- A fase so vira 'listada' no finish, que exige o conjunto inteiro conferido no
-- banco. Que o cursor esgotou e garantia da EDGE (ela so chama o finish depois de
-- cursor = null); a RPC nao tem como saber disso.
--
-- IDEMPOTENCIA: relistar nao duplica (PK de ob_cx_network e unique de
-- ob_cx_round_items) e NAO reabre item: um item que ja existe fica como esta -
-- removido segue removido. A UNICA excecao e o que a propria listagem marcou
-- (CX-33): quem estava 'listado' e sumiu da lista vira sem_dado/'fora_da_rede' no
-- finish (sai antes de a 3.0 pagar o enriquecimento dele), e volta a 'listado' se
-- reaparecer numa relistagem. A rede so e listada em 'criada' ou 'listada'
-- (fase_invalida nas demais): conexao nova no meio do caminho entraria sem
-- enriquecimento.
--
-- QUEDA SUSPEITA (re-verificacao do review, N2): se a lista vier truncada (cursor
-- null cedo demais), marcar fora_da_rede todos os que faltaram seria silencioso. Acima
-- de 20 pessoas E de 10% dos itens da rodada, o finish fecha a fase mas NAO marca, e
-- devolve queda_suspeita = true - a decisao fica para quem le (relistar, ou confirmar
-- que a rede encolheu).
--
-- lock_timeout = 5s nas tres RPCs (re-verificacao, m4): uma chamada presa em lock
-- passaria dos 10 s do auto_explain, que loga o parametro inteiro (a pagina, com nomes).
-- O timeout do cliente da edge corta o HTTP, nao o statement; este corta a espera.
--
-- APLICADO em 2026-10-14 como ob_cx_network_apply_v1, depois do review da 2.0
-- (02_task_review.md) como ob_cx_network_apply_v2_review (_cx_page qualificada em
-- pg_temp, fora_da_rede marcado e desfeito) e, depois da re-verificacao, como
-- ob_cx_network_apply_v3_queda (queda suspeita + lock_timeout). Este arquivo ja reflete
-- o estado final.
--
-- dry_run DEFAULT true e ultimo argumento (CX-23); NULL e recusado. Em dry_run
-- nada e escrito, nem evento: as contagens sao "o que aconteceria".
--
-- Blindagem: SECURITY DEFINER, search_path fixo, EXECUTE so para service_role.
-- Coberta pela suite 006 (por prefixo) e pela 007.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Normalizacao do identificador - a MESMA nas tres funcoes e na edge
-- -----------------------------------------------------------------------------
-- lower(btrim()) como o ob_norm_linkedin do motor (CX-28); sem decodificar %xx,
-- porque o ob_norm_linkedin tambem nao decodifica - e assim que o lead casa.
-- Devolve NULL para o que o CHECK das tabelas recusaria: o item vira
-- sem_identificador, nunca erro da pagina inteira.
create or replace function public.ob_cx_norm_identifier(p text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case when v ~ '^[^/\s?#]+$' and char_length(v) <= 200 then v end
    from (select lower(btrim(coalesce(p, ''))) as v) s
$$;

comment on function public.ob_cx_norm_identifier(text) is
  'Identificador publico do LinkedIn como a feature conexoes o guarda: lower(btrim()), sem /, espaco, ? ou # '
  '(CHECK de ob_cx_network / ob_cx_round_items). NULL = invalido. A edge ob-cx-list espelha esta regra.';

-- -----------------------------------------------------------------------------
-- 1) ob_cx_network_apply - uma pagina
-- -----------------------------------------------------------------------------
-- p_items: o array `items` da pagina, com SO as chaves que a lista devolve
-- (first_name, last_name, headline, public_identifier, public_profile_url,
-- created_at, member_id, member_urn, connection_urn). Chave a mais e ignorada.
-- created_at da Unipile e NUMERO em milissegundos (o ob_li_reconcile_accepts ja
-- le assim) = quando a conexao foi aceita -> connected_at.
create or replace function public.ob_cx_network_apply(
  p_round_id uuid,
  p_items    jsonb,
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round      public.ob_cx_rounds%rowtype;
  v_recebidos  integer;
  v_validos    integer;
  v_sem_id     integer;
  v_repetidos  integer;
  v_data_inv   integer;
  v_novos_rede integer := 0;
  v_atual_rede integer := 0;
  v_novos_item integer := 0;
  v_voltaram   integer := 0;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'pagina_invalida: a pagina tem de ser um array de itens' using errcode = '22023';
  end if;
  v_recebidos := jsonb_array_length(p_items);
  if v_recebidos > 1000 then
    raise exception 'pagina_invalida: % itens numa pagina (o teto e 1000)', v_recebidos using errcode = '22023';
  end if;

  -- FOR UPDATE: serializa com o finish da mesma rodada (a fase nao muda no meio).
  select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase not in ('criada','listada') then
    raise exception 'fase_invalida: a rede so e listada com a rodada em criada ou listada (esta em %)', v_round.phase
      using errcode = '22023';
  end if;

  -- Parse num lugar so. Item que nao e objeto conta como sem identificador.
  -- _cx_page guarda a pagina JA sem repeticao: so pessoas validas, uma linha cada.
  -- Qualificada em pg_temp: com search_path = public, pg_temp o nome solto resolveria
  -- em public primeiro, numa funcao SECURITY DEFINER.
  create temp table if not exists pg_temp._cx_page (
    pid text primary key, first_name text, last_name text, headline text, public_profile_url text,
    member_id text, member_urn text, connection_urn text, connected_at timestamptz
  ) on commit drop;
  truncate pg_temp._cx_page;

  with parsed as (
    select e.ord,
           public.ob_cx_norm_identifier(case when jsonb_typeof(e.x) = 'object' then e.x->>'public_identifier' end) as pid,
           left(nullif(btrim(e.x->>'first_name'), ''), 200)         as first_name,
           left(nullif(btrim(e.x->>'last_name'), ''), 200)          as last_name,
           left(nullif(btrim(e.x->>'headline'), ''), 500)           as headline,
           left(nullif(btrim(e.x->>'public_profile_url'), ''), 300) as public_profile_url,
           left(nullif(btrim(e.x->>'member_id'), ''), 100)          as member_id,
           left(nullif(btrim(e.x->>'member_urn'), ''), 200)         as member_urn,
           left(nullif(btrim(e.x->>'connection_urn'), ''), 200)     as connection_urn,
           t.ts                                                     as connected_at,
           (jsonb_typeof(e.x) = 'object' and coalesce(jsonb_typeof(e.x->'created_at'), 'null') <> 'null'
            and t.ts is null)                                       as data_invalida
      from jsonb_array_elements(p_items) with ordinality as e(x, ord)
      cross join lateral (
        -- So numero (ms) dentro de uma janela plausivel: 2003 (LinkedIn) ate amanha.
        -- Fora disso nao e "data errada gravada": e NULL e conta em data_invalida.
        select case
                 when jsonb_typeof(e.x) = 'object' and jsonb_typeof(e.x->'created_at') = 'number'
                      and (e.x->>'created_at')::numeric
                          between 1041379200000 and extract(epoch from now() + interval '1 day') * 1000
                 then to_timestamp((e.x->>'created_at')::numeric / 1000.0)
               end as ts
      ) t
  ), ins as (
    -- Mesma pessoa duas vezes na pagina: vale a ULTIMA ocorrencia.
    insert into pg_temp._cx_page
    select distinct on (pid) pid, first_name, last_name, headline, public_profile_url,
           member_id, member_urn, connection_urn, connected_at
      from parsed
     where pid is not null
     order by pid, ord desc
    returning 1
  )
  select (select count(*) from parsed where pid is null),
         (select count(*) from parsed where data_invalida),
         (select count(*) from ins)
    into v_sem_id, v_data_inv, v_validos;
  v_repetidos := v_recebidos - v_sem_id - v_validos;

  if p_dry_run then
    select count(*) filter (where n.public_identifier is null),
           count(*) filter (where n.public_identifier is not null),
           count(*) filter (where it.public_identifier is null),
           count(*) filter (where it.status = 'sem_dado' and it.motivo = 'fora_da_rede')
      into v_novos_rede, v_atual_rede, v_novos_item, v_voltaram
      from pg_temp._cx_page p
      left join public.ob_cx_network n
        on n.unipile_account_id = v_round.unipile_account_id and n.public_identifier = p.pid
      left join public.ob_cx_round_items it
        on it.round_id = p_round_id and it.public_identifier = p.pid
     where p.pid is not null;
  else
    -- A lista e a fonte: valor novo vence, mas valor ausente nao apaga o que ja
    -- havia. first_seen_at nunca muda; last_seen_at marca esta listagem.
    with up as (
      insert into public.ob_cx_network as n
        (unipile_account_id, public_identifier, first_name, last_name, headline, public_profile_url,
         member_id, member_urn, connection_urn, connected_at)
      select v_round.unipile_account_id, p.pid, p.first_name, p.last_name, p.headline, p.public_profile_url,
             p.member_id, p.member_urn, p.connection_urn, p.connected_at
        from pg_temp._cx_page p
       where p.pid is not null
      on conflict (unipile_account_id, public_identifier) do update
        set first_name         = coalesce(excluded.first_name, n.first_name),
            last_name          = coalesce(excluded.last_name, n.last_name),
            headline           = coalesce(excluded.headline, n.headline),
            public_profile_url = coalesce(excluded.public_profile_url, n.public_profile_url),
            member_id          = coalesce(excluded.member_id, n.member_id),
            member_urn         = coalesce(excluded.member_urn, n.member_urn),
            connection_urn     = coalesce(excluded.connection_urn, n.connection_urn),
            connected_at       = coalesce(excluded.connected_at, n.connected_at),
            last_seen_at       = now()
      returning (xmax = 0) as inserido
    )
    select count(*) filter (where inserido), count(*) filter (where not inserido)
      into v_novos_rede, v_atual_rede
      from up;

    -- O item que ja existe fica como esta - inclusive removido. So volta a 'listado'
    -- quem a PROPRIA listagem tinha tirado por sumir da rede (CX-33) e reapareceu.
    with ins as (
      insert into public.ob_cx_round_items as it (round_id, public_identifier)
      select p_round_id, p.pid from pg_temp._cx_page p where p.pid is not null
      on conflict (round_id, public_identifier) do update
        set status = 'listado', motivo = null
        where it.status = 'sem_dado' and it.motivo = 'fora_da_rede'
      returning (xmax = 0) as inserido
    )
    select count(*) filter (where inserido), count(*) filter (where not inserido)
      into v_novos_item, v_voltaram
      from ins;
  end if;

  return jsonb_build_object(
    'dry_run',            p_dry_run,
    'round_id',           p_round_id,
    'fase',               v_round.phase,
    'recebidos',          v_recebidos,
    'validos',            v_validos,
    'sem_identificador',  v_sem_id,
    'repetidos',          v_repetidos,
    'data_invalida',      v_data_inv,
    'novos_na_rede',      v_novos_rede,
    'atualizados_na_rede', v_atual_rede,
    'novos_na_rodada',    v_novos_item,
    'voltaram_a_rede',    v_voltaram
  );
end;
$$;

comment on function public.ob_cx_network_apply(uuid, jsonb, boolean) is
  'Grava UMA pagina da listagem da rede (edge ob-cx-list): upsert em ob_cx_network por (conta, identificador) e '
  'insert-or-nothing em ob_cx_round_items (so desfaz o fora_da_rede da propria listagem). Idempotente; nao reabre '
  'item revisado. So em criada/listada. Normaliza '
  'identificador, tetos de texto e created_at (ms). dry_run DEFAULT TRUE.';

-- -----------------------------------------------------------------------------
-- 2) ob_cx_list_finish - fecha a listagem
-- -----------------------------------------------------------------------------
-- Chamada SO depois de o cursor vir null. p_identifiers e o conjunto INTEIRO de
-- identificadores que a edge viu nesta listagem: e contra ele que se prova "sem
-- item perdido" - cada um tem de estar na rede da conta e nos itens da rodada.
-- p_contadores sao os numeros que a edge somou pagina a pagina; vao para a trilha
-- so as chaves conhecidas, como numero (nunca texto de perfil).
create or replace function public.ob_cx_list_finish(
  p_round_id    uuid,
  p_identifiers text[],
  p_paginas     integer,
  p_contadores  jsonb   default '{}'::jsonb,
  p_actor       text    default 'ob-cx-list',
  p_dry_run     boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round        public.ob_cx_rounds%rowtype;
  v_ids          text[];
  v_brutos       integer := coalesce(cardinality(p_identifiers), 0);
  v_itens        integer;
  v_falta_rede   integer;
  v_falta_rodada integer;
  v_fora         integer;
  v_marcar       integer;
  v_total_itens  integer;
  v_suspeita     boolean;
  v_fase_nova    text;
  v_actor        text := btrim(coalesce(p_actor, ''));
  v_cont         jsonb := '{}'::jsonb;
  v_k            text;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem fechou a listagem' using errcode = '22023';
  end if;
  if p_paginas is null or p_paginas < 1 then
    raise exception 'paginas_invalidas: a listagem fechada leu ao menos uma pagina (veio %)', p_paginas
      using errcode = '22023';
  end if;
  if v_brutos > 50000 then
    raise exception 'lista_grande_demais: % identificadores (o teto e 50000)', v_brutos using errcode = '22023';
  end if;

  select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase not in ('criada','listada') then
    raise exception 'fase_invalida: a rede so e listada com a rodada em criada ou listada (esta em %)', v_round.phase
      using errcode = '22023';
  end if;

  select coalesce(array_agg(distinct n), '{}') into v_ids
    from unnest(coalesce(p_identifiers, '{}')) u(x)
    cross join lateral (select public.ob_cx_norm_identifier(u.x) as n) s
   where s.n is not null;
  v_itens := cardinality(v_ids);

  -- Lista vazia e FALHA, nunca "essa conta nao tem conexoes" (a armadilha do 201
  -- com zero linha). A fase nao anda.
  if v_itens = 0 then
    raise exception 'rede_vazia: a listagem terminou sem nenhuma conexao valida (% recebidas)', v_brutos
      using errcode = '22023';
  end if;

  select count(*) filter (where n.public_identifier is null),
         count(*) filter (where it.public_identifier is null)
    into v_falta_rede, v_falta_rodada
    from unnest(v_ids) u(pid)
    left join public.ob_cx_network n
      on n.unipile_account_id = v_round.unipile_account_id and n.public_identifier = u.pid
    left join public.ob_cx_round_items it
      on it.round_id = p_round_id and it.public_identifier = u.pid;

  -- Ja estava na rodada e esta listagem nao viu (desconectou desde a anterior?).
  -- v_fora conta todos; v_marcar, os que ainda estao 'listado' - esses saem como
  -- sem_dado/'fora_da_rede' (CX-33), para a 3.0 nao pagar o enriquecimento de quem
  -- nao e mais conexao. Item em qualquer outro estado (removido, inclusive) nao e tocado.
  select count(*), count(*) filter (where it.status = 'listado')
    into v_fora, v_marcar
    from public.ob_cx_round_items it
    left join unnest(v_ids) u(pid) on u.pid = it.public_identifier
   where it.round_id = p_round_id and u.pid is null;
  select count(*) into v_total_itens from public.ob_cx_round_items where round_id = p_round_id;
  -- N2: lista truncada parece rede que encolheu. Queda grande nao marca ninguem.
  v_suspeita := v_marcar > 20 and v_marcar > 0.10 * v_total_itens;

  if not p_dry_run and (v_falta_rede > 0 or v_falta_rodada > 0) then
    raise exception 'contagem_divergente: % identificadores vistos e % fora da rede / % fora da rodada - relistar',
      v_itens, v_falta_rede, v_falta_rodada using errcode = '22023';
  end if;

  if jsonb_typeof(p_contadores) = 'object' then
    foreach v_k in array array['novos_na_rodada','novos_na_rede','atualizados_na_rede','sem_identificador',
                                'repetidos','data_invalida','recebidos','voltaram_a_rede','ms'] loop
      if jsonb_typeof(p_contadores->v_k) = 'number' then
        v_cont := v_cont || jsonb_build_object(v_k, p_contadores->v_k);
      end if;
    end loop;
  end if;

  v_fase_nova := 'listada';

  if not p_dry_run then
    if v_round.phase = 'criada' then
      update public.ob_cx_rounds set phase = 'listada' where id = p_round_id;
    end if;
    -- Anti-join (nao `<> all(v_ids)`): numa rede de 30 mil, a comparacao item a item
    -- passaria dos 10 s do auto_explain, que loga o parametro inteiro.
    if not v_suspeita then
      update public.ob_cx_round_items it
         set status = 'sem_dado', motivo = 'fora_da_rede'
        from (select x.id
                from public.ob_cx_round_items x
                left join unnest(v_ids) u(pid) on u.pid = x.public_identifier
               where x.round_id = p_round_id and x.status = 'listado' and u.pid is null) f
       where it.id = f.id;
    end if;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, 'listada', 'rede_listada', v_actor,
            v_cont || jsonb_build_object('paginas', p_paginas, 'itens', v_itens,
                                         'fora_desta_listagem', v_fora,
                                         'marcados_fora_da_rede', case when v_suspeita then 0 else v_marcar end,
                                         'queda_suspeita', v_suspeita,
                                         'relistagem', v_round.phase = 'listada'));
  end if;

  return jsonb_build_object(
    'dry_run',             p_dry_run,
    'round_id',            p_round_id,
    'fase_anterior',       v_round.phase,
    'fase',                case when p_dry_run then v_round.phase else v_fase_nova end,
    'fase_se_gravar',      v_fase_nova,
    'paginas',             p_paginas,
    'itens',               v_itens,
    'faltam_na_rede',      v_falta_rede,
    'faltam_na_rodada',    v_falta_rodada,
    'fora_desta_listagem', v_fora,
    'marcados_fora_da_rede', case when v_suspeita then 0 else v_marcar end,
    'queda_suspeita',      v_suspeita,
    'relistagem',          v_round.phase = 'listada'
  );
end;
$$;

comment on function public.ob_cx_list_finish(uuid, text[], integer, jsonb, text, boolean) is
  'Fecha a listagem da rede depois do cursor esgotado: confere que cada identificador visto esta em ob_cx_network '
  'e em ob_cx_round_items (contagem_divergente se nao), recusa lista vazia (rede_vazia), anda criada -> listada, '
  'marca sem_dado/fora_da_rede quem estava listado e sumiu da lista (menos numa queda suspeita: > 20 e > 10%), e '
  'grava o evento rede_listada. dry_run DEFAULT TRUE.';

-- -----------------------------------------------------------------------------
-- 3) ob_cx_list_fail - a trilha da falha
-- -----------------------------------------------------------------------------
-- A fase NAO anda. Grava o motivo nomeado (chave_recusada, conta_desconectada,
-- http_429, rede_vazia, ...) e um detalhe so com chaves conhecidas, para a skill
-- dizer em portugues por que a rodada parou - e o que fazer.
create or replace function public.ob_cx_list_fail(
  p_round_id uuid,
  p_motivo   text,
  p_detalhe  jsonb   default '{}'::jsonb,
  p_actor    text    default 'ob-cx-list',
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round  public.ob_cx_rounds%rowtype;
  v_motivo text := btrim(coalesce(p_motivo, ''));
  v_actor  text := btrim(coalesce(p_actor, ''));
  v_det    jsonb := '{}'::jsonb;
  v_k      text;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_motivo !~ '^[a-z0-9_]{1,60}$' then
    raise exception 'motivo_invalido: o motivo e um codigo (a-z, 0-9, _), veio "%"', left(v_motivo, 80)
      using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem registrou a falha' using errcode = '22023';
  end if;

  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;

  if jsonb_typeof(p_detalhe) = 'object' then
    foreach v_k in array array['http','pagina','paginas_lidas','itens_lidos','ms'] loop
      if jsonb_typeof(p_detalhe->v_k) = 'number' then
        v_det := v_det || jsonb_build_object(v_k, p_detalhe->v_k);
      end if;
    end loop;
    -- O tipo do erro do provedor ("errors/disconnected_account"), nunca corpo.
    if jsonb_typeof(p_detalhe->'tipo') = 'string' then
      v_det := v_det || jsonb_build_object('tipo', left(p_detalhe->>'tipo', 100));
    end if;
  end if;

  if not p_dry_run then
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'listagem_falhou', v_actor,
            v_det || jsonb_build_object('motivo', v_motivo));
  end if;

  return jsonb_build_object('dry_run', p_dry_run, 'round_id', p_round_id, 'fase', v_round.phase,
                            'motivo', v_motivo, 'detalhe', v_det);
end;
$$;

comment on function public.ob_cx_list_fail(uuid, text, jsonb, text, boolean) is
  'Registra em ob_cx_events (listagem_falhou) por que a listagem da rede nao fechou, com motivo nomeado e detalhe '
  'so numerico + tipo do erro. Nao anda a fase. dry_run DEFAULT TRUE.';

-- -----------------------------------------------------------------------------
-- 4) Blindagem: EXECUTE so para service_role
-- -----------------------------------------------------------------------------
revoke all on function public.ob_cx_norm_identifier(text) from public, anon, authenticated;
revoke all on function public.ob_cx_network_apply(uuid, jsonb, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_list_finish(uuid, text[], integer, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_list_fail(uuid, text, jsonb, text, boolean) from public, anon, authenticated;

grant execute on function public.ob_cx_norm_identifier(text) to service_role;
grant execute on function public.ob_cx_network_apply(uuid, jsonb, boolean) to service_role;
grant execute on function public.ob_cx_list_finish(uuid, text[], integer, jsonb, text, boolean) to service_role;
grant execute on function public.ob_cx_list_fail(uuid, text, jsonb, text, boolean) to service_role;
