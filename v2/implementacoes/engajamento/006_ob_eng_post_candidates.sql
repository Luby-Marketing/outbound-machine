-- =============================================================================
-- 006_ob_eng_post_candidates.sql — Tarefa 4.0 (edge ob-eng-scan-posts)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- O que entra aqui:
--   A) tabela ob_eng_post_candidates — fila de posts a reagir + cache de triagem
--   B) CHECK de social_id em ob_eng_actions.post_id (contrato #13, endurecido)
--
-- >>> POR QUE UMA TABELA NOVA
-- A varredura (4.0) e a reacao (3.0) sao duas chamadas HTTP separadas, e quem as
-- costura e o ob_eng_tick (6.0) via pg_net — que e fire-and-forget: o corpo da
-- resposta da edge cai em net._http_response, nao volta para o plpgsql. Logo a
-- varredura tem de DEIXAR ESCRITO o que achou. O ledger nao serve para isso: o
-- CHECK de ob_eng_actions.status so aceita reacted|undone|failed|screened_out, e
-- inventar um 'candidate' ali quebraria a view ob_eng_health e, pior, sujaria a
-- unica lista confiavel do que foi curtido de verdade (contratos #1 e #3).
--
-- >>> A DIVISAO DE PAPEIS, EM UMA LINHA
--   ob_eng_actions          = o que ACONTECEU  (irreversivel, sagrado, RF-14)
--   ob_eng_post_candidates  = o que foi VISTO e AVALIADO (derivado, recomputavel)
-- Perder uma linha daqui custa uma revarredura. Perder uma linha do ledger custa
-- uma curtida publica que ninguem mais localiza. Nao troque os papeis.
--
-- >>> POR QUE ELA GUARDA TAMBEM OS REPROVADOS
-- Sem RF-11, a triagem virou a unica barreira antes de um ato publico permanente,
-- entao ela roda com o modelo mais conservador possivel — e custa dinheiro e
-- latencia. Guardar o veredito (safe E unsafe) faz a revarredura do mesmo post
-- nao chamar o LLM de novo. O reprovado ganha TAMBEM uma linha screened_out no
-- ledger (e o RF-14 quem a le); aqui ele fica como cache.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- A) Tabela
--
-- As FKs sao um espelho EXATO das de ob_eng_actions, e isso e deliberado: o
-- contrato #18 (achado pelo teste 51 da suite da 3.0) diz que cascatear pela FK
-- composta para ob_eng_targets conflita com a FK NO ACTION irma e faz o DELETE do
-- lead (erasure LGPD) falhar com 23503. O caminho que funciona e o mesmo do
-- ledger: compostas NO ACTION + lead_id -> ob_leads ON DELETE CASCADE.
-- -----------------------------------------------------------------------------
create table if not exists public.ob_eng_post_candidates (
  id            uuid primary key default gen_random_uuid(),
  routine_id    uuid not null references public.ob_eng_routines(id),
  target_id     uuid not null,
  lead_id       uuid not null references public.ob_leads(id) on delete cascade,

  -- social_id do post ("urn:li:activity:..."). Ver o CHECK e o bloco (B).
  post_id       text not null,
  post_url      text,
  -- LGPD (contrato #9): rotulo curto. O texto integral do post NUNCA e persistido —
  -- ele vai para o LLM e morre na memoria da edge.
  post_summary  text,
  posted_at     timestamptz,

  -- Veredito da triagem:
  --   true  -> liberado, vira candidato a reacao
  --   false -> reprovado (tem screened_out no ledger; aqui e cache)
  --   null  -> triagem desligada na rotina (screen_enabled = false)
  screen_safe   boolean,
  screen_reason text,
  screened_at   timestamptz,
  screen_model  text,
  -- de onde veio o veredito: chamada ao LLM, cache de outro target, ou triagem off
  screen_source text,

  discovered_at timestamptz not null default now(),
  updated_at    timestamptz not null default now(),

  -- 1 linha por post por lead — mesma chave do ledger, de proposito: e ela que
  -- permite o LEFT JOIN direto candidato x ledger no ob_eng_tick (6.0).
  unique (target_id, post_id),

  constraint ob_eng_post_candidates_routine_target_fkey
    foreign key (routine_id, target_id) references public.ob_eng_targets(routine_id, id),
  constraint ob_eng_post_candidates_target_lead_fkey
    foreign key (target_id, lead_id)    references public.ob_eng_targets(id, lead_id),

  constraint ob_eng_post_candidates_post_id_urn_check
    check (post_id like 'urn:li:%'),
  constraint ob_eng_post_candidates_summary_len_check
    check (post_summary is null or char_length(post_summary) <= 280),
  constraint ob_eng_post_candidates_screen_source_check
    check (screen_source is null or screen_source in ('llm','cache','disabled'))
);

-- fila do tick: candidatos liberados de uma rotina, mais recentes primeiro
create index if not exists idx_ob_eng_cand_queue
  on public.ob_eng_post_candidates (routine_id, screen_safe, posted_at desc);
-- cache de triagem: mesmo post visto por outro target/rotina (o lead pode estar
-- em duas rotinas, e o post e o mesmo objeto do LinkedIn)
create index if not exists idx_ob_eng_cand_post
  on public.ob_eng_post_candidates (post_id);
-- varredura de um target (dedup do que ja foi visto) e indice da FK composta
create index if not exists idx_ob_eng_cand_target
  on public.ob_eng_post_candidates (target_id);
-- indice da FK de lead (erasure LGPD percorre por aqui)
create index if not exists idx_ob_eng_cand_lead
  on public.ob_eng_post_candidates (lead_id);

drop trigger if exists ob_eng_post_candidates_moddatetime on public.ob_eng_post_candidates;
create trigger ob_eng_post_candidates_moddatetime
  before update on public.ob_eng_post_candidates
  for each row execute function extensions.moddatetime (updated_at);

-- -----------------------------------------------------------------------------
-- RLS + grants — mesmo padrao do 001/003. Escrita so por service_role (a edge).
-- ATENCAO (repetindo o aviso do 001): o "grant select" sozinho e no-op; quem
-- fecha e o revoke abaixo, porque o ALTER DEFAULT PRIVILEGES do schema public ja
-- concedeu ALL a anon/authenticated no CREATE TABLE. Confira com
-- has_table_privilege(), nunca com information_schema.role_table_grants.
-- -----------------------------------------------------------------------------
alter table public.ob_eng_post_candidates enable row level security;

drop policy if exists team_read on public.ob_eng_post_candidates;
create policy team_read on public.ob_eng_post_candidates
  for select to authenticated using ((select public.is_luby_team()));

revoke all on public.ob_eng_post_candidates from anon;
revoke insert, update, delete, truncate, references, trigger
  on public.ob_eng_post_candidates from authenticated;
grant select on public.ob_eng_post_candidates to authenticated;

comment on table public.ob_eng_post_candidates is
  'Tarefa 4.0: fila de posts a reagir (ob_eng_tick le daqui) + cache de triagem por post_id. DERIVADO: pode ser reconstruido por uma revarredura. Nao confundir com ob_eng_actions, que e o ledger do que aconteceu.';
comment on column public.ob_eng_post_candidates.post_id is
  'social_id do post (urn:li:activity:...), NUNCA o id curto — contrato #13. O CHECK urn recusa o id curto na porta.';
comment on column public.ob_eng_post_candidates.screen_safe is
  'true = liberado; false = reprovado (tem screened_out no ledger); null = triagem desligada na rotina.';
comment on column public.ob_eng_post_candidates.post_summary is
  'LGPD: rotulo curto (<=280). O texto integral do post nunca e persistido.';

-- -----------------------------------------------------------------------------
-- B) CHECK de social_id no LEDGER (endurece o contrato #13)
--
-- O contrato #13 diz, com todas as letras, que gravar o id curto racha o
-- UNIQUE(target_id, post_id) e faz o MESMO post ser curtido duas vezes — e, sem
-- rota de remocao (contrato #15), nao ha como corrigir. Ate agora isso era so
-- disciplina em comentario. A partir daqui e o banco que recusa.
--
-- A 4.0 e justamente a tarefa que passou a DESCOBRIR post_id (a 3.0 recebia
-- pronto), entao e aqui que a guarda tem de existir. Validado com o ledger em
-- producao: 1 linha, ja em formato urn (a curtida viva do teste 3.6b).
-- -----------------------------------------------------------------------------
alter table public.ob_eng_actions
  drop constraint if exists ob_eng_actions_post_id_urn_check;
alter table public.ob_eng_actions
  add constraint ob_eng_actions_post_id_urn_check
  check (post_id like 'urn:li:%');

comment on column public.ob_eng_actions.post_id is
  'social_id do post (urn:li:activity:...), NUNCA o id curto — contrato #13. CHECK ob_eng_actions_post_id_urn_check recusa o id curto: com ele, o mesmo post entraria 2x com ids diferentes e seria curtido 2x, sem rota de remocao para corrigir.';
