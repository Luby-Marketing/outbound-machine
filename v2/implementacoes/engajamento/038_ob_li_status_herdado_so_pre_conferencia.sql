-- =============================================================================
-- 038_ob_li_status_herdado_so_pre_conferencia.sql
-- Visitar, curtir e comentar como passos da cadencia  |  C1 do review de 2026-10-01
--
-- >>> SUPERSEDE o corpo de `036_ob_li_status_origem_pre_conferencia.sql` (e, por ele, o do
-- >>> `031`). Os dois ficam como registro historico. Este arquivo e o ESTADO FINAL da funcao.
--
-- ########################## O QUE MUDA AQUI, E POR QUE ##########################
-- C1 (Alta) do review de 2026-10-01 (tasks/prd-comentarios-linkedin/codereview.md).
-- O `036` escolheu como discriminador da linha herdada a PRESENCA de `payload.achado_por`.
-- Mas essa chave tem DOIS autores na edge ob-li-engage:
--   `recordFoundComment(..., "pre_conferencia")`  (index.ts:1298) - a linha HERDADA: a conta
--      ja tinha aquele comentario no post e esta campanha nao publicou nada;
--   `recordFoundComment(..., "reconcile")`        (index.ts:1451) - o OPOSTO: o POST saiu, deu
--      timeout/5xx, a linha virou `uncertain`, e o reconcile foi procurar. A pre-conferencia
--      PROVADA, antes do POST, ja havia dito que a conta NAO tinha comentario naquele post -
--      portanto o que o reconcile acha e o NOSSO comentario, publicado por esta campanha.
-- Testando a presenca, a linha do `reconcile` saia da taxa de resposta pelos dois lados e
-- aparecia na lista de remocao rotulada "a campanha nao publicou nada". Agora o teste e pelo
-- VALOR (`= 'pre_conferencia'`), nos dois pontos. Valor desconhecido = 'campanha' / conta na
-- taxa: so o marcador explicito da pre-conferencia tira uma linha do que a campanha publicou.
-- Nenhuma linha viva muda de classificacao: a unica linha com `achado_por` no banco em
-- 2026-10-01 e a da piloto, com 'pre_conferencia'.
-- ###############################################################################
--
-- O QUE O `036` JA CORRIGIA, e segue valendo, DOIS BUGS DO QA DE 2026-09-25
-- (tasks/prd-comentarios-linkedin/bugs.md),
-- os dois nascidos do contrato #180: uma linha `done` NAO significa que esta campanha
-- publicou. Quando a pre-conferencia do RF-27 acha um comentario que a conta JA tinha feito
-- naquele post, a edge grava `done` apontando para o comentario existente, com
-- `payload.achado_por`, e nao publica nada.
--
--   BUG-01 (Alta) - `metricas.taxa_de_resposta` contava essas linhas. Na piloto deu
--     `leads_comentados = 3` quando so 2 receberam comentario DESTA campanha: o denominador
--     da meta principal do PRD (">= 8% dos leads comentados respondem") inflado em 50%.
--     Agora `resp` exclui a linha da pre-conferencia.
--     ATENCAO: `aproveitamento_da_triagem` NAO muda. Ele mede o FUNIL da IA (a publicacao foi
--     analisada, aprovada e um texto foi escrito), e isso aconteceu de verdade tambem na linha
--     herdada. Mudar os dois seria alargar o bug alem do que ele e.
--
--   BUG-02 (Alta) - `comentarios_publicados` (a lista de remocao manual do RF-41) trazia os
--     dois tipos com as MESMAS chaves. Para remover a mao os dois contam, mas quem remove
--     precisa saber o que a maquina fez. Agora cada item traz `origem`:
--       'campanha'         - esta campanha escreveu e publicou;
--       'ja_estava_no_ar'  - a conta ja tinha comentado; a pre-conferencia so achou.
--     A skill `status-campanha-outbound` ganhou a coluna correspondente.
--
-- O que este arquivo NAO resolve, e por que: na linha herdada, `comment_language` segue sendo
-- o idioma do PASSO enquanto `comment_text` foi trocado pelo texto que esta no ar (podem ser
-- linguas diferentes), e isso e de proposito. O texto que a campanha tinha escrito deixou de
-- se perder na edge **v8** (publicada em 2026-09-25, `payload.texto_que_sairia`, #186): quem
-- conta a historia e o par `origem` + `texto_que_sairia`, nao a coluna de idioma.
--
-- Tambem NAO muda aqui, por decisao escrita (M1 do review de 2026-10-01): `volume.comentario`
-- conta a linha herdada em `concluidos` e `leads_alcancados`, porque o PASSO de fato terminou
-- (a edge leu a publicacao, achou o comentario e encerrou a matricula naquele toque). Quem
-- separa o que a campanha publicou e a lista de remocao, pelo `origem`, e e a skill de status
-- que diz isso na tela ("dos quais N ja estavam no ar").
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- Spec:    tasks/prd-comentarios-linkedin/techspec.md ("Monitoramento e observabilidade",
--          "Principais interfaces")
-- PRD:     RF-35 (descartes por familia), RF-41 (lista de remocao manual), RF-42 (dados do
--          resumo de ativacao), RF-43 (status junto de convite e mensagem) e as metricas
--          "taxa de resposta" e "aproveitamento da triagem"
--
-- ob_li_engagement_status(p_campaign_id, p_lead_id default null) -> jsonb
-- SO LEITURA. Alimenta o status, o relatorio e o resumo de ativacao da skill (9.0). As
-- chaves e as formulas sao contrato (#158 a #160 do README desta pasta); a suite 031
-- confere cada chave no RETORNO, nao no texto desta funcao (#107).
--
-- >>> A LISTA DE REMOCAO (RF-41) VEM COMPLETA, SEMPRE (#73). Nao ha parametro de limite:
-- >>> comentario e publico e permanente, e uma lista cortada deixaria comentario no ar sem
-- >>> ninguem saber. A conta que comentou sai do REGISTRO (#102), nunca da conta da
-- >>> matricula de hoje: so ela consegue apagar o comentario, a mao.
--
-- >>> O que filtra por lead (p_lead_id) e o que nao filtra: volume, listas, pulados,
-- >>> descartes, falhas, respostas e metricas filtram; `cotas` e `resumo_ativacao` sao da
-- >>> campanha (a cota e da conta e global entre campanhas).
--
-- SECURITY DEFINER pelo #10: li_senders, li_market_config e o registro tem RLS sem policy,
-- e fora do service_role o teto e o fuso viriam nulos em silencio. EXECUTE so para o
-- service_role (#117). Nenhuma escrita, entao `stable`.
--
-- Migrations, em ordem:
--   ob_li_engagement_status_v1         (2026-09-17) - a primeira versao
--   ob_li_engagement_status_v2_review  (2026-09-17) - o arquivo inteiro de novo, com o review da 7.0:
--     M1  `pode_ter_sido_publicado` passa a incluir o comentario DEVOLVIDO A FILA depois de a edge
--         reivindicar a linha (`payload.ultimo_adiamento`), que podia ficar parado para sempre fora
--         das duas listas;
--     m1  `reprovados_na_triagem` separa a triagem do v1 da de comentario (quem calibra o prompt do
--         comentario precisa ver so a dele);
--     m2  "reprovado na triagem" virou o positivo (`bool_or` do descarte de triagem): um motivo novo
--         de descarte nao apaga mais a reprovacao;
--     m3  a bandeira do balde de leitura usa a formula do ob_li_reserve_read, e nao `read_tokens is null`.
--   ob_li_status_origem_pre_conferencia (2026-09-25) - `036`: BUG-01 e BUG-02 do QA.
--   ob_li_status_herdado_so_pre_conferencia (2026-10-01) - ESTE arquivo: C1 do review, o
--     discriminador passa a ser o VALOR de `achado_por`. Patch ANCORA-ABORTA derivado do corpo
--     vivo (#84, #111): duas ancoras, e o resultado so e aplicado se o md5 bater com o deste
--     arquivo. Tudo fora das duas ancoras fica identico POR CONSTRUCAO.
--     md5 do corpo, antes: 64c74a8d67fdf84b1f3c9c56189e9986 (bruto) / f56a720b... (normalizado)
--     md5 do corpo, depois: 5ef613631d618d3524dee6540c59ccef (bruto) / f41faa2f... (normalizado)
--   A guarda (0) so deixa substituir um corpo conhecido.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: a funcao nao existe, ou e um corpo que conhecemos - a v1 ou a v2 da 7.0, o do
--    `036` (o vivo de 25/09 a 01/10), ou ja a versao deste arquivo (reaplicar passa).
--    Um corpo diferente por fora seria apagado em silencio (#84). A funcao e so leitura,
--    entao a guarda e a unica protecao: nao ha dry-run que mostre o estrago.
-- -----------------------------------------------------------------------------
do $guard$
declare
  v_md5 text;
begin
  select md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')))
    into v_md5
    from pg_proc p
   where p.oid = to_regprocedure('public.ob_li_engagement_status(uuid, uuid)');
  if v_md5 is not null and v_md5 not in ('cdc553e1a19030e0010bc4252ddaa582',   -- v1 da 7.0
                                         '85ac35fe62bf44d183f7d3bc23ed24cc',   -- v2_review da 7.0 (vivo ate 25/09)
                                         'f56a720bf8355ba680570a1cd5d55055',   -- 036 (vivo de 25/09 a 01/10)
                                         'f41faa2fa7401729840124c6fbe11dde')   -- este arquivo (reaplicacao)
  then
    raise exception '038: ob_li_engagement_status ja existe com outro corpo (md5 normalizado %). Derive o patch do corpo vivo.', v_md5;
  end if;
end
$guard$;

-- -----------------------------------------------------------------------------
-- 1) ob_li_engagement_status
-- -----------------------------------------------------------------------------
create or replace function public.ob_li_engagement_status(
  p_campaign_id uuid,
  p_lead_id     uuid default null
) returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_camp       public.ob_campaigns%rowtype;
  v_volume     jsonb;
  v_publicados jsonb;
  v_incertos   jsonb;
  v_pulados    jsonb;
  v_descartes  jsonb;
  v_falhas     jsonb;
  v_respostas  jsonb;
  v_cotas      jsonb;
  v_metricas   jsonb;
  v_resumo     jsonb;
begin
  select * into v_camp from public.ob_campaigns where id = p_campaign_id;
  if not found then
    raise exception 'ob_li_engagement_status: campanha inexistente: %', p_campaign_id
      using errcode = '22023';
  end if;

  -- ------------------------------------------------------------------- VOLUME
  -- Por tipo de passo, com as tres chaves sempre presentes (campanha sem passo novo da
  -- zeros). O registro diz em que ponto cada linha esta; `passos_pulados` sai do evento
  -- step_skipped (ob_skip_step), o unico rastro do pulo que nao deixa linha no registro
  -- (opt-out, chave desligada, preludio do tick).
  with k(action, step_type) as (
    values ('visit', 'linkedin_visit'), ('like', 'linkedin_react_post'), ('comment', 'linkedin_comment_post')
  ), linhas as (
    select k.action,
           count(*) filter (where g.status = 'done')::int                   as concluidos,
           count(distinct g.lead_id) filter (where g.status = 'done')::int  as leads_alcancados,
           count(*) filter (where g.status = 'ready')::int                  as prontos,
           count(*) filter (where g.status = 'queued')::int                 as na_fila,
           count(*) filter (where g.status = 'in_flight')::int              as em_voo,
           count(*) filter (where g.status = 'uncertain')::int              as incertos,
           count(*) filter (where g.status = 'failed')::int                 as falhas,
           count(*) filter (where g.status = 'discarded')::int              as descartados,
           count(*) filter (where g.status = 'skipped')::int                as pulados_no_registro
      from k
      left join public.ob_li_engagements g
        on g.campaign_id = p_campaign_id
       and g.action = k.action
       and (p_lead_id is null or g.lead_id = p_lead_id)
     group by k.action
  ), pulos as (
    select s.type as step_type, count(*)::int as n
      from public.ob_activities a
      join public.ob_steps s on s.id = a.step_id
     where a.campaign_id = p_campaign_id
       and a.event_type = 'step_skipped'
       and s.type in ('linkedin_visit', 'linkedin_react_post', 'linkedin_comment_post')
       and (p_lead_id is null or a.lead_id = p_lead_id)
     group by s.type
  ), vol as (
    select l.action,
           jsonb_build_object(
             'concluidos',          l.concluidos,
             'leads_alcancados',    l.leads_alcancados,
             'prontos',             l.prontos,
             'na_fila',             l.na_fila,
             'em_voo',              l.em_voo,
             'incertos',            l.incertos,
             'falhas',              l.falhas,
             'descartados',         l.descartados,
             'pulados_no_registro', l.pulados_no_registro,
             'passos_pulados',      coalesce(p.n, 0)) as obj
      from linhas l
      join k on k.action = l.action
      left join pulos p on p.step_type = k.step_type
  )
  select jsonb_build_object(
           'visita',     (select v.obj from vol v where v.action = 'visit'),
           'curtida',    (select v.obj from vol v where v.action = 'like'),
           'comentario', (select v.obj from vol v where v.action = 'comment'))
    into v_volume;

  -- ---------------------------------------- LISTA DE REMOCAO MANUAL (RF-41, #73)
  -- Um item por comentario `done`, sem agrupar: e para bater linha a linha com o registro.
  -- Comentario que sumiu (sumiu_em) continua na lista: foi publicado, e quem apaga confere.
  select coalesce(jsonb_agg(jsonb_build_object(
           'engagement_id',     g.id,
           'lead_id',           g.lead_id,
           'lead_nome',         nullif(btrim(concat_ws(' ', l.first_name, l.last_name)), ''),
           'empresa',           l.company,
           'linkedin_url',      l.linkedin_url,
           'post_url',          g.post_url,
           'post_id',           g.post_id,
           'comment_id',        g.comment_id,
           -- BUG-02 / #180: os dois tipos entram na lista, porque para remover A MAO os dois
           -- contam - mas quem vai remover precisa saber o que a maquina fez. 'ja_estava_no_ar'
           -- e a linha em que a pre-conferencia do RF-27 achou um comentario que a conta ja
           -- tinha feito naquele post: NINGUEM publicou nada por esta campanha, e o `texto`
           -- abaixo e o que esta de fato no ar (a edge o substitui), nao o que a IA escreveu.
           -- >>> O TESTE E PELO VALOR, NAO PELA PRESENCA (C1 do review de 2026-10-01). A edge
           -- grava `achado_por` em DOIS lugares, e o outro e o OPOSTO deste: no `reconcile` o
           -- POST saiu, a pre-conferencia provada ja havia dito que a conta nao tinha comentario
           -- naquele post, e o que o reconcile acha e o NOSSO comentario. Logo 'reconcile' e
           -- origem 'campanha'. Valor desconhecido tambem e 'campanha': so o marcador explicito
           -- da pre-conferencia diz "esta campanha nao publicou isto".
           'origem',            case when coalesce(g.payload->>'achado_por', '') = 'pre_conferencia'
                                     then 'ja_estava_no_ar' else 'campanha' end,
           'texto',             g.comment_text,
           'idioma',            g.comment_language,
           -- #102: a conta que COMENTOU, do registro. Nunca e.assigned_linkedin_account.
           'conta',             g.unipile_account_id,
           'conta_nome',        s.display_name,
           'comentado_em',      g.done_at,
           'lead_respondeu_em', g.lead_replied_at,
           'sumiu_em',          g.comment_gone_at)
         order by g.done_at, g.id), '[]'::jsonb)
    into v_publicados
    from public.ob_li_engagements g
    left join public.ob_leads l   on l.id = g.lead_id
    left join public.li_senders s on s.unipile_account_id = g.unipile_account_id
   where g.campaign_id = p_campaign_id
     and g.action = 'comment'
     and g.status = 'done'
     and (p_lead_id is null or g.lead_id = p_lead_id);

  -- ------------------------------------------------ PODE TER SIDO PUBLICADO
  -- Tres situacoes, e a regra de todas e a mesma: a edge JA reivindicou a linha, entao o POST
  -- pode ter saido e o comentario pode estar no ar.
  --   incerto             `uncertain` - so o reconcile decide;
  --   em_voo              `in_flight` - a edge reivindicou e nao voltou (orfao do #150);
  --   devolvida_pela_conta (review M1) - `queued` ou `failed` com `payload.ultimo_adiamento`, o
  --                       carimbo que so o adiamento por erro ATRIBUIDO A CONTA grava (#137). Na
  --                       maioria (429, 401/403) o provedor recusou e nada saiu, mas o 4xx de
  --                       `type` desconhecido nao prova isso (decisao 5), e a linha pode ficar
  --                       parada para sempre se a campanha pausar, o lead pedir opt-out ou a
  --                       desistencia de 3 dias uteis gravar `failed` - sem nunca rodar a
  --                       pre-conferencia que a resolveria. Quem apaga a mao confere pelo post.
  -- Linha que nunca foi reivindicada, ou que falhou ANTES do provedor (sem texto publicavel,
  -- post inexistente), fica de fora: ali nada saiu.
  select coalesce(jsonb_agg(jsonb_build_object(
           'engagement_id', g.id,
           'lead_id',       g.lead_id,
           'lead_nome',     nullif(btrim(concat_ws(' ', l.first_name, l.last_name)), ''),
           'empresa',       l.company,
           'linkedin_url',  l.linkedin_url,
           'post_url',      g.post_url,
           'post_id',       g.post_id,
           'texto',         g.comment_text,
           'idioma',        g.comment_language,
           'conta',         g.unipile_account_id,
           'conta_nome',    s.display_name,
           'situacao',      case g.status
                              when 'uncertain' then 'incerto'
                              when 'in_flight' then 'em_voo'
                              else 'devolvida_pela_conta'
                            end,
           'motivo',        coalesce(g.reason, g.payload->'ultimo_adiamento'->>'motivo'),
           'desde',         case g.status
                              when 'uncertain' then coalesce((g.payload->>'incerto_desde')::timestamptz, g.updated_at)
                              else coalesce(g.claimed_at, g.updated_at)
                            end,
           'buscas',        coalesce((g.payload->>'reconcile_buscas')::int, 0))
         order by g.updated_at, g.id), '[]'::jsonb)
    into v_incertos
    from public.ob_li_engagements g
    left join public.ob_leads l   on l.id = g.lead_id
    left join public.li_senders s on s.unipile_account_id = g.unipile_account_id
   where g.campaign_id = p_campaign_id
     and g.action = 'comment'
     and (g.status in ('uncertain', 'in_flight')
          or (g.status in ('queued', 'failed')
              and g.claimed_at is not null
              and g.payload ? 'ultimo_adiamento'))
     and (p_lead_id is null or g.lead_id = p_lead_id);

  -- ------------------------------------------------------ PULADOS POR MOTIVO
  select coalesce(jsonb_agg(jsonb_build_object(
           'acao',   q.acao,
           'motivo', q.motivo,
           'total',  q.n)
         order by q.n desc, q.acao, q.motivo), '[]'::jsonb)
    into v_pulados
    from (select case s.type when 'linkedin_visit' then 'visita'
                             when 'linkedin_react_post' then 'curtida'
                             else 'comentario' end as acao,
                 coalesce(a.payload->>'reason', '(sem motivo)') as motivo,
                 count(*)::int as n
            from public.ob_activities a
            join public.ob_steps s on s.id = a.step_id
           where a.campaign_id = p_campaign_id
             and a.event_type = 'step_skipped'
             and s.type in ('linkedin_visit', 'linkedin_react_post', 'linkedin_comment_post')
             and (p_lead_id is null or a.lead_id = p_lead_id)
           group by 1, 2) q;

  -- ------------------------------------------------ DESCARTES POR FAMILIA (RF-35)
  select coalesce(jsonb_agg(jsonb_build_object(
           'familia', f.familia,
           'total',   f.total,
           'motivos', f.motivos)
         order by f.total desc, f.familia), '[]'::jsonb)
    into v_descartes
    from (select m.familia,
                 sum(m.n)::int as total,
                 jsonb_agg(jsonb_build_object(
                   'acao',   m.acao,
                   'motivo', m.motivo,
                   'total',  m.n)
                 order by m.n desc, m.acao, m.motivo) as motivos
            from (select coalesce(g.family, '(sem familia)') as familia,
                         case g.action when 'visit' then 'visita' when 'like' then 'curtida' else 'comentario' end as acao,
                         coalesce(g.reason, '(sem motivo)') as motivo,
                         count(*)::int as n
                    from public.ob_li_engagements g
                   where g.campaign_id = p_campaign_id
                     and g.status = 'discarded'
                     and (p_lead_id is null or g.lead_id = p_lead_id)
                   group by 1, 2, 3) m
           group by m.familia) f;

  -- ------------------------------------------------------- FALHAS POR MOTIVO
  -- `sem_efeito` conta as falhas com payload.noop: falha do post, que nao diz nada da conta
  -- e fica fora da taxa de falha do alerta (#93).
  select coalesce(jsonb_agg(jsonb_build_object(
           'acao',       q.acao,
           'motivo',     q.motivo,
           'total',      q.n,
           'sem_efeito', q.noop)
         order by q.n desc, q.acao, q.motivo), '[]'::jsonb)
    into v_falhas
    from (select case g.action when 'visit' then 'visita' when 'like' then 'curtida' else 'comentario' end as acao,
                 coalesce(g.reason, '(sem motivo)') as motivo,
                 count(*)::int as n,
                 count(*) filter (where g.payload ? 'noop')::int as noop
            from public.ob_li_engagements g
           where g.campaign_id = p_campaign_id
             and g.status = 'failed'
             and (p_lead_id is null or g.lead_id = p_lead_id)
           group by 1, 2) q;

  -- ------------------------------------------------- RESPOSTAS AOS COMENTARIOS
  -- Resposta a comentario nao e resposta da campanha (RF-40, #155): nada aqui le
  -- messages_received nem o funil. O texto da resposta nao existe no banco (LGPD, #154).
  select jsonb_build_object(
           'total',              count(*) filter (where g.lead_replied_at is not null)::int,
           'leads',              count(distinct g.lead_id) filter (where g.lead_replied_at is not null)::int,
           'avisos_pendentes',   count(*) filter (where g.lead_replied_at is not null
                                                    and g.reply_notified_at is null
                                                    and not (g.payload ? 'aviso_abandonado'))::int,
           'avisos_abandonados', count(*) filter (where g.payload ? 'aviso_abandonado')::int,
           'em_acompanhamento',  count(*) filter (where g.next_watch_at is not null)::int,
           'lista', coalesce(jsonb_agg(jsonb_build_object(
                      'engagement_id',    g.id,
                      'lead_id',          g.lead_id,
                      'lead_nome',        nullif(btrim(concat_ws(' ', l.first_name, l.last_name)), ''),
                      'empresa',          l.company,
                      'post_url',         g.post_url,
                      'conta',            g.unipile_account_id,
                      'conta_nome',       s.display_name,
                      'comentado_em',     g.done_at,
                      'respondeu_em',     g.lead_replied_at,
                      'avisado_em',       g.reply_notified_at,
                      'aviso_abandonado', g.payload->>'aviso_abandonado')
                    order by g.lead_replied_at, g.id)
                    filter (where g.lead_replied_at is not null), '[]'::jsonb))
    into v_respostas
    from public.ob_li_engagements g
    left join public.ob_leads l   on l.id = g.lead_id
    left join public.li_senders s on s.unipile_account_id = g.unipile_account_id
   where g.campaign_id = p_campaign_id
     and g.action = 'comment'
     and g.status = 'done'
     and (p_lead_id is null or g.lead_id = p_lead_id);

  -- ------------------------------------------------ COTAS POR CONTA E TIPO (RF-43)
  -- As contas da campanha: remetentes, contas fixadas nas matriculas e contas que ja agiram.
  -- O dia e o DA CONTA (#54). `usado` e o mesmo numero que ob_li_reserve_engagement compara
  -- com o teto: o maior entre o registro de hoje (o que ja passou da reserva) e as reservas
  -- do dia, que incluem a trava por erro de conta (#136). A cota e global entre campanhas.
  with contas as (
    select cs.linkedin_account_id as conta
      from public.ob_campaign_senders cs
     where cs.campaign_id = p_campaign_id and cs.linkedin_account_id is not null
    union
    select e.assigned_linkedin_account
      from public.ob_enrollments e
     where e.campaign_id = p_campaign_id and e.assigned_linkedin_account is not null
    union
    select g.unipile_account_id
      from public.ob_li_engagements g
     where g.campaign_id = p_campaign_id and g.unipile_account_id is not null
  ), base as (
    select s.unipile_account_id as conta,
           s.display_name, s.active, s.market,
           -- a MESMA conta do ob_li_reserve_read (review m3): saldo + recarga desde o ultimo
           -- carimbo, limitado pelo maximo. `read_tokens is null` sozinho dizia "nao le" para
           -- conta que le (a recarga basta), e "le" para conta cujo saldo acabou agora.
           least(coalesce(s.read_tokens_max, 20),
                 coalesce(s.read_tokens, 0)
                 + extract(epoch from (now() - coalesce(s.read_tokens_refilled_at, now())))
                   * coalesce(s.read_refill_per_hour, 60) / 3600.0) as leitura_projetada,
           s.daily_visit_cap, s.daily_step_like_cap, s.daily_comment_cap,
           coalesce(mc.business_tz, 'America/New_York') as tz,
           (now() at time zone coalesce(mc.business_tz, 'America/New_York'))::date as hoje
      from contas c
      join public.li_senders s on s.unipile_account_id = c.conta
      left join public.li_market_config mc on mc.market = lower(s.market)
  ), uso as (
    select b.conta, k.action,
           case k.action when 'visit' then b.daily_visit_cap
                         when 'like'  then b.daily_step_like_cap
                         else              b.daily_comment_cap end as teto,
           greatest(
             (select count(*)
                from public.ob_li_engagements g
               where g.unipile_account_id = b.conta
                 and g.action = k.action
                 and g.status in ('queued', 'in_flight', 'done', 'uncertain', 'failed')
                 and (coalesce(g.done_at, g.claimed_at, g.created_at) at time zone b.tz)::date = b.hoje),
             coalesce((select u.reserved_count
                         from public.li_sender_engagement_usage u
                        where u.unipile_account_id = b.conta
                          and u.action = k.action
                          and u.usage_date = b.hoje), 0))::int as usado,
           (select count(*)
              from public.ob_li_engagements g
             where g.unipile_account_id = b.conta
               and g.action = k.action
               and g.status = 'done'
               and (g.done_at at time zone b.tz)::date = b.hoje)::int as concluidos_hoje
      from base b
      cross join (values ('visit'), ('like'), ('comment')) k(action)
  ), acoes as (
    select u.conta, u.action,
           jsonb_build_object(
             'teto',            u.teto,
             'usado',           u.usado,
             'concluidos_hoje', u.concluidos_hoje,
             'restante',        greatest(u.teto - u.usado, 0)) as obj
      from uso u
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'conta',                b.conta,
           'conta_nome',           b.display_name,
           'ativa',                b.active,
           'mercado',              b.market,
           'fuso',                 b.tz,
           'dia_da_conta',         b.hoje,
           'janela_aberta_agora',  coalesce(public.ob_li_in_window(b.conta), false),
           -- sem token a conta nao le, e preparo e previa nao saem (#61). E a projecao do balde
           -- AGORA, pela formula da reserva; a reserva ainda exige `ativa`, que vem ao lado.
           'sem_leitura_agora',    b.leitura_projetada < 1,
           'visita',     (select a.obj from acoes a where a.conta = b.conta and a.action = 'visit'),
           'curtida',    (select a.obj from acoes a where a.conta = b.conta and a.action = 'like'),
           'comentario', (select a.obj from acoes a where a.conta = b.conta and a.action = 'comment'))
         order by b.display_name nulls last, b.conta), '[]'::jsonb)
    into v_cotas
    from base b;

  -- ---------------------------------------------------------------- METRICAS
  -- Formulas registradas no #159. So comentario.
  --   taxa_de_resposta          = leads com resposta / leads comentados (leads distintos
  --                               com comentario `done`); pct nulo sem lead comentado.
  --   aproveitamento_da_triagem = posts aprovados na triagem / posts analisados pela IA, por
  --                               publicacao distinta. Todo post com linha de comentario no
  --                               registro passou pela IA: os descartes gratuitos (repost,
  --                               sem texto, mais de 60 dias...) nao gravam linha. Reprovado
  --                               na triagem = descartado com motivo li_engage:triagem* (a do
  --                               v1 ou a de comentario) em alguma linha daquele post. O texto
  --                               reprovado pelo validador ou pelo juiz PASSOU na triagem.
  with c as (
    select g.lead_id, g.post_id, g.status, g.reason, g.comment_text, g.lead_replied_at,
           -- BUG-01 / #180: so a taxa de resposta precisa distinguir a origem, e ela le esta
           -- definicao unica (o `posts`, mais abaixo, NAO a le: ele mede o funil da IA, que
           -- aconteceu tambem na linha herdada).
           -- >>> PELO VALOR, NAO PELA PRESENCA (C1 do review de 2026-10-01): a edge grava
           -- `achado_por='reconcile'` num caso que e o oposto do herdado - o POST saiu e o
           -- reconcile achou o NOSSO comentario -, entao aquela linha CONTA na taxa, dos dois
           -- lados. Valor desconhecido tambem conta.
           (coalesce(g.payload->>'achado_por', '') = 'pre_conferencia') as herdado
      from public.ob_li_engagements g
     where g.campaign_id = p_campaign_id
       and g.action = 'comment'
       and (p_lead_id is null or g.lead_id = p_lead_id)
  ), resp as (
    -- BUG-01: `done` com `payload.achado_por` e comentario que a conta JA tinha feito naquele
    -- post - a pre-conferencia do RF-27 so o encontrou, e nada foi publicado por esta campanha.
    -- Contar esse lead infla o DENOMINADOR da meta principal do PRD (">= 8% dos leads
    -- comentados respondem") e faz a taxa parecer pior do que e. Na piloto: 3 em vez de 2.
    -- O numerador tambem exclui, pelo mesmo motivo: uma resposta AQUELE comentario nao e
    -- resposta a um comentario desta campanha (ver tambem a agenda em ob_li_record_engagement,
    -- que desde 2026-09-25 nem acompanha a linha herdada).
    select count(distinct c.lead_id) filter (where c.status = 'done' and not c.herdado)::int as comentados,
           count(distinct c.lead_id) filter (where c.status = 'done' and not c.herdado
                                               and c.lead_replied_at is not null)::int as responderam
      from c
  ), posts as (
    -- REPROVADO e o positivo (review m2): basta UMA linha de descarte por triagem naquela
    -- publicacao. O negativo (`bool_or(not ...)`) dependia de nao existir outro motivo de descarte
    -- na mesma publicacao: um motivo novo, no preparo ou na maquina, apagaria a reprovacao em
    -- silencio. As duas barreiras contam separadas (review m1): a do v1 (`triagem_curtida`) roda
    -- antes e pode reprovar sem chamada nova de IA, e quem calibra o prompt do COMENTARIO precisa
    -- ver so a dele. Uma publicacao pode aparecer nas duas (passos diferentes, vereditos
    -- diferentes), entao a soma das duas nao e o total.
    select c.post_id,
           bool_or(c.status = 'discarded'
                   and starts_with(coalesce(c.reason, ''), 'li_engage:triagem')) as reprovado,
           bool_or(c.status = 'discarded'
                   and coalesce(c.reason, '') = 'li_engage:triagem_curtida') as reprovado_v1,
           bool_or(c.status = 'discarded'
                   and starts_with(coalesce(c.reason, ''), 'li_engage:triagem_comentario')) as reprovado_comentario,
           bool_or(c.comment_text is not null) as com_texto
      from c
     where c.post_id is not null
     group by c.post_id
  ), tri as (
    select count(*)::int                                        as analisados,
           count(*) filter (where not p.reprovado)::int          as aprovados,
           count(*) filter (where p.reprovado)::int              as reprovados,
           count(*) filter (where p.reprovado_v1)::int           as reprovados_v1,
           count(*) filter (where p.reprovado_comentario)::int   as reprovados_comentario,
           count(*) filter (where p.com_texto)::int              as com_texto
      from posts p
  )
  select jsonb_build_object(
           'taxa_de_resposta', jsonb_build_object(
             'leads_comentados',   r.comentados,
             'leads_com_resposta', r.responderam,
             'pct',                case when r.comentados > 0
                                        then round(100.0 * r.responderam / r.comentados, 1) end),
           'aproveitamento_da_triagem', jsonb_build_object(
             'posts_analisados',      t.analisados,
             'aprovados_na_triagem',  t.aprovados,
             'reprovados_na_triagem', t.reprovados,
             'reprovados_na_triagem_do_v1',          t.reprovados_v1,
             'reprovados_na_triagem_de_comentario',  t.reprovados_comentario,
             'com_texto_aprovado',    t.com_texto,
             'pct',                   case when t.analisados > 0
                                           then round(100.0 * t.aprovados / t.analisados, 1) end))
    into v_metricas
    from resp r cross join tri t;

  -- -------------------------------------------------- RESUMO DE ATIVACAO (RF-42)
  -- Os dados; o texto dos avisos (visita visivel, modo privado, irreversivel) e da skill.
  -- `comentarios_sem_idioma` usa o MESMO criterio do trigger da chave (018): todo passo de
  -- comentario das sequencias da campanha, ativo ou nao. `linkedin_reply_comment` aparece
  -- como nao implementado: o tick sempre o pula (#143).
  with passos as (
    select s.id, s.type, s.sort_order, s.content, q.version,
           (s.is_active and q.is_active) as ativo
      from public.ob_steps s
      join public.ob_sequences q on q.id = s.sequence_id
     where q.campaign_id = p_campaign_id
       and s.type in ('linkedin_visit', 'linkedin_react_post', 'linkedin_comment_post', 'linkedin_reply_comment')
  )
  select jsonb_build_object(
           'campanha_pausada',         v_camp.status = 'paused',
           'chave_ligada',             coalesce(v_camp.li_engagement_steps, false),
           'leads_carregados',         (select count(*)::int from public.ob_enrollments e
                                         where e.campaign_id = p_campaign_id),
           'tem_passo_novo',           count(*) filter (where p.ativo and p.type <> 'linkedin_reply_comment') > 0,
           'passos_de_comentario',     count(*) filter (where p.type = 'linkedin_comment_post')::int,
           'comentarios_sem_idioma',   count(*) filter (where p.type = 'linkedin_comment_post'
                                         and nullif(btrim(coalesce(p.content->>'language', '')), '') is null)::int,
           'passos_nao_implementados', count(*) filter (where p.type = 'linkedin_reply_comment')::int,
           'idiomas_dos_comentarios',  coalesce(jsonb_agg(distinct btrim(p.content->>'language'))
                                         filter (where p.type = 'linkedin_comment_post'
                                           and nullif(btrim(coalesce(p.content->>'language', '')), '') is not null),
                                         '[]'::jsonb),
           'passos', coalesce(jsonb_agg(jsonb_build_object(
                       'step_id',           p.id,
                       'sequencia',         p.version,
                       'ordem',             p.sort_order,
                       'tipo',              p.type,
                       'acao',              case p.type when 'linkedin_visit' then 'visita'
                                                        when 'linkedin_react_post' then 'curtida'
                                                        when 'linkedin_comment_post' then 'comentario'
                                                        else 'responder_comentario' end,
                       'ativo',             p.ativo,
                       'idioma',            case when p.type = 'linkedin_comment_post' then p.content->>'language' end,
                       'orientacao_de_tom', case when p.type = 'linkedin_comment_post' then p.content->>'tone_hint' end,
                       'reacao',            case when p.type = 'linkedin_react_post'
                                                 then coalesce(p.content->>'reaction_type', 'linkedin_like') end)
                     order by p.version, p.sort_order, p.id), '[]'::jsonb))
    into v_resumo
    from passos p;

  return jsonb_build_object(
    'ok',                      true,
    'campaign_id',             p_campaign_id,
    'campanha',                v_camp.name,
    'status_campanha',         v_camp.status,
    'filtro_lead_id',          p_lead_id,
    'gerado_em',               now(),
    'volume',                  v_volume,
    'comentarios_publicados',  v_publicados,
    'pode_ter_sido_publicado', v_incertos,
    'pulados_por_motivo',      v_pulados,
    'descartes_por_familia',   v_descartes,
    'falhas_por_motivo',       v_falhas,
    'respostas',               v_respostas,
    'cotas',                   v_cotas,
    'metricas',                v_metricas,
    'resumo_ativacao',         v_resumo);
end;
$fn$;

comment on function public.ob_li_engagement_status(uuid, uuid) is
'Status dos passos visitar/curtir/comentar de uma campanha (tarefa 7.0; RF-35, RF-41, RF-42, RF-43). So leitura. Devolve volume por tipo de passo (registro + eventos step_skipped), comentarios_publicados (a LISTA DE REMOCAO MANUAL do RF-41: todo comentario done, sem limite, com post, texto exato, conta que COMENTOU tirada do registro, data e ORIGEM - campanha | ja_estava_no_ar, #180), pode_ter_sido_publicado (comentario uncertain, in_flight ou devolvido a fila depois de reivindicado, com ultimo_adiamento), pulados_por_motivo, descartes_por_familia, falhas_por_motivo, respostas aos comentarios (so ids e horarios), cotas por conta e tipo no dia DA conta (usado = o numero que a reserva compara com o teto; a cota e global entre campanhas), metricas (taxa_de_resposta = leads com resposta / leads comentados, contando SO o que esta campanha publicou - a linha com payload.achado_por = ''pre_conferencia'' (a HERDADA: a conta ja tinha o comentario no post) fica fora dos dois lados, #180/BUG-01; ja payload.achado_por = ''reconcile'' CONTA, porque ali o POST saiu e o reconcile achou o NOSSO comentario (C1 do review de 01/10); aproveitamento_da_triagem = posts aprovados na triagem / posts analisados pela IA, por publicacao, e este INCLUI a linha herdada, porque a IA de fato analisou, aprovou e escreveu) e resumo_ativacao (passos novos, idioma de cada comentario, chave, leads carregados). p_lead_id filtra tudo menos cotas e resumo_ativacao. Chaves e formulas: contratos #158-#161 do README de engajamento/. Campanha sem passo novo devolve zeros; campanha inexistente levanta 22023.';

revoke all on function public.ob_li_engagement_status(uuid, uuid) from public, anon, authenticated;
grant execute on function public.ob_li_engagement_status(uuid, uuid) to service_role;

-- -----------------------------------------------------------------------------
-- 2) Prova, depois dos grants (molde do #132): atributos, grants e corpo.
-- -----------------------------------------------------------------------------
do $proof$
declare
  v_bad text;
  v_md5 text;
begin
  select case
           when p.oid is null then 'nao existe'
           when not p.prosecdef then 'nao e security definer'
           when p.provolatile <> 's' then 'volatilidade ' || p.provolatile::text
           when p.proconfig is distinct from array['search_path=public, pg_temp'] then
             'search_path ' || coalesce(array_to_string(p.proconfig, ','), '(nulo)')
           when pg_get_function_result(p.oid) <> 'jsonb' then 'retorno ' || pg_get_function_result(p.oid)
           when has_function_privilege('anon', p.oid, 'execute') then 'anon executa'
           when has_function_privilege('authenticated', p.oid, 'execute') then 'authenticated executa'
           when not has_function_privilege('service_role', p.oid, 'execute') then 'service_role nao executa'
         end,
         md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')))
    into v_bad, v_md5
    from (select to_regprocedure('public.ob_li_engagement_status(uuid, uuid)') as oid) r
    left join pg_proc p on p.oid = r.oid;
  if v_bad is not null then
    raise exception '038: prova falhou: %', v_bad;
  end if;
  if v_md5 is distinct from 'f41faa2fa7401729840124c6fbe11dde' then
    raise exception '038: prova falhou: a funcao aplicada nao e a deste arquivo (md5 normalizado %)', v_md5;
  end if;
end
$proof$;
