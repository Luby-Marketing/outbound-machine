-- =============================================================================
-- 018_ob_li_tetos_e_chave.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 2.0
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- PRD:     RF-19, RF-21, RF-38
--
-- >>> ARQUIVO SEPARADO DE PROPOSITO. Isto ALTERA DUAS TABELAS DE PRODUCAO -
-- >>> li_senders (as contas reais, compartilhadas com o outbound ao vivo) e
-- >>> ob_campaigns (as campanhas no ar). Mudanca de schema em tabela viva nao fica
-- >>> enterrada no meio de um arquivo de objetos novos. Mesma decisao do 010.
--
-- Aditiva e INERTE: as tres colunas de teto nascem com default constante (sem
-- rewrite da tabela) e ninguem as le ainda; a chave nasce false em toda campanha.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) li_senders - os tres tetos novos (RF-21)
-- -----------------------------------------------------------------------------
-- COTAS PROPRIAS. Nenhum passo novo gasta convite, mensagem nem a cota de reacao
-- da rotina v1. NADA do que ja existe muda aqui: daily_invite_cap,
-- daily_message_cap, weekly_invite_cap, daily_react_cap, action_tokens e
-- read_tokens ficam exatamente como estao.
--
-- Os numeros vem do PRD e sao deliberadamente baixos. O teto de curtida importa
-- duas vezes: o LinkedIn SOMA as curtidas da conta, de rotina e de campanha, entao
-- 80 (v1) + 15 (aqui) = 95/dia, abaixo do limite pratico de ~100 registrado no v1.
-- Subir qualquer um dos dois consome essa margem.
alter table public.li_senders
  add column if not exists daily_visit_cap      integer not null default 30,
  add column if not exists daily_step_like_cap  integer not null default 15,
  add column if not exists daily_comment_cap    integer not null default 8;

do $mig$
begin
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.li_senders'::regclass
                   and conname  = 'li_senders_daily_visit_cap_check') then
    alter table public.li_senders
      add constraint li_senders_daily_visit_cap_check check (daily_visit_cap >= 0);
  end if;
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.li_senders'::regclass
                   and conname  = 'li_senders_daily_step_like_cap_check') then
    alter table public.li_senders
      add constraint li_senders_daily_step_like_cap_check check (daily_step_like_cap >= 0);
  end if;
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.li_senders'::regclass
                   and conname  = 'li_senders_daily_comment_cap_check') then
    alter table public.li_senders
      add constraint li_senders_daily_comment_cap_check check (daily_comment_cap >= 0);
  end if;
end
$mig$;

-- ZERO E PERMITIDO DE PROPOSITO: e a parada de emergencia por conta. Zerar
-- daily_comment_cap de uma conta para de comentar por aquela conta em TODAS as
-- campanhas, sem pausar campanha nenhuma e sem desligar a chave (desligar a chave
-- de campanha no ar PULA os passos e avanca a matricula - nao e parada, e pulo).
comment on column public.li_senders.daily_visit_cap is
  'RF-21: teto diario de VISITAS DE PERFIL pelos passos de cadencia, por conta e global entre campanhas. Default 30. Nao consome convite, mensagem nem daily_react_cap. A visita soma com os lookups de perfil dos convites. Zero = parada de emergencia desta acao nesta conta.';
comment on column public.li_senders.daily_step_like_cap is
  'RF-21: teto diario de CURTIDAS pelos passos de cadencia, por conta e global entre campanhas. Default 15. E SEPARADO do daily_react_cap (rotina v1, default 80), mas o LinkedIn SOMA os dois: 80+15=95/dia, abaixo do limite pratico de ~100 do v1. Subir qualquer um dos dois consome essa margem. Zero = parada de emergencia.';
comment on column public.li_senders.daily_comment_cap is
  'RF-21: teto diario de COMENTARIOS, por conta e global entre campanhas. Default 8. E o teto do ato mais arriscado da feature: comentario e publico, permanente (nao ha rota de apagar nesta instancia) e assinado por uma pessoa real. A piloto do RF-45 roda com 5. Zero = parada de emergencia desta conta.';

-- -----------------------------------------------------------------------------
-- 2) ob_campaigns.li_engagement_steps - a chave (RF-19)
-- -----------------------------------------------------------------------------
-- Nasce FALSE em toda campanha, inclusive nas que estao no ar. Enquanto estiver
-- false, o ob_tick segue pulando os tipos novos com linkedin_step_deferred,
-- exatamente como hoje - e por isso esta migration nao muda o comportamento de
-- nenhuma campanha.
alter table public.ob_campaigns
  add column if not exists li_engagement_steps boolean not null default false;

