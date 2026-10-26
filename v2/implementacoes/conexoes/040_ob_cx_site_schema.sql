-- =============================================================================
-- 040_ob_cx_site_schema.sql  -  migration ob_cx_site_v1a_schema (tarefa 2.0 de prd-site-empresa-e-ofertas)
--
-- A estrutura da leitura do site, INERTE: nada chama estes objetos ao fim da 2.0 (sem cron, sem edge). As funcoes
-- (plano, lease, escritor unico, despertar) estao na 041; a fila so ganha linhas pela ligacao da 5.0 (5.2).
--
--   ob_cx_sites      - o cache GLOBAL por empresa (RF-08, RF-17): situacao da leitura, a decisao da home (RF-09), o
--                      resumo do aprofundamento (RF-16), o prefixo do Markdown no Storage e valido_ate = leitura + 90 d.
--   ob_cx_site_jobs  - a fila retomavel por (rodada, empresa, etapa) com lease (decisao 2 da techspec).
--   ob_cx_site_calls - o custo de CADA chamada paga (crawl4ai e OpenRouter); soma em ob_cx_rounds.spent_usd.
--   bucket cx-sites  - o Markdown das paginas lidas, PRIVADO e SEM policy (so service_role), como o lead-imports.
--
-- Nada vivo muda: so tabelas novas (FKs DESTAS tabelas para ob_cx_rounds/ob_cx_companies, nunca o contrario), um
-- bucket novo e triggers de updated_at nas tabelas novas. Sem DROP nem TRUNCATE (o conector do MCP recusa).
-- Contratos CX-87.. em conexoes/README.md.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) ob_cx_sites - o cache por empresa
-- -----------------------------------------------------------------------------
-- Uma linha por empresa (a mesma empresa serve varias rodadas, RF-08). Escritor UNICO: ob_cx_site_apply (041).
-- valido_ate e GERADA a partir de lido_em (+90 dias em UTC): nao ha como gravar outra validade. Toda situacao
-- terminal da leitura fica guardada com a mesma validade - inclusive as que nao sao "lido" (RF-11: falha e dado
-- daquela empresa, nao "nao").
-- RF-11 ESTRUTURAL: decisao so existe com situacao = 'lido' (o defeito da sonda - "bom alvo" sobre a pagina de vagas -
-- nao cabe na tabela); resumo so existe com decisao; aprofundado_em anda junto com o resumo.
-- LGPD: decisao e resumo levam campos e trechos CURTOS de evidencia, nunca o texto da pagina (o texto vai para o
-- bucket privado). O teto de tamanho e a trava estrutural disso.
create table public.ob_cx_sites (
  company_slug    text        primary key,
  -- o "site" do cadastro (ob_cx_companies.website) no momento da leitura, e o endereco de fato lido
  url_cadastro    text,
  url_lida        text,
  situacao        text        not null,
  -- os 11 campos do RF-09, com as evidencias conferidas (3.0)
  decisao         jsonb,
  -- por oferta ativa: aderencia, motivo, evidencias; e os ganchos com URL (RF-16, 4.0)
  resumo          jsonb,
  -- <company_slug>/<lido_em>/ no bucket cx-sites (4.0); a releitura troca o prefixo
  storage_prefix  text,
  modelo_home     text,
  modelo_resumo   text,
  -- codigo curto de quem leu (ex.: decisao_indisponivel); nunca texto livre
  motivo          text,
  lido_em         timestamptz not null default now(),
  aprofundado_em  timestamptz,
  valido_ate      timestamptz generated always as (((lido_em at time zone 'UTC') + interval '90 days') at time zone 'UTC') stored,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),

  constraint ob_cx_sites_company_slug_fkey
    foreign key (company_slug) references public.ob_cx_companies (company_slug) on delete cascade,
  constraint ob_cx_sites_situacao_check
    check (situacao in ('lido','sem_site','so_vagas_de_terceiros','fora_do_ar','bloqueado_robots','robots_inalcancavel',
                        'sem_conteudo','so_login','nao_e_o_site')),
  constraint ob_cx_sites_decisao_check
    check (decisao is null
           or (situacao = 'lido' and jsonb_typeof(decisao) = 'object' and char_length(decisao::text) <= 16384
               and modelo_home is not null)),
  constraint ob_cx_sites_resumo_check
    check (resumo is null
           or (decisao is not null and jsonb_typeof(resumo) = 'object' and char_length(resumo::text) <= 32768
               and modelo_resumo is not null)),
  constraint ob_cx_sites_aprofundado_check
    check ((aprofundado_em is null) = (resumo is null) and (aprofundado_em is null or aprofundado_em >= lido_em)),
  constraint ob_cx_sites_lido_check
    check (situacao <> 'lido' or url_lida is not null),
  constraint ob_cx_sites_url_check
    check ((url_cadastro is null or char_length(url_cadastro) <= 500)
       and (url_lida is null or (url_lida ~* '^https?://[^\s]+$' and char_length(url_lida) <= 500))),
  constraint ob_cx_sites_storage_prefix_check
    check (storage_prefix is null
           or (left(storage_prefix, char_length(company_slug) + 1) = company_slug || '/'
               and storage_prefix !~ '(\.\.|//|\s)' and char_length(storage_prefix) <= 300)),
  constraint ob_cx_sites_modelo_check
    check (char_length(coalesce(modelo_home, '')) <= 100 and char_length(coalesce(modelo_resumo, '')) <= 100),
  constraint ob_cx_sites_motivo_check
    check (motivo is null or motivo ~ '^[a-z0-9_]{1,60}$')
);

