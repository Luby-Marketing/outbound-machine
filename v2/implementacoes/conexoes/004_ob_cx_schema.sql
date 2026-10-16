-- =============================================================================
-- 004_ob_cx_schema.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 1.0 (prd-campanha-conexoes)
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- Spec:    tasks/prd-campanha-conexoes/techspec.md, secao "Modelos de dados",
--          com as decisoes 9, 12, 13 e 14 de tasks.md incorporadas.
-- PRD:     RF-02, RF-03, RF-04, RF-11, RF-13, RF-14, RF-23, RF-26, RF-32
--
-- Migration ADITIVA: so cria objetos novos. Nenhuma tabela ou funcao viva do
-- motor e alterada; as FKs para li_senders / ob_campaigns / ob_leads so criam
-- dependencia DESTAS tabelas para aquelas, nunca o contrario.
--
-- INERTE: nada chama estes objetos ao fim da 1.0. As RPCs que criam a rodada e
-- mantem o catalogo estao na 005.
--
-- Contratos desta migration: CX-17 a CX-25 em conexoes/README.md.
--
-- APLICADO em 2026-10-14 como ob_cx_schema_v1, depois da suite 004 (asercao 31)
-- ob_cx_schema_v1_revoke_maintain, e depois do review da 1.0 (01_task_review.md)
-- ob_cx_review_1_0 (identificador em minusculas, tetos de texto, guarda da rodada
-- congelando id/campanha e conferindo a voz, indice da FK da voz). Este arquivo ja
-- reflete o estado final.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) ob_offers_luby - o catalogo de ofertas (RF-13/RF-14, decisao 14)
-- -----------------------------------------------------------------------------
-- Objeto DO MOTOR, nao desta feature: serve qualquer campanha que cruze oferta
-- com lista. Nome explicito porque existem nove tabelas offer_* / ob_offer_* da
-- Talent Pool com outro significado de "oferta" (candidato ofertado a cliente).
-- Nada ali e reusado.
--
-- Os CHECKs sao a ultima linha; a validacao legivel (o que falta, em portugues)
-- esta na RPC ob_offers_luby_upsert (005). Escritor unico: as duas RPCs da 005.
create table if not exists public.ob_offers_luby (
  id                 text        primary key,
  name               text        not null,
  resolve            text        not null,
  para_quem          text        not null,
  sinais             text[]      not null,
  contraindicacoes   text[]      not null,
  active             boolean     not null default true,
  -- Sobe a cada edicao que muda conteudo. Vai para dentro do offer_snapshot da
  -- rodada: e por ele que se sabe QUAL texto da oferta uma rodada usou.
  version            integer     not null default 1,
  created_by         text,
  updated_by         text,
  disabled_at        timestamptz,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),

  constraint ob_offers_luby_id_slug_check
    check (id ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and char_length(id) <= 60),
  constraint ob_offers_luby_name_check
    check (char_length(btrim(name)) between 1 and 120),
  constraint ob_offers_luby_resolve_check
    check (char_length(btrim(resolve)) > 0),
  constraint ob_offers_luby_para_quem_check
    check (char_length(btrim(para_quem)) > 0),
  -- cardinality >= 1 e nenhum elemento NULL. Elemento em branco e barrado na RPC
  -- (CHECK nao aceita subconsulta sobre o array).
  constraint ob_offers_luby_sinais_check
    check (cardinality(sinais) >= 1 and array_position(sinais, null) is null),
  constraint ob_offers_luby_contraindicacoes_check
    check (cardinality(contraindicacoes) >= 1 and array_position(contraindicacoes, null) is null),
  constraint ob_offers_luby_version_check
    check (version >= 1),
  constraint ob_offers_luby_disabled_check
    check (active or disabled_at is not null)
);

comment on table public.ob_offers_luby is
  'Catalogo de ofertas de SERVICO da Luby (RF-13/14), mantido pela conversa via ob_offers_luby_upsert / '
  'ob_offers_luby_disable. Objeto do motor, nao da feature conexoes. NAO confundir com offer_* / ob_offer_* da '
  'Talent Pool. Editar oferta NAO altera rodada ja criada: a rodada carrega offer_snapshot.';
comment on column public.ob_offers_luby.version is
  'Sobe a cada edicao que muda conteudo. Copiado para ob_cx_rounds.offer_snapshot.version.';

