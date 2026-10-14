-- =============================================================================
-- 017_ob_li_engagements_schema.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 2.0
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- Spec:    tasks/prd-comentarios-linkedin/techspec.md, secao "Modelos de dados"
-- PRD:     RF-21, RF-22, RF-26, RF-27, RF-33, RF-35, RF-41
--
-- Migration ADITIVA: so cria objetos novos. Nao toca em nenhuma tabela viva
-- (os tetos em li_senders e a chave em ob_campaigns estao na 018, de proposito -
-- lição do 010: mudanca de schema em tabela de producao nao fica enterrada no
-- meio de um arquivo de objetos novos).
--
-- INERTE: nada no motor chama estas tabelas ao fim da 2.0.
--
-- APLICADO em 2026-09-16 como ob_li_engagements_schema_v1 e, depois do review da
-- 2.0, como ob_li_review_2_0 (que acrescentou o CHECK ob_li_engagements_descarte_
-- motivo_check). Este arquivo ja reflete o estado final.
--
-- >>> OS TRES SUBSISTEMAS NAO SE MISTURAM. Este e o ledger dos PASSOS DE CADENCIA
-- >>> (ob_li_*). O ledger da ROTINA v1 e o ob_eng_actions, e ele nao muda. Os dois
-- >>> compartilham as contas (li_senders) e nada mais.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) ob_li_engagements - O LEDGER dos tres passos novos
-- -----------------------------------------------------------------------------
-- E, ao mesmo tempo:
--   (a) a fila/maquina de estados de cada passo (ob_li_engage_step, tarefa 5.0);
--   (b) a guarda de NAO REPETIR: as quatro vagas abaixo sao indices unicos
--       parciais, entao a garantia e do Postgres, nao do codigo (RF-26, RF-27);
--   (c) a auditoria do RF-35 (todo descarte com motivo e familia); e
--   (d) a LISTA DE REMOCAO MANUAL do RF-41 - comentario nao tem rota de apagar
--       nesta instancia (#123 confirma criar/listar; nao existe delete), entao
--       esta tabela e a unica forma de alguem achar o que precisa ser apagado a
--       mao no LinkedIn.
create table if not exists public.ob_li_engagements (
  id                 uuid        primary key default gen_random_uuid(),
  action             text        not null,

  -- Identidade do passo. NO ACTION (#2): apagar campanha/matricula/passo que ja
  -- tem ledger falha de proposito - a linha perdida e um ato publico e permanente
  -- que ninguem mais consegue localizar.
  campaign_id        uuid        not null,
  enrollment_id      uuid        not null,
  step_id            uuid        not null,
  -- CASCADE (#18): direito ao esquecimento. A remocao manual do comentario vem
  -- ANTES de apagar o lead (RF-41 + LGPD) - depois disso o post_id se foi.
  lead_id            uuid        not null,

  unipile_account_id text,

  -- Publicacao. O social_id da Unipile vem como urn:li:activity: OU urn:li:ugcPost:
  -- (#124) e nunca e derivado do id nem da URL (#13).
  post_id            text,
  post_url           text,
  posted_at          timestamptz,
  post_language      text,

  -- Comentario. comment_language e o content.language do passo (RF-38): nunca o
  -- idioma do post, nunca o mercado da conta, e sem fallback.
  comment_language   text,
  reaction_type      text,
  comment_text       text,
  comment_id         text,

  status             text        not null,
  family             text,
  reason             text,

  attempts           integer     not null default 0,
  claimed_at         timestamptz,
  done_at            timestamptz,
  payload            jsonb       not null default '{}'::jsonb,

  -- Acompanhamento da thread (RF-39/RF-40). Escrito pela 6.0; aqui so o espaco.
  watch_until        timestamptz,
  next_watch_at      timestamptz,
  lead_replied_at    timestamptz,
  reply_comment_id   text,
  reply_notified_at  timestamptz,
  comment_gone_at    timestamptz,

  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),

  constraint ob_li_engagements_action_check
    check (action in ('visit','like','comment')),
  constraint ob_li_engagements_status_check
    check (status in ('ready','queued','in_flight','done','uncertain','failed','discarded','skipped')),
  -- As quatro familias de impedimento do RF-32 mais 'validacao' (RF-37: o texto
  -- reprovado pelo validador ou pelo juiz). 'opt_out' e duro no lead; 'tema_sensivel'
  -- e duro no post; 'nao_avaliavel' e 'contexto_post' sao leves (RF-33).
  constraint ob_li_engagements_family_check
    check (family is null or family in
           ('opt_out','tema_sensivel','nao_avaliavel','contexto_post','validacao')),
  -- #13/#124: os dois formatos de social_id passam; qualquer outra coisa nao.
  constraint ob_li_engagements_post_id_urn_check
    check (post_id is null or post_id like 'urn:li:%'),
  -- Limite do provedor: o POST de comentario aceita de 1 a 1250 caracteres (#123).
  constraint ob_li_engagements_comment_text_len_check
    check (comment_text is null or char_length(comment_text) between 1 and 1250),
  constraint ob_li_engagements_payload_len_check
    check (char_length(payload::text) <= 2048),
  constraint ob_li_engagements_attempts_check
    check (attempts >= 0),
  constraint ob_li_engagements_reaction_type_check
    check (reaction_type is null or reaction_type in
           ('linkedin_like','linkedin_celebrate','linkedin_support',
            'linkedin_love','linkedin_insightful','linkedin_funny')),

  -- ---------------------------------------------------------------------------
  -- COMPLETUDE. As tres primeiras sao o que a spec pede ("done exige conta e
  -- done_at; like/comment done exige post_id e post_url; comment done exige
  -- comment_id, comment_text e comment_language").
  --
  -- As duas ultimas (acted_account / acted_post) vao alem da spec de proposito, e
  -- sao a parte LOAD-BEARING: as vagas abaixo sao indices unicos em colunas que
  -- aceitam NULL, e no Postgres NULL nunca colide com NULL. Uma linha 'queued' de
  -- comentario sem conta ou sem post_id escaparia da vaga em silencio, e o RF-27
  -- ("nunca um segundo comentario na mesma publicacao") cairia justamente no caso
  -- em que o codigo esqueceu de preencher. Entao quem ja passou do ponto da
  -- reserva - queued, in_flight, done, uncertain, failed - e obrigado a ter os
  -- campos de que a vaga depende.
  -- ---------------------------------------------------------------------------
  constraint ob_li_engagements_acted_account_check
    check (status not in ('queued','in_flight','done','uncertain','failed')
           or unipile_account_id is not null),
  constraint ob_li_engagements_acted_post_check
    check (action = 'visit'
           or status not in ('queued','in_flight','done','uncertain','failed')
           or post_id is not null),
  constraint ob_li_engagements_done_check
    check (status <> 'done' or done_at is not null),
  constraint ob_li_engagements_post_done_url_check
    check (action = 'visit' or status <> 'done' or post_url is not null),
  constraint ob_li_engagements_comment_done_check
    check (action <> 'comment' or status <> 'done'
           or (comment_id is not null and comment_text is not null
               and comment_language is not null)),
  -- RF-35: "todo descarte fica registrado COM MOTIVO e aparece no status agrupado
  -- por familia". Sem este CHECK a tabela seria "a auditoria do RF-35" so no
  -- comentario do cabecalho: passo pulado sem motivo vira "por que nao comentou?"
  -- sem resposta. (Acrescentado pelo review da 2.0, migration ob_li_review_2_0.)
  constraint ob_li_engagements_descarte_motivo_check
    check (status not in ('skipped','discarded')
           or (family is not null and reason is not null)),

  constraint ob_li_engagements_campaign_id_fkey
    foreign key (campaign_id)   references public.ob_campaigns   (id) on delete no action,
  constraint ob_li_engagements_enrollment_id_fkey
    foreign key (enrollment_id) references public.ob_enrollments (id) on delete no action,
  constraint ob_li_engagements_step_id_fkey
    foreign key (step_id)       references public.ob_steps       (id) on delete no action,
  constraint ob_li_engagements_lead_id_fkey
    foreign key (lead_id)       references public.ob_leads       (id) on delete cascade,
  -- restrict: o gotcha do motor "nunca desligue um sender com fila". Apagar a conta
  -- deixaria ato publico sem dono identificavel na lista de remocao manual.
  constraint ob_li_engagements_unipile_account_id_fkey
    foreign key (unipile_account_id) references public.li_senders (unipile_account_id) on delete restrict
);

comment on table public.ob_li_engagements is
  'LEDGER dos passos de cadencia de LinkedIn visit/like/comment (ob_li_*). NAO e o '
  'ob_eng_actions, que continua sendo o ledger da rotina v1. E ao mesmo tempo a fila do '
  'passo, a guarda de nao-repeticao (as 4 vagas sao indices unicos parciais), a auditoria '
  'dos descartes (RF-35) e a LISTA DE REMOCAO MANUAL do RF-41: comentario nao tem rota de '
  'apagar nesta instancia. Escritor unico: ob_li_record_engagement (#16).';
comment on column public.ob_li_engagements.action is
  'visit | like | comment. Cada acao tem teto proprio por conta (li_senders.daily_visit_cap, '
  'daily_step_like_cap, daily_comment_cap) e vaga propria - RF-21, RF-26.';
comment on column public.ob_li_engagements.status is
  'ready (post escolhido e texto pronto, nada saiu ainda) | queued (cota reservada, disparada) | '
  'in_flight (a edge reivindicou a linha) | done | uncertain (SO comentario: o provedor pode ter '
  'aceitado - a vaga segue queimada ate o reconcile) | failed | discarded (post descartado, tenta o '
  'proximo) | skipped (passo pulado com motivo, RF-22).';
comment on column public.ob_li_engagements.post_id is
  'social_id da Unipile, urn:li:activity: OU urn:li:ugcPost: (#124). NUNCA derivado do id do post '
  'nem da URL (#13/#124): isso da outro post.';
comment on column public.ob_li_engagements.comment_language is
  'RF-38: o content.language do PASSO. Nao e o idioma do post nem o mercado da conta, e nao ha '
  'fallback - sem idioma o comentario nao sai.';
comment on column public.ob_li_engagements.comment_text is
  'LGPD: o texto do NOSSO comentario, que e publico e permanente. O texto do post do lead nao e '
  'guardado em lugar nenhum (so o resumo de ate 280 em ob_li_post_screenings).';
comment on column public.ob_li_engagements.family is
  'RF-32/RF-35: familia do impedimento que barrou o passo. opt_out (duro, no lead) | tema_sensivel '
  '(duro, no post) | nao_avaliavel (leve) | contexto_post (leve) | validacao (texto reprovado, RF-37).';
comment on column public.ob_li_engagements.attempts is
  'Quantas vezes esta linha foi DISPARADA (criada ja em queued, ready->queued, ou recolocada na fila). '
  'Nao conta tentativa de post diferente: cada post tem a sua linha.';
comment on column public.ob_li_engagements.payload is
  'Diagnostico tecnico, ate 2 KB. ob_li_record_engagement TRUNCA em vez de deixar o CHECK derrubar a '
  'escrita: um CHECK de logging nunca pode destruir a prova de um ato publico.';
comment on column public.ob_li_engagements.watch_until is
  'RF-39: ate quando a thread do comentario e acompanhada (14 dias). Escrito pela tarefa 6.0.';

-- -----------------------------------------------------------------------------
-- 1b) AS QUATRO VAGAS (RF-26, RF-27)
-- -----------------------------------------------------------------------------
-- Indices unicos PARCIAIS, e nao constraints: constraint unica nao aceita WHERE.
-- Quem conferir isto tem de olhar em pg_indexes/pg_index - nao vai achar em
-- pg_constraint.

-- Visita: uma visita por (matricula, passo) que ja passou da reserva.
create unique index if not exists uidx_ob_li_eng_visit_slot
  on public.ob_li_engagements (enrollment_id, step_id)
  where action = 'visit' and status in ('queued','in_flight','done');

-- Curtida (RF-26): a conta nunca curte duas vezes a mesma publicacao. Falha LIBERA
-- a vaga - curtir de novo e barato e reversivel no provedor.
create unique index if not exists uidx_ob_li_eng_like_slot
  on public.ob_li_engagements (unipile_account_id, post_id)
  where action = 'like' and status in ('queued','in_flight','done');

-- Comentario (RF-27): a conta nunca comenta duas vezes a mesma publicacao. A vaga
-- inclui uncertain E failed, ou seja, ela QUEIMA na primeira tentativa. E a leitura
-- segura: nao ha como apagar comentario, entao entre "talvez tenha saido" e
-- "tentar de novo", tentar de novo e o unico erro irreversivel.
create unique index if not exists uidx_ob_li_eng_comment_slot
  on public.ob_li_engagements (unipile_account_id, post_id)
  where action = 'comment' and status in ('queued','in_flight','done','uncertain','failed');

-- Preparo: um passo tem no maximo UMA linha pendente (ready) ou encerrada por
-- pulo (skipped). Post descartado sai deste conjunto (vira discarded) e libera o
-- lugar para o proximo candidato.
create unique index if not exists uidx_ob_li_eng_step_pending_slot
  on public.ob_li_engagements (enrollment_id, step_id)
  where status in ('ready','skipped');

-- -----------------------------------------------------------------------------
-- 1c) Indices de leitura e das FKs
-- -----------------------------------------------------------------------------
-- A maquina de estados le por (matricula, passo); tambem e o indice da FK de enrollment.
create index if not exists idx_ob_li_eng_enrollment_step
  on public.ob_li_engagements (enrollment_id, step_id);
-- Status/relatorio da campanha (RF-43) e indice da FK de campaign.
create index if not exists idx_ob_li_eng_campaign
  on public.ob_li_engagements (campaign_id, action, status);
-- Uso de cota por conta e por tipo (RF-21/RF-43) e indice da FK de conta.
create index if not exists idx_ob_li_eng_account_action
  on public.ob_li_engagements (unipile_account_id, action, done_at desc);
create index if not exists idx_ob_li_eng_lead
  on public.ob_li_engagements (lead_id);
create index if not exists idx_ob_li_eng_step
  on public.ob_li_engagements (step_id);
-- Fila da 6.0: comentarios publicados ainda dentro dos 14 dias, sem resposta.
create index if not exists idx_ob_li_eng_watch_due
  on public.ob_li_engagements (next_watch_at)
  where action = 'comment' and status = 'done'
    and lead_replied_at is null and next_watch_at is not null;
-- Alerta li_comment_uncertain da 8.0.
create index if not exists idx_ob_li_eng_uncertain
  on public.ob_li_engagements (updated_at)
  where status = 'uncertain';

-- -----------------------------------------------------------------------------
-- 2) ob_li_post_screenings - cache de triagem por publicacao e prompt
-- -----------------------------------------------------------------------------
-- LGPD: NAO guarda o texto do post. So o veredito, a familia, a confianca, o
-- idioma detectado e um resumo de ate 280 caracteres para o usuario reconhecer a
-- publicacao.
create table if not exists public.ob_li_post_screenings (
  post_id      text        not null,
  prompt_id    text        not null,
  screen_model text        not null,
  screened_at  timestamptz not null default now(),
  verdict      text        not null,
  family       text,
  reason       text,
  confidence   numeric,
  language     text,
  summary      text,
  source       text        not null default 'llm',

  constraint ob_li_post_screenings_pkey primary key (post_id, prompt_id),
  constraint ob_li_post_screenings_post_id_urn_check
    check (post_id like 'urn:li:%'),
  -- ok = comentavel. duro = impedimento duro NO POST (RF-33: impede curtida e
  -- comentario). leve = impede so o comentario.
  constraint ob_li_post_screenings_verdict_check
    check (verdict in ('ok','duro','leve')),
  -- Familias de POST. opt_out e do lead e validacao e do texto: nenhuma das duas
  -- e veredito de publicacao.
  constraint ob_li_post_screenings_family_check
    check (family is null or family in ('tema_sensivel','nao_avaliavel','contexto_post')),
  -- RF-35: todo descarte tem motivo. Aprovado nao tem familia; reprovado tem.
  constraint ob_li_post_screenings_family_verdict_check
    check ((verdict = 'ok') = (family is null)),
  constraint ob_li_post_screenings_confidence_check
    check (confidence is null or (confidence >= 0 and confidence <= 1)),
  constraint ob_li_post_screenings_summary_len_check
    check (summary is null or char_length(summary) <= 280),
  constraint ob_li_post_screenings_source_check
    check (source in ('llm','rule'))
);

comment on table public.ob_li_post_screenings is
  'Cache do veredito de triagem por publicacao e prompt (RF-30/RF-31). LGPD: NAO guarda o texto do '
  'post - so veredito, familia, motivo, confianca, idioma detectado e resumo de ate 280. Nao substitui '
  'a triagem de curtida do v1 (ob_eng_post_candidates + eng-screen-post-v1), que segue intacta (RF-34).';
comment on column public.ob_li_post_screenings.screen_model is
  'CACHE INVALIDO SE MUDAR (#30). A PK e (post_id, prompt_id), entao trocar de modelo SOBRESCREVE a '
  'linha: quem le e obrigado a conferir que screen_model e o modelo em uso antes de aproveitar o '
  'veredito. Veredito de um modelo aplicado como se fosse de outro e ato publico decidido por uma '
  'medida que ninguem tomou.';
comment on column public.ob_li_post_screenings.verdict is
  'ok (comentavel) | duro (impedimento duro no post - RF-33: impede curtida E comentario) | leve '
  '(impede so o comentario). RF-31: triagem sem decisao confiante vale como leve.';

create index if not exists idx_ob_li_post_screenings_screened_at
  on public.ob_li_post_screenings (screened_at desc);

-- -----------------------------------------------------------------------------
-- 3) li_sender_engagement_usage - a reserva do dia, por conta e por tipo
-- -----------------------------------------------------------------------------
-- Tabela propria, e nao colunas em li_senders como no v1 (react_reserved_on/
-- react_reserved_count): aqui sao TRES acoes por conta, e tres pares de colunas
-- numa tabela viva e como o teto acaba virando texto livre. A chave primaria ja
-- serializa a reserva concorrente da mesma conta e acao.
create table if not exists public.li_sender_engagement_usage (
  unipile_account_id text        not null,
  usage_date         date        not null,
  action             text        not null,
  reserved_count     integer     not null default 0,
  last_reserved_at   timestamptz,

  constraint li_sender_engagement_usage_pkey
    primary key (unipile_account_id, usage_date, action),
  constraint li_sender_engagement_usage_action_check
    check (action in ('visit','like','comment')),
  constraint li_sender_engagement_usage_reserved_count_check
    check (reserved_count >= 0),
  constraint li_sender_engagement_usage_unipile_account_id_fkey
    foreign key (unipile_account_id) references public.li_senders (unipile_account_id) on delete cascade
);

comment on table public.li_sender_engagement_usage is
  'Reservas do dia por conta e tipo de acao (RF-21), no molde do li_senders.react_reserved_* do v1. '
  'usage_date e a data no fuso DA CONTA (#54). A reserva NAO volta: disparo que falhou consumiu cota '
  'do dia, de proposito - sem rota de apagar comentario, errar para menos e a direcao segura. '
  'Escritor unico: ob_li_reserve_engagement.';
comment on column public.li_sender_engagement_usage.last_reserved_at is
  'Ultima reserva desta conta nesta acao. E o espacamento entre atos publicos: visita 3 min, curtida '
  '5 min, comentario 15 min (contrato #127). O teto diario limita o VOLUME; isto limita o RITMO.';

-- -----------------------------------------------------------------------------
-- 4) updated_at automatico (mesma convencao das demais tabelas do motor)
-- -----------------------------------------------------------------------------
drop trigger if exists ob_li_engagements_moddatetime on public.ob_li_engagements;
create trigger ob_li_engagements_moddatetime before update on public.ob_li_engagements
  for each row execute function extensions.moddatetime (updated_at);