comment on table public.ob_cx_sites is
  'Leitura do site POR EMPRESA (RF-08/RF-17), reusada entre rodadas enquanto valido_ate > now() (leitura + 90 dias, '
  'coluna gerada). Situacao, decisao da home (RF-09, so com site lido - RF-11), resumo do aprofundamento (RF-16) e o '
  'prefixo do Markdown no bucket privado cx-sites. Escritor unico: ob_cx_site_apply.';
comment on column public.ob_cx_sites.valido_ate is
  'Gerada: lido_em + 90 dias (UTC). A claim nunca entrega empresa com valido_ate > now() (reaproveita).';
comment on column public.ob_cx_sites.decisao is
  'Os 11 campos do RF-09 com evidencias conferidas (3.0). So com situacao = lido (RF-11, CHECK). Ate 16 KB.';
comment on column public.ob_cx_sites.resumo is
  'Resumo por oferta ativa + ganchos com URL (RF-16, 4.0). So com decisao (CHECK). Ate 32 KB.';

-- -----------------------------------------------------------------------------
-- 2) ob_cx_site_jobs - a fila retomavel com lease
-- -----------------------------------------------------------------------------
-- Uma linha por (rodada, empresa, etapa). pendente -> em_voo (claim: claim_id + lease_ate + reservado_usd, os tres
-- juntos) -> feito | falhou | cancelado, ou de volta a pendente (retentar, com recuo em proxima_em). tentativas = as
-- PAGAS (no maximo 2: o CHECK e a ultima linha); liberacoes = as devolvidas sem custo (no maximo 5). ultimo_claim e a
-- chave da idempotencia do apply: o mesmo (job, claim) aplicado de novo nao faz nada.
create table public.ob_cx_site_jobs (
  id             uuid        primary key default gen_random_uuid(),
  round_id       uuid        not null,
  company_slug   text        not null,
  etapa          text        not null,
  status         text        not null default 'pendente',
  tentativas     smallint    not null default 0,
  liberacoes     smallint    not null default 0,
  claim_id       uuid,
  lease_ate      timestamptz,
  -- o teto preso enquanto o job esta em voo (reserva x saldo, como o run aberto da etapa 5)
  reservado_usd  numeric(10,4),
  ultimo_claim   uuid,
  proxima_em     timestamptz,
  motivo         text,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),

  constraint ob_cx_site_jobs_round_company_etapa_key unique (round_id, company_slug, etapa),
  constraint ob_cx_site_jobs_round_id_fkey
    foreign key (round_id) references public.ob_cx_rounds (id) on delete cascade,
  constraint ob_cx_site_jobs_company_slug_fkey
    foreign key (company_slug) references public.ob_cx_companies (company_slug) on delete cascade,
  constraint ob_cx_site_jobs_etapa_check
    check (etapa in ('home','deep')),
  constraint ob_cx_site_jobs_status_check
    check (status in ('pendente','em_voo','feito','falhou','cancelado')),
  constraint ob_cx_site_jobs_tentativas_check
    check (tentativas between 0 and 2),
  constraint ob_cx_site_jobs_liberacoes_check
    check (liberacoes between 0 and 5),
  constraint ob_cx_site_jobs_lease_check
    check ((status = 'em_voo') = (claim_id is not null)
       and (claim_id is null) = (lease_ate is null)
       and (claim_id is null) = (reservado_usd is null)),
  constraint ob_cx_site_jobs_reservado_check
    check (reservado_usd is null or reservado_usd >= 0),
  constraint ob_cx_site_jobs_motivo_check
    check (motivo is null or motivo ~ '^[a-z0-9_]{1,60}$'),
  -- todo fim que nao e "feito" tem motivo nomeado
  constraint ob_cx_site_jobs_fim_check
    check (status not in ('falhou','cancelado') or motivo is not null),
  constraint ob_cx_site_jobs_proxima_check
    check (proxima_em is null or status = 'pendente')
);