-- -----------------------------------------------------------------------------
-- 2) ob_cx_voices - o cartao de voz do dono da rede (RF-23, decisao 9)
-- -----------------------------------------------------------------------------
-- Por conta. No maximo UM cartao aprovado por conta (indice unico parcial). A
-- rodada nao le esta tabela para escrever: ela congela o cartao que usou em
-- ob_cx_rounds.voice_snapshot. Aprovar voz nova vale da proxima rodada em diante.
-- A RPC de criar/aprovar e da 6.0.
create table if not exists public.ob_cx_voices (
  id                 uuid        primary key default gen_random_uuid(),
  unipile_account_id text        not null,
  status             text        not null default 'rascunho',
  -- O cartao destilado (tom, tamanho de frase, tratamento, o que evita...).
  card               jsonb       not null,
  -- De onde o cartao saiu: contagens (posts lidos, exemplos colados), nunca o
  -- texto dos posts.
  source             jsonb       not null default '{}'::jsonb,
  approved_at        timestamptz,
  approved_by        text,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),

  constraint ob_cx_voices_status_check
    check (status in ('rascunho','aprovado','arquivado')),
  constraint ob_cx_voices_card_check
    check (jsonb_typeof(card) = 'object' and card <> '{}'::jsonb and char_length(card::text) <= 4096),
  constraint ob_cx_voices_source_check
    check (jsonb_typeof(source) = 'object' and char_length(source::text) <= 2048),
  constraint ob_cx_voices_approved_check
    check (status <> 'aprovado' or (approved_at is not null and approved_by is not null)),
  constraint ob_cx_voices_unipile_account_id_fkey
    foreign key (unipile_account_id) references public.li_senders (unipile_account_id) on delete no action
);

create unique index if not exists uidx_ob_cx_voices_one_approved
  on public.ob_cx_voices (unipile_account_id)
  where status = 'aprovado';
-- Indice da FK (o parcial acima nao serve a checagem de li_senders).
create index if not exists idx_ob_cx_voices_account
  on public.ob_cx_voices (unipile_account_id);

comment on table public.ob_cx_voices is
  'Cartao de voz por conta (RF-23). No maximo um aprovado por conta (uidx_ob_cx_voices_one_approved). A rodada '
  'congela o cartao em ob_cx_rounds.voice_snapshot: aprovar voz nova nao muda rodada aprovada nem campanha no ar.';

-- -----------------------------------------------------------------------------
-- 3) ob_cx_rounds - a rodada (RF-02/03/04/26, decisoes 9 e 12)
-- -----------------------------------------------------------------------------
create table if not exists public.ob_cx_rounds (
  id                 uuid        primary key default gen_random_uuid(),

  -- O REMETENTE e o dono da rede (RF-02): as conexoes sao dele.
  unipile_account_id text        not null,

  -- RF-14: a rodada nunca le o catalogo para decidir. offer_snapshot e a copia
  -- feita na criacao; offer_id fica so para rastreio e para o RF-32 (mesma
  -- pessoa, mesma oferta).
  offer_id           text        not null,
  offer_snapshot     jsonb       not null,

  -- Decisao 9: o cartao de voz usado, congelado. Nulo ate a fase 'voz'.
  voice_id           uuid,
  voice_snapshot     jsonb,

  -- RF-26: idioma da rodada inteira. Sem default de proposito: o default do
  -- motor e ingles fixo, e rodada sem idioma NAO NASCE.
  language           text        not null,

  phase              text        not null default 'criada',
  phase_changed_at   timestamptz not null default now(),
  aborted_reason     text,

  -- Corte por nota: aplicado na PONTUACAO (5.0), nao na triagem - a nota so
  -- existe depois do score (decisao 21). Default fixado com a dona em 14/10.
  cut_score          smallint    not null default 70,

  -- UM teto so para a rodada (decisao 24 / M13): Apify E OpenRouter saem do
  -- mesmo budget_usd. spent_usd e custo REAL. Nao ha CHECK spent <= budget de
  -- proposito: o registro do custo real nunca pode ser recusado - o teto duro
  -- esta no proprio run (maxTotalChargeUsd), e a view mostra o estouro.
  budget_usd         numeric(10,2) not null default 15,
  spent_usd          numeric(12,4) not null default 0,

  -- Lote das linhas em ob_leads (variables._src), unico.
  batch_label        text        not null,
  -- Chave-copy NAMESPACED por rodada (CX-06). Coluna GERADA: nao ha como gravar
  -- outro valor. SEM HIFEN - o gen-li-copy substitui com /\{(\w+)\}/g.
  copy_slug_prefix   text        generated always as ('cx' || left(id::text, 8)) stored,

  campaign_id        uuid,

  created_by         text        not null,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),

  constraint ob_cx_rounds_language_check
    check (language in ('pt-BR','en-US')),
  constraint ob_cx_rounds_phase_check
    check (phase in ('criada','listada','enriquecendo','triada','pontuada','revisao1',
                     'voz','copy','revisao2','campanha_pausada','ativada','abortada')),
  constraint ob_cx_rounds_cut_score_check
    check (cut_score between 0 and 100),
  constraint ob_cx_rounds_budget_check
    check (budget_usd > 0),
  constraint ob_cx_rounds_spent_check
    check (spent_usd >= 0),
  constraint ob_cx_rounds_offer_snapshot_check
    check (jsonb_typeof(offer_snapshot) = 'object'
           and offer_snapshot ?& array['id','name','resolve','para_quem','sinais','contraindicacoes','version']
           and offer_snapshot->>'id' = offer_id),
  constraint ob_cx_rounds_voice_snapshot_check
    check (voice_snapshot is null or jsonb_typeof(voice_snapshot) = 'object'),
  -- Do copy em diante a voz tem de estar congelada (o copy e escrito com ela).
  constraint ob_cx_rounds_voice_required_check
    check (phase not in ('copy','revisao2','campanha_pausada','ativada') or voice_snapshot is not null),
  constraint ob_cx_rounds_campaign_required_check
    check (phase not in ('campanha_pausada','ativada') or campaign_id is not null),
  constraint ob_cx_rounds_aborted_check
    check (phase <> 'abortada' or char_length(btrim(coalesce(aborted_reason, ''))) > 0),
  constraint ob_cx_rounds_copy_slug_prefix_check
    check (copy_slug_prefix ~ '^cx[0-9a-f]{8}$'),
  constraint ob_cx_rounds_batch_label_check
    check (batch_label ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  constraint ob_cx_rounds_created_by_check
    check (char_length(btrim(created_by)) > 0),
  constraint ob_cx_rounds_batch_label_key unique (batch_label),
  -- 8 hex do uuid podem colidir entre rodadas; colidir aqui faria duas rodadas
  -- lerem a copy uma da outra no pool compartilhado de ob_leads.
  constraint ob_cx_rounds_copy_slug_prefix_key unique (copy_slug_prefix),

  constraint ob_cx_rounds_unipile_account_id_fkey
    foreign key (unipile_account_id) references public.li_senders (unipile_account_id) on delete no action,
  constraint ob_cx_rounds_offer_id_fkey
    foreign key (offer_id) references public.ob_offers_luby (id) on delete no action,
  constraint ob_cx_rounds_voice_id_fkey
    foreign key (voice_id) references public.ob_cx_voices (id) on delete no action,
  constraint ob_cx_rounds_campaign_id_fkey
    foreign key (campaign_id) references public.ob_campaigns (id) on delete no action
);