comment on column public.ob_campaigns.li_engagement_steps is
  'RF-19: liga os passos visitar/curtir/comentar NESTA campanha. Default false em toda campanha, inclusive nas que ja existiam - e o que garante "0 passos novos em campanha anterior a feature". So pode ser ligada em campanha paused, sem matricula e com content.language em todo passo de comentario (trigger trg_ob_campaigns_li_engagement_key). NAO DESLIGUE de campanha no ar: isso nao para os passos, PULA cada um e avanca a matricula. Para parar de verdade, pause a campanha ou zere o teto da conta.';

-- -----------------------------------------------------------------------------
-- 3) O trigger que protege o RF-19 e o RF-38
-- -----------------------------------------------------------------------------
-- Tres recusas, uma por risco:
--   (a) campanha nao pausada  -> ligar numa campanha ativa e disparar ato publico
--       sem ninguem ter revisado a cadencia;
--   (b) campanha com matricula -> RF-19 e "so campanhas novas". Matricula existente
--       significa lead ja andando na cadencia, que nunca combinou com estes passos;
--   (c) passo de comentario sem content.language -> RF-38. Sem idioma explicito o
--       comentario nao sai, e um passo que nunca executa e pior do que um passo que
--       nao existe: some do resumo de ativacao e vira "por que nao comentou?".
--
-- DESLIGAR passa livre: e alavanca de emergencia, e prender a saida seria prender
-- quem esta tentando parar.
--
-- LIMITE CONHECIDO, explicitado de proposito: a conferencia (c) acontece NO INSTANTE
-- em que a chave e ligada. Ligar a chave numa campanha pausada antes de a sequencia
-- existir passa (nao ha passo de comentario), e um passo sem idioma criado DEPOIS
-- nao volta a passar por aqui. Quem fecha esse caso e a guarda de execucao da 5.0,
-- que pula o passo com li_engage:sem_idioma. As duas camadas sao previstas pelo
-- RF-38 e nenhuma sozinha basta - ver contrato #128.
create or replace function public.ob_li_campaign_key_guard()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $fn$
declare
  v_enrollments int;
  v_sem_idioma  int;
begin
  -- So o LIGAR e barrado. Ja estava ligada, ou esta sendo desligada: passa.
  if not coalesce(new.li_engagement_steps, false) then
    return new;
  end if;
  if tg_op = 'UPDATE' and coalesce(old.li_engagement_steps, false) then
    return new;
  end if;

  if new.status is distinct from 'paused' then
    raise exception
      'li_engagement_steps: so pode ser ligada com a campanha pausada (status = %). Crie pausada, revise a cadencia e ligue depois. RF-19.',
      coalesce(new.status, '(null)')
      using errcode = '22023';
  end if;

  select count(*) into v_enrollments
    from public.ob_enrollments e
   where e.campaign_id = new.id;
  if v_enrollments > 0 then
    raise exception
      'li_engagement_steps: so pode ser ligada em campanha sem leads carregados (% matricula(s)). Os passos novos entram so em campanha nova. RF-19.',
      v_enrollments
      using errcode = '22023';
  end if;

  select count(*) into v_sem_idioma
    from public.ob_steps s
    join public.ob_sequences q on q.id = s.sequence_id
   where q.campaign_id = new.id
     and s.type = 'linkedin_comment_post'
     and nullif(btrim(coalesce(s.content->>'language', '')), '') is null;
  if v_sem_idioma > 0 then
    raise exception
      'li_engagement_steps: % passo(s) de comentario sem idioma definido (content.language). O comentario e publico e permanente: ele nao sai numa lingua que ninguem escolheu. RF-38.',
      v_sem_idioma
      using errcode = '22023';
  end if;

  return new;
end;
$fn$;

comment on function public.ob_li_campaign_key_guard() is
  'Trigger de ob_campaigns: so deixa LIGAR li_engagement_steps em campanha paused, sem matricula e com content.language em todo passo linkedin_comment_post (RF-19, RF-38). Desligar passa livre. A conferencia do idioma vale no instante de ligar; a guarda de execucao da 5.0 (li_engage:sem_idioma) cobre o passo criado depois - contrato #128.';

-- SO na coluna da chave. NAO entra `status` na lista: com a chave ja ligada o
-- guard passa direto de qualquer jeito (ligar a campanha depois de revisar e o
-- gesto de go-live), entao incluir `status` so poria uma funcao nova no caminho de
-- escrita de TODA mudanca de status de TODA campanha - inclusive do
-- `UPDATE ob_campaigns SET status='paused'`, que e a parada de emergencia do motor.
drop trigger if exists trg_ob_campaigns_li_engagement_key on public.ob_campaigns;
create trigger trg_ob_campaigns_li_engagement_key
  before insert or update of li_engagement_steps on public.ob_campaigns
  for each row execute function public.ob_li_campaign_key_guard();