-- -----------------------------------------------------------------------------
-- 5) RLS e privilegios
-- -----------------------------------------------------------------------------
-- ATENCAO (licao do 003): o ALTER DEFAULT PRIVILEGES do schema public JA deu ALL a
-- anon e authenticated no instante do CREATE TABLE. "grant select" sozinho e no-op;
-- o que fecha e o REVOKE. E a RLS nao segura TRUNCATE.
-- Conferir com has_table_privilege(), nunca com information_schema.role_table_grants,
-- que so mostra o que o papel atual enxerga.
alter table public.ob_li_engagements        enable row level security;
alter table public.ob_li_post_screenings    enable row level security;
alter table public.li_sender_engagement_usage enable row level security;

revoke all on public.ob_li_engagements, public.ob_li_post_screenings,
              public.li_sender_engagement_usage
  from anon;

revoke insert, update, delete, truncate, references, trigger
  on public.ob_li_engagements, public.ob_li_post_screenings,
     public.li_sender_engagement_usage
  from authenticated;

grant select on public.ob_li_engagements, public.ob_li_post_screenings,
                public.li_sender_engagement_usage
  to authenticated;

drop policy if exists team_read on public.ob_li_engagements;
create policy team_read on public.ob_li_engagements
  for select to authenticated using ((select public.is_luby_team()));

drop policy if exists team_read on public.ob_li_post_screenings;
create policy team_read on public.ob_li_post_screenings
  for select to authenticated using ((select public.is_luby_team()));

drop policy if exists team_read on public.li_sender_engagement_usage;
create policy team_read on public.li_sender_engagement_usage
  for select to authenticated using ((select public.is_luby_team()));