comment on table public.ob_cx_rounds is
  'Uma rodada de /gerar-campanha-conexoes: conta (o remetente), uma oferta congelada em offer_snapshot, idioma '
  'explicito, fase persistida (o que a torna retomavel, RF-03) e um teto de gasto unico. Criada SO por '
  'ob_cx_round_create. Acompanhamento: view ob_cx_round_status.';
comment on column public.ob_cx_rounds.phase is
  'criada -> listada -> enriquecendo -> triada -> pontuada -> revisao1 -> voz -> copy -> revisao2 -> '
  'campanha_pausada -> ativada, mais abortada. ativada e abortada sao terminais (trigger).';
comment on column public.ob_cx_rounds.copy_slug_prefix is
  'Prefixo das chaves de copy em ob_leads.variables e dos prompt_id da campanha: <prefix>_t<n>. Gerado do id, '
  'sem hifen (CX-06), unico.';
comment on column public.ob_cx_rounds.spent_usd is
  'Custo REAL acumulado de Apify + OpenRouter (um teto so, budget_usd). Nunca o projetado.';

create index if not exists idx_ob_cx_rounds_account
  on public.ob_cx_rounds (unipile_account_id, created_at desc);
create index if not exists idx_ob_cx_rounds_offer
  on public.ob_cx_rounds (offer_id);
create index if not exists idx_ob_cx_rounds_voice
  on public.ob_cx_rounds (voice_id) where voice_id is not null;
create index if not exists idx_ob_cx_rounds_campaign
  on public.ob_cx_rounds (campaign_id) where campaign_id is not null;

-- Guarda da rodada: o que foi congelado na criacao nao muda (inclusive o id, de
-- onde sai a chave-copy); a campanha, uma vez ligada, nao troca; fases terminais
-- nao se reabrem; a voz so e congelada ao entrar em (ou durante) 'voz', e tem de
-- ser um cartao APROVADO da PROPRIA conta, copiado como esta; e phase_changed_at
-- acompanha a fase (e dela que sai a "idade da fase").
-- A ORDEM das fases nao e imposta de proposito: as tarefas 5.0-7.0 podem precisar
-- voltar uma fase (refazer a copy, por exemplo). Quem anda a fase grava o evento.
create or replace function public.ob_cx_rounds_guard()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_voz public.ob_cx_voices%rowtype;
begin
  if new.id is distinct from old.id
     or new.unipile_account_id is distinct from old.unipile_account_id
     or new.offer_id       is distinct from old.offer_id
     or new.offer_snapshot is distinct from old.offer_snapshot
     or new.language       is distinct from old.language
     or new.batch_label    is distinct from old.batch_label
     or new.created_by     is distinct from old.created_by
     or new.created_at     is distinct from old.created_at then
    raise exception 'rodada_congelada: id, conta, oferta, offer_snapshot, idioma e lote da rodada % nao mudam depois de criada', old.id
      using errcode = '22023';
  end if;

  if old.campaign_id is not null and new.campaign_id is distinct from old.campaign_id then
    raise exception 'campanha_congelada: a rodada % ja esta ligada a campanha %', old.id, old.campaign_id
      using errcode = '22023';
  end if;

  if old.phase in ('ativada','abortada') and new.phase is distinct from old.phase then
    raise exception 'fase_terminal: a rodada % esta em %, que e terminal', old.id, old.phase
      using errcode = '22023';
  end if;

  if (new.voice_snapshot is distinct from old.voice_snapshot
      or new.voice_id    is distinct from old.voice_id)
     and old.phase not in ('revisao1','voz') then
    raise exception 'voz_congelada: o cartao de voz so e fixado ao entrar na fase voz (rodada % esta em %)', old.id, old.phase
      using errcode = '22023';
  end if;

  if new.voice_snapshot is distinct from old.voice_snapshot
     or new.voice_id    is distinct from old.voice_id then
    select * into v_voz from public.ob_cx_voices where id = new.voice_id;
    if new.voice_id is null or new.voice_snapshot is null or not found
       or v_voz.unipile_account_id <> new.unipile_account_id
       or v_voz.status <> 'aprovado'
       or v_voz.card <> new.voice_snapshot then
      raise exception 'voz_invalida: a rodada % so congela um cartao APROVADO da propria conta, copiado como esta', old.id
        using errcode = '22023';
    end if;
  end if;

  if new.phase is distinct from old.phase then
    new.phase_changed_at := now();
  end if;
  return new;