comment on table public.ob_cx_site_jobs is
  'Fila da leitura do site por (rodada, empresa, etapa home|deep), com lease (claim_id + lease_ate + reservado_usd). '
  'No maximo 2 tentativas PAGAS e 5 devolucoes sem custo. Escrita so pelas RPCs ob_cx_site_* (e pela ligacao da 5.0).';

-- a fila (claim e has_work): so o que ainda pode andar
create index ob_cx_site_jobs_fila_idx on public.ob_cx_site_jobs (created_at, id) where status in ('pendente','em_voo');
-- a FK para ob_cx_companies e a regra "a mesma empresa nao fica em voo duas vezes"
create index ob_cx_site_jobs_company_idx on public.ob_cx_site_jobs (company_slug, etapa);

-- -----------------------------------------------------------------------------
-- 3) ob_cx_site_calls - o custo por chamada
-- -----------------------------------------------------------------------------
-- crawl4ai: creditos (x-c4-cost) x US$ 0,001; OpenRouter: usage.cost. cost_usd e o COBRADO do teto (arredondado
-- para cima em 4 casas, como ob_cx_ai_calls); cost_usd_exato e o informado. Chamada paga nunca e perdida: o apply grava
-- mesmo quando o lease foi perdido. Nunca texto de pagina: so numeros e codigos.
create table public.ob_cx_site_calls (
  id              bigint      generated always as identity primary key,
  round_id        uuid        not null,
  job_id          uuid,
  claim_id        uuid,
  company_slug    text        not null,
  fonte           text        not null,
  creditos        numeric(10,3),
  paginas         smallint,
  cost_usd        numeric(10,4) not null,
  cost_usd_exato  numeric(14,8) not null,
  modelo_usado    text,
  ok              boolean     not null,
  motivo          text,
  status_http     smallint,
  duracao_ms      integer,
  actor           text        not null,
  created_at      timestamptz not null default now(),

  constraint ob_cx_site_calls_round_id_fkey
    foreign key (round_id) references public.ob_cx_rounds (id) on delete cascade,
  constraint ob_cx_site_calls_job_id_fkey
    foreign key (job_id) references public.ob_cx_site_jobs (id) on delete set null,
  constraint ob_cx_site_calls_fonte_check
    check (fonte in ('crawl4ai_scrape','crawl4ai_batch','crawl4ai_robots','openrouter_site_home','openrouter_site_deep')),
  constraint ob_cx_site_calls_company_slug_check
    check (company_slug ~ '^[^/\s?#]+$' and company_slug = lower(company_slug) and char_length(company_slug) <= 200),
  -- crawl4ai: creditos e sem modelo; OpenRouter: modelo e sem creditos
  constraint ob_cx_site_calls_fonte_campos_check
    check (case when fonte like 'crawl4ai\_%' then creditos is not null and creditos >= 0 and modelo_usado is null
                else creditos is null and char_length(btrim(coalesce(modelo_usado, ''))) between 1 and 100 end),
  constraint ob_cx_site_calls_cost_check
    check (cost_usd_exato >= 0 and cost_usd >= cost_usd_exato),
  constraint ob_cx_site_calls_paginas_check
    check (paginas is null or paginas between 0 and 100),
  constraint ob_cx_site_calls_motivo_check
    check (motivo is null or motivo ~ '^[a-z0-9_]{1,60}$'),
  constraint ob_cx_site_calls_http_check
    check ((status_http is null or status_http between 100 and 599) and (duracao_ms is null or duracao_ms >= 0)),
  constraint ob_cx_site_calls_actor_check
    check (char_length(btrim(actor)) between 1 and 60)
);