end;
$$;

revoke all on function public.ob_cx_rounds_guard() from public, anon, authenticated;

drop trigger if exists trg_ob_cx_rounds_guard on public.ob_cx_rounds;
create trigger trg_ob_cx_rounds_guard before update on public.ob_cx_rounds
  for each row execute function public.ob_cx_rounds_guard();

-- -----------------------------------------------------------------------------
-- 4) ob_cx_network - a rede listada por conta (cache idempotente, 2.0)
-- -----------------------------------------------------------------------------
-- So os campos que a lista DEVOLVE (CX-02). Nao ha empresa, cargo nem
-- experiencia aqui - eles nao existem na lista. profile_picture_url nao e
-- guardado (nao decide nada).
create table if not exists public.ob_cx_network (
  unipile_account_id text        not null,
  public_identifier  text        not null,
  first_name         text,
  last_name          text,
  headline           text,
  public_profile_url text,
  member_id          text,
  member_urn         text,
  connection_urn     text,
  -- created_at da Unipile = quando a conexao foi aceita. Material honesto do copy.
  connected_at       timestamptz,
  first_seen_at      timestamptz not null default now(),
  last_seen_at       timestamptz not null default now(),

  constraint ob_cx_network_pkey primary key (unipile_account_id, public_identifier),
  -- Minusculas: a mesma convencao de ob_norm_linkedin, para casar com o cache e com
  -- ob_leads.linkedin_url sem um segundo normalizador.
  constraint ob_cx_network_public_identifier_check
    check (public_identifier ~ '^[^/\s?#]+$' and public_identifier = lower(public_identifier)),
  constraint ob_cx_network_text_len_check
    check (char_length(coalesce(first_name, '')) <= 200 and char_length(coalesce(last_name, '')) <= 200
       and char_length(coalesce(headline, '')) <= 500 and char_length(coalesce(public_profile_url, '')) <= 300),
  constraint ob_cx_network_unipile_account_id_fkey
    foreign key (unipile_account_id) references public.li_senders (unipile_account_id) on delete no action
);

comment on table public.ob_cx_network is
  'Rede de 1o grau por conta, como a Unipile lista (GET /users/relations). Sem empresa nem cargo: so existem '
  'depois do enriquecimento (CX-02). Escritor unico: a RPC da 2.0.';

create index if not exists idx_ob_cx_network_public_identifier
  on public.ob_cx_network (public_identifier);

-- -----------------------------------------------------------------------------
-- 5) ob_cx_enrich_runs - um run pago da Apify (3.0)
-- -----------------------------------------------------------------------------
create table if not exists public.ob_cx_enrich_runs (
  id                 uuid        primary key default gen_random_uuid(),
  round_id           uuid        not null,
  kind               text        not null,
  actor              text        not null,
  apify_run_id       text,
  dataset_id         text,
  status             text        not null default 'iniciado',
  apify_status       text,
  requested_items    integer     not null,
  items_received     integer,
  harvest_offset     integer     not null default 0,
  -- O teto duro mandado no proprio run (maxTotalChargeUsd).
  max_charge_usd     numeric(10,4) not null,
  -- Custo REAL lido do run, nunca o projetado.
  cost_usd           numeric(10,4),
  error_code         text,
  started_at         timestamptz,
  finished_at        timestamptz,
  harvested_at       timestamptz,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),

  constraint ob_cx_enrich_runs_kind_check
    check (kind in ('profile','company')),
  constraint ob_cx_enrich_runs_status_check
    check (status in ('iniciado','rodando','sucedido','colhido','falhou','cancelado')),
  constraint ob_cx_enrich_runs_requested_check
    check (requested_items > 0),
  constraint ob_cx_enrich_runs_counts_check
    check ((items_received is null or items_received >= 0) and harvest_offset >= 0),
  constraint ob_cx_enrich_runs_charge_check
    check (max_charge_usd > 0 and (cost_usd is null or cost_usd >= 0)),
  -- Erro nomeado (zero_linhas, apify_run_failed, ...), nunca falha muda.
  constraint ob_cx_enrich_runs_failed_check
    check (status not in ('falhou','cancelado') or error_code is not null),
  constraint ob_cx_enrich_runs_apify_run_id_key unique (apify_run_id),
  constraint ob_cx_enrich_runs_round_id_fkey
    foreign key (round_id) references public.ob_cx_rounds (id) on delete cascade
);

comment on table public.ob_cx_enrich_runs is
  'Um run assincrono da Apify (CX-04): ator, runId, datasetId, itens, teto mandado e custo REAL. Alimenta '
  'ob_cx_rounds.spent_usd. Escrito pela 3.0.';

create index if not exists idx_ob_cx_enrich_runs_round
  on public.ob_cx_enrich_runs (round_id, status);

-- -----------------------------------------------------------------------------
-- 6) ob_cx_profiles / ob_cx_companies - o enriquecimento sem prazo (RF-11)
-- -----------------------------------------------------------------------------
-- LGPD por construcao: a rede INTEIRA e enriquecida, inclusive quem nunca sera
-- contatado. Guarda-se so o que decide; o payload cru do ator NAO e persistido.
-- O teto de tamanho e a trava estrutural disso: um JSON cru do ator nao cabe.
create table if not exists public.ob_cx_profiles (
  public_identifier    text        primary key,
  title                text,
  company_name         text,
  company_linkedin_url text,
  company_slug         text,
  location             text,
  -- Destilados: cargo/empresa/periodo, curso/instituicao, nomes de competencia.
  experience           jsonb,
  education            jsonb,
  skills               jsonb,
  enrich_run_id        uuid,
  cost_usd             numeric(10,6),
  fetched_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),

  constraint ob_cx_profiles_public_identifier_check
    check (public_identifier ~ '^[^/\s?#]+$' and public_identifier = lower(public_identifier)),
  constraint ob_cx_profiles_jsonb_check
    check ((experience is null or jsonb_typeof(experience) = 'array')
       and (education  is null or jsonb_typeof(education)  = 'array')
       and (skills     is null or jsonb_typeof(skills)     = 'array')),
  constraint ob_cx_profiles_destilado_len_check
    check (char_length(coalesce(experience::text, '')) <= 8192
       and char_length(coalesce(education::text,  '')) <= 4096
       and char_length(coalesce(skills::text,     '')) <= 2048),
  -- So pagina de empresa; URL de busca ou de outro tipo nao serve ao ator de
  -- empresa (revisao do plano, elo pessoa -> empresa).
  constraint ob_cx_profiles_company_url_check
    check (company_linkedin_url is null
           or company_linkedin_url ~* '^https?://([a-z]{2,3}\.)?(www\.)?linkedin\.com/company/[^/?#\s]+'),
  constraint ob_cx_profiles_company_slug_check
    check (company_slug is null or (company_slug ~ '^[^/\s?#]+$' and company_slug = lower(company_slug))),
  -- LGPD: o texto tambem tem teto, nao so o jsonb.
  constraint ob_cx_profiles_text_len_check
    check (char_length(coalesce(title, '')) <= 300 and char_length(coalesce(company_name, '')) <= 300
       and char_length(coalesce(location, '')) <= 200 and char_length(coalesce(company_linkedin_url, '')) <= 300),
  constraint ob_cx_profiles_cost_check
    check (cost_usd is null or cost_usd >= 0),
  -- SET NULL: o perfil e cache entre rodadas; apagar a rodada (e com ela o run)
  -- nao pode apagar nem bloquear o cache.
  constraint ob_cx_profiles_enrich_run_id_fkey
    foreign key (enrich_run_id) references public.ob_cx_enrich_runs (id) on delete set null
);

comment on table public.ob_cx_profiles is
  'Perfil enriquecido sem sessao (Apify), por public_identifier, SEM PRAZO e reusado entre rodadas (RF-11). LGPD: '
  'so o que decide; payload cru nao e persistido (teto de tamanho em ob_cx_profiles_destilado_len_check).';

create index if not exists idx_ob_cx_profiles_company_slug
  on public.ob_cx_profiles (company_slug) where company_slug is not null;
create index if not exists idx_ob_cx_profiles_enrich_run
  on public.ob_cx_profiles (enrich_run_id) where enrich_run_id is not null;

create table if not exists public.ob_cx_companies (
  company_slug         text        primary key,
  linkedin_url         text        not null,
  name                 text,
  industry             text,
  employee_count       integer,
  employee_count_range text,
  hq_location          text,
  -- Site: e por ele que o bloqueio casa no nivel "certeza" (dominio) na 4.0.
  website              text,
  enrich_run_id        uuid,
  cost_usd             numeric(10,6),
  fetched_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),

  constraint ob_cx_companies_slug_check
    check (company_slug ~ '^[^/\s?#]+$' and company_slug = lower(company_slug)),
  constraint ob_cx_companies_url_check
    check (linkedin_url ~* '^https?://([a-z]{2,3}\.)?(www\.)?linkedin\.com/company/[^/?#\s]+'),
  constraint ob_cx_companies_employee_count_check
    check (employee_count is null or employee_count >= 0),
  constraint ob_cx_companies_text_len_check
    check (char_length(coalesce(name, '')) <= 300 and char_length(coalesce(industry, '')) <= 200
       and char_length(coalesce(employee_count_range, '')) <= 50 and char_length(coalesce(hq_location, '')) <= 300
       and char_length(coalesce(website, '')) <= 300 and char_length(linkedin_url) <= 300),
  constraint ob_cx_companies_cost_check
    check (cost_usd is null or cost_usd >= 0),
  constraint ob_cx_companies_enrich_run_id_fkey
    foreign key (enrich_run_id) references public.ob_cx_enrich_runs (id) on delete set null
);