comment on table public.ob_cx_site_calls is
  'Custo de cada chamada paga da leitura do site (crawl4ai_scrape|batch|robots, openrouter_site_home|deep): creditos, '
  'custo cobrado (para cima, 4 casas) e exato, modelo, ok/motivo. Soma em ob_cx_rounds.spent_usd pelo mesmo teto da '
  'analise (RF-22). Escrita so por ob_cx_site_apply. Ramo crawl4ai_*/openrouter_site_* de ob_cx_cost_daily.';

create index ob_cx_site_calls_round_idx on public.ob_cx_site_calls (round_id, created_at);
create index ob_cx_site_calls_job_idx on public.ob_cx_site_calls (job_id) where job_id is not null;
create index ob_cx_site_calls_claim_idx on public.ob_cx_site_calls (claim_id) where claim_id is not null;

-- -----------------------------------------------------------------------------
-- 4) updated_at automatico (mesma convencao da 004)
-- -----------------------------------------------------------------------------
create trigger ob_cx_sites_moddatetime before update on public.ob_cx_sites
  for each row execute function extensions.moddatetime (updated_at);
create trigger ob_cx_site_jobs_moddatetime before update on public.ob_cx_site_jobs
  for each row execute function extensions.moddatetime (updated_at);

-- -----------------------------------------------------------------------------
-- 5) RLS e privilegios (padrao da 004; a guarda 006 cobre pelo prefixo ob_cx_)
-- -----------------------------------------------------------------------------
-- O default privileges do schema public deu ALL a anon, authenticated e service_role: o que fecha e o REVOKE. O
-- service_role so LE (como a trilha da 039d): quem escreve sao as RPCs SECURITY DEFINER - o escritor unico e
-- estrutural, nao so combinado.
alter table public.ob_cx_sites      enable row level security;
alter table public.ob_cx_site_jobs  enable row level security;
alter table public.ob_cx_site_calls enable row level security;

revoke all on public.ob_cx_sites, public.ob_cx_site_jobs, public.ob_cx_site_calls from anon;
revoke insert, update, delete, truncate, references, trigger, maintain
  on public.ob_cx_sites, public.ob_cx_site_jobs, public.ob_cx_site_calls from authenticated;
revoke insert, update, delete, truncate, references, trigger, maintain
  on public.ob_cx_sites, public.ob_cx_site_jobs, public.ob_cx_site_calls from service_role;
grant select on public.ob_cx_sites, public.ob_cx_site_jobs, public.ob_cx_site_calls to authenticated, service_role;
-- a sequencia do identity de ob_cx_site_calls tambem nasce aberta pelo default privileges: so o dono a usa
revoke all on sequence public.ob_cx_site_calls_id_seq from anon, authenticated, service_role;

create policy team_read on public.ob_cx_sites
  for select to authenticated using ((select public.is_luby_team()));
create policy team_read on public.ob_cx_site_jobs
  for select to authenticated using ((select public.is_luby_team()));
create policy team_read on public.ob_cx_site_calls
  for select to authenticated using ((select public.is_luby_team()));

-- -----------------------------------------------------------------------------
-- 6) O bucket privado do Markdown (RF-17; a gravacao e a purga sao da 4.0)
-- -----------------------------------------------------------------------------
-- Privado e SEM policy em storage.objects: so o service_role (a edge) le e grava - o mesmo modelo do lead-imports.
-- Diferente dele, com teto por arquivo (5 MiB) e so Markdown: a pagina lida vira texto, nunca outro tipo.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('cx-sites', 'cx-sites', false, 5242880, array['text/markdown']);