comment on table public.ob_cx_companies is
  'Pagina da empresa enriquecida sem sessao (indústria, porte, sede, site), por slug da URL do LinkedIn, SEM PRAZO '
  'e reusada entre rodadas (RF-11). So o que decide.';

create index if not exists idx_ob_cx_companies_enrich_run
  on public.ob_cx_companies (enrich_run_id) where enrich_run_id is not null;

-- -----------------------------------------------------------------------------
-- 7) ob_cx_round_items - rodada x pessoa (decisao 13)
-- -----------------------------------------------------------------------------
create table if not exists public.ob_cx_round_items (
  -- Tambem e a coluna-chave opaca #id das planilhas (decisao 2).
  id                 uuid        primary key default gen_random_uuid(),
  round_id           uuid        not null,
  public_identifier  text        not null,
  -- So na carga (7.0). SET NULL: apagar um lead por LGPD nao apaga o registro
  -- historico da decisao da rodada (CX-20). Por isso nenhum CHECK desta tabela
  -- pode exigir lead_id - ele faria o DELETE do lead falhar com 23514.
  lead_id            uuid,
  status             text        not null default 'listado',
  motivo             text,
  score              smallint,
  justificativa      text,
  -- RF-17: campanha e estado de quem ja esta sendo abordado. MARCA, nao remove.
  em_campanha        jsonb,
  -- Decisao 22: ja respondeu MARCA, nao corta.
  ja_respondeu       boolean     not null default false,
  -- Uma mensagem por toque: {"t1": "...", "t2": "..."}.
  copy               jsonb,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),

  constraint ob_cx_round_items_status_check
    check (status in ('listado','sem_dado','suprimido','cortado','pontuado','aprovado',
                      'removido','copy_pronto','carregado')),
  -- RF-10/RF-15: todo descarte tem motivo.
  constraint ob_cx_round_items_motivo_check
    check (status not in ('sem_dado','suprimido','cortado','removido')
           or char_length(btrim(coalesce(motivo, ''))) > 0),
  constraint ob_cx_round_items_score_check
    check (score is null or score between 0 and 100),
  -- RF-12: nota sempre com justificativa, e o inverso.
  constraint ob_cx_round_items_score_justificativa_check
    check ((score is null) = (justificativa is null)),
  constraint ob_cx_round_items_justificativa_check
    check (justificativa is null or char_length(btrim(justificativa)) between 1 and 500),
  -- Quem passou da pontuacao tem nota.
  constraint ob_cx_round_items_scored_check
    check (status not in ('pontuado','aprovado','copy_pronto','carregado') or score is not null),
  constraint ob_cx_round_items_em_campanha_check
    check (em_campanha is null or jsonb_typeof(em_campanha) = 'array'),
  constraint ob_cx_round_items_copy_check
    check (copy is null or jsonb_typeof(copy) = 'object'),
  constraint ob_cx_round_items_copy_required_check
    check (status not in ('copy_pronto','carregado') or copy is not null),
  constraint ob_cx_round_items_public_identifier_check
    check (public_identifier ~ '^[^/\s?#]+$' and public_identifier = lower(public_identifier)),
  -- Decisao 13 / RF-32: a mesma pessoa volta numa oferta seguinte, mas nunca duas
  -- vezes na mesma rodada.
  constraint ob_cx_round_items_round_person_key unique (round_id, public_identifier),
  constraint ob_cx_round_items_round_id_fkey
    foreign key (round_id) references public.ob_cx_rounds (id) on delete cascade,
  constraint ob_cx_round_items_lead_id_fkey
    foreign key (lead_id) references public.ob_leads (id) on delete set null
);

comment on table public.ob_cx_round_items is
  'Rodada x pessoa: estado, motivo, nota, justificativa, marcas e copy por toque. Unica por (round_id, '
  'public_identifier) - a mesma pessoa pode voltar em outra rodada (RF-32). lead_id so existe depois da carga e '
  'vira NULL se o lead for apagado (CX-20): a linha e o registro da decisao.';

create index if not exists idx_ob_cx_round_items_round_status
  on public.ob_cx_round_items (round_id, status);
create index if not exists idx_ob_cx_round_items_public_identifier
  on public.ob_cx_round_items (public_identifier);
create index if not exists idx_ob_cx_round_items_lead
  on public.ob_cx_round_items (lead_id) where lead_id is not null;

-- -----------------------------------------------------------------------------
-- 8) ob_cx_events - a trilha da rodada (rastreabilidade do PRD)
-- -----------------------------------------------------------------------------
create table if not exists public.ob_cx_events (
  id                 bigint      generated always as identity primary key,
  round_id           uuid        not null,
  phase              text        not null,
  event_type         text        not null,
  actor              text        not null,
  -- Contadores e custos. Nunca texto de perfil: o teto de tamanho e a trava.
  data               jsonb       not null default '{}'::jsonb,
  created_at         timestamptz not null default now(),

  constraint ob_cx_events_phase_check
    check (phase in ('criada','listada','enriquecendo','triada','pontuada','revisao1',
                     'voz','copy','revisao2','campanha_pausada','ativada','abortada')),
  constraint ob_cx_events_event_type_check
    check (event_type ~ '^[a-z0-9_]+$'),
  constraint ob_cx_events_actor_check
    check (char_length(btrim(actor)) > 0),
  constraint ob_cx_events_data_check
    check (jsonb_typeof(data) = 'object' and char_length(data::text) <= 4096),
  constraint ob_cx_events_round_id_fkey
    foreign key (round_id) references public.ob_cx_rounds (id) on delete cascade
);

comment on table public.ob_cx_events is
  'Trilha por rodada: fase, tipo, quem (skill, edge, cron) e contadores/custo. Base do relato em portugues e da '
  'rastreabilidade do PRD. Ate 4 KB por evento; nunca conteudo de perfil.';

create index if not exists idx_ob_cx_events_round
  on public.ob_cx_events (round_id, created_at);

-- -----------------------------------------------------------------------------
-- 9) updated_at automatico (mesma convencao do motor)
-- -----------------------------------------------------------------------------
drop trigger if exists ob_offers_luby_moddatetime on public.ob_offers_luby;
create trigger ob_offers_luby_moddatetime before update on public.ob_offers_luby
  for each row execute function extensions.moddatetime (updated_at);
drop trigger if exists ob_cx_voices_moddatetime on public.ob_cx_voices;
create trigger ob_cx_voices_moddatetime before update on public.ob_cx_voices
  for each row execute function extensions.moddatetime (updated_at);
drop trigger if exists ob_cx_rounds_moddatetime on public.ob_cx_rounds;
create trigger ob_cx_rounds_moddatetime before update on public.ob_cx_rounds
  for each row execute function extensions.moddatetime (updated_at);
drop trigger if exists ob_cx_enrich_runs_moddatetime on public.ob_cx_enrich_runs;
create trigger ob_cx_enrich_runs_moddatetime before update on public.ob_cx_enrich_runs
  for each row execute function extensions.moddatetime (updated_at);
drop trigger if exists ob_cx_profiles_moddatetime on public.ob_cx_profiles;
create trigger ob_cx_profiles_moddatetime before update on public.ob_cx_profiles
  for each row execute function extensions.moddatetime (updated_at);
drop trigger if exists ob_cx_companies_moddatetime on public.ob_cx_companies;
create trigger ob_cx_companies_moddatetime before update on public.ob_cx_companies
  for each row execute function extensions.moddatetime (updated_at);
drop trigger if exists ob_cx_round_items_moddatetime on public.ob_cx_round_items;
create trigger ob_cx_round_items_moddatetime before update on public.ob_cx_round_items
  for each row execute function extensions.moddatetime (updated_at);

-- -----------------------------------------------------------------------------
-- 10) A view de acompanhamento (RF-03): fase, idade da fase, contadores, gasto
-- -----------------------------------------------------------------------------
-- Uma linha por rodada, inclusive rodada sem item nenhum (os contadores vem de
-- subconsultas agregadas: count de conjunto vazio e 0, nunca linha ausente nem
-- linha fantasma). security_invoker: quem le esta sujeito a RLS das tabelas.
create or replace view public.ob_cx_round_status
with (security_invoker = true)
as
select r.id                                   as round_id,
       r.unipile_account_id,
       s.display_name                         as conta,
       r.offer_id,
       r.offer_snapshot->>'name'              as oferta,
       (r.offer_snapshot->>'version')::int    as oferta_versao,
       r.language,
       r.phase,
       r.phase_changed_at,
       now() - r.phase_changed_at             as idade_da_fase,
       r.cut_score,
       r.batch_label,
       r.copy_slug_prefix,
       r.campaign_id,
       (r.voice_snapshot is not null)         as voz_congelada,
       coalesce(i.total, 0)                   as itens,
       coalesce(i.listado, 0)                 as listado,
       coalesce(i.sem_dado, 0)                as sem_dado,
       coalesce(i.suprimido, 0)               as suprimido,
       coalesce(i.cortado, 0)                 as cortado,
       coalesce(i.pontuado, 0)                as pontuado,
       coalesce(i.aprovado, 0)                as aprovado,
       coalesce(i.removido, 0)                as removido,
       coalesce(i.copy_pronto, 0)             as copy_pronto,
       coalesce(i.carregado, 0)               as carregado,
       coalesce(i.em_campanha, 0)             as marcados_em_campanha,
       coalesce(i.ja_respondeu, 0)            as marcados_ja_respondeu,
       r.budget_usd,
       r.spent_usd,
       r.budget_usd - r.spent_usd             as saldo_usd,
       round(100 * r.spent_usd / r.budget_usd, 1) as gasto_pct,
       (r.spent_usd > r.budget_usd)           as acima_do_teto,
       coalesce(x.runs_abertos, 0)            as runs_abertos,
       r.created_by,
       r.created_at
  from public.ob_cx_rounds r
  left join public.li_senders s on s.unipile_account_id = r.unipile_account_id
  left join lateral (
    select count(*)::int                                          as total,
           count(*) filter (where it.status = 'listado')::int     as listado,
           count(*) filter (where it.status = 'sem_dado')::int    as sem_dado,
           count(*) filter (where it.status = 'suprimido')::int   as suprimido,
           count(*) filter (where it.status = 'cortado')::int     as cortado,
           count(*) filter (where it.status = 'pontuado')::int    as pontuado,
           count(*) filter (where it.status = 'aprovado')::int    as aprovado,
           count(*) filter (where it.status = 'removido')::int    as removido,
           count(*) filter (where it.status = 'copy_pronto')::int as copy_pronto,
           count(*) filter (where it.status = 'carregado')::int   as carregado,
           count(*) filter (where it.em_campanha is not null
                              and jsonb_array_length(it.em_campanha) > 0)::int as em_campanha,
           count(*) filter (where it.ja_respondeu)::int           as ja_respondeu
      from public.ob_cx_round_items it
     where it.round_id = r.id
  ) i on true
  left join lateral (
    select count(*)::int as runs_abertos
      from public.ob_cx_enrich_runs er
     where er.round_id = r.id
       and er.status in ('iniciado','rodando','sucedido')
  ) x on true;

comment on view public.ob_cx_round_status is
  'Acompanhamento da rodada (RF-03): fase e idade da fase, contadores por status, marcas, gasto x teto e runs '
  'abertos. Uma linha por rodada, inclusive sem item. security_invoker.';

-- -----------------------------------------------------------------------------
-- 11) RLS e privilegios (padrao do motor - licao do 003 da engajamento/)
-- -----------------------------------------------------------------------------
-- O ALTER DEFAULT PRIVILEGES do schema public JA deu ALL a anon e authenticated
-- no CREATE TABLE: o que fecha e o REVOKE. Conferir com has_table_privilege().
alter table public.ob_offers_luby    enable row level security;
alter table public.ob_cx_voices      enable row level security;
alter table public.ob_cx_rounds      enable row level security;
alter table public.ob_cx_network     enable row level security;
alter table public.ob_cx_enrich_runs enable row level security;
alter table public.ob_cx_profiles    enable row level security;
alter table public.ob_cx_companies   enable row level security;
alter table public.ob_cx_round_items enable row level security;
alter table public.ob_cx_events      enable row level security;

revoke all on public.ob_offers_luby, public.ob_cx_voices, public.ob_cx_rounds, public.ob_cx_network,
              public.ob_cx_enrich_runs, public.ob_cx_profiles, public.ob_cx_companies,
              public.ob_cx_round_items, public.ob_cx_events, public.ob_cx_round_status
  from anon;

-- MAINTAIN (Postgres 17: VACUUM, REINDEX, CLUSTER, LOCK TABLE...) tambem vem no ALL e
-- o revoke do padrao do motor nao o listava - achado da suite 004 (asercao 31),
-- aplicado como ob_cx_schema_v1_revoke_maintain. Este arquivo ja reflete o estado final.
revoke insert, update, delete, truncate, references, trigger, maintain
  on public.ob_offers_luby, public.ob_cx_voices, public.ob_cx_rounds, public.ob_cx_network,
     public.ob_cx_enrich_runs, public.ob_cx_profiles, public.ob_cx_companies,
     public.ob_cx_round_items, public.ob_cx_events, public.ob_cx_round_status
  from authenticated;

grant select on public.ob_offers_luby, public.ob_cx_voices, public.ob_cx_rounds, public.ob_cx_network,
                public.ob_cx_enrich_runs, public.ob_cx_profiles, public.ob_cx_companies,
                public.ob_cx_round_items, public.ob_cx_events, public.ob_cx_round_status
  to authenticated;

drop policy if exists team_read on public.ob_offers_luby;
create policy team_read on public.ob_offers_luby
  for select to authenticated using ((select public.is_luby_team()));
drop policy if exists team_read on public.ob_cx_voices;
create policy team_read on public.ob_cx_voices
  for select to authenticated using ((select public.is_luby_team()));
drop policy if exists team_read on public.ob_cx_rounds;
create policy team_read on public.ob_cx_rounds
  for select to authenticated using ((select public.is_luby_team()));
drop policy if exists team_read on public.ob_cx_network;
create policy team_read on public.ob_cx_network
  for select to authenticated using ((select public.is_luby_team()));
drop policy if exists team_read on public.ob_cx_enrich_runs;
create policy team_read on public.ob_cx_enrich_runs
  for select to authenticated using ((select public.is_luby_team()));
drop policy if exists team_read on public.ob_cx_profiles;
create policy team_read on public.ob_cx_profiles
  for select to authenticated using ((select public.is_luby_team()));
drop policy if exists team_read on public.ob_cx_companies;
create policy team_read on public.ob_cx_companies
  for select to authenticated using ((select public.is_luby_team()));
drop policy if exists team_read on public.ob_cx_round_items;
create policy team_read on public.ob_cx_round_items
  for select to authenticated using ((select public.is_luby_team()));
drop policy if exists team_read on public.ob_cx_events;
create policy team_read on public.ob_cx_events
  for select to authenticated using ((select public.is_luby_team()));
