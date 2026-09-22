-- =============================================================================
-- 028_ob_campaign_health_engajamento.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 5.0
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- Spec:    techspec.md, "Visao dos componentes" (Modificados: ob_campaign_health)
--
-- ob_campaign_health.last_dispatch_at passa a contar os tres eventos de passo novo
-- CONCLUIDO: li_profile_visited, li_post_liked e li_post_commented. Sem isso,
-- campaign_stale (> 26 h sem envio) e campaign_starved (fila vencida e 0 envio ha 3 h)
-- acusariam como parada uma cadencia que so visita, curte e comenta.
--
-- O QUE NAO ENTRA, de proposito: li_comment_uncertain, li_engage_failed e
-- li_engage_deferred. Nenhum deles e ato concluido - contar um adiamento como envio
-- esconderia justamente a campanha parada por conta caida.
--
-- MUDA SO A LISTA do FILTER de last_dispatch_at. Colunas, ordem, tipos, dono e grants
-- ficam iguais, e para as campanhas de hoje (nenhuma tem os eventos novos em 2026-09-16)
-- o resultado e o mesmo linha a linha - a suite 028 compara com a definicao antiga
-- congelada, num statement so.
--
-- Supera a definicao da view em ../fase2/ob_metrics_health_views.sql (secao 2).
-- Guarda e prova no molde do #132: recusa aplicar sobre definicao viva que nao seja a de
-- 2026-09-16 (md5 5358ad6b... do pg_get_viewdef) nem a desta migration, e prova no fim
-- que trocar a lista nova pela antiga devolve a definicao de antes.
-- =============================================================================
do $guard$
declare
  v_md5  text;
  v_cols text;
begin
  select md5(pg_get_viewdef('public.ob_campaign_health'::regclass, true)) into v_md5;
  if v_md5 not in ('5358ad6baa0ceaf3626c06baf25c008e', '1baf6c76fda96c59f4c718f5174c16bf') then
    raise exception '028: definicao viva de ob_campaign_health divergente (md5 %) - ABORTADO', v_md5;
  end if;
  select string_agg(a.attname || ':' || format_type(a.atttypid, a.atttypmod), ',' order by a.attnum) into v_cols
    from pg_attribute a where a.attrelid = 'public.ob_campaign_health'::regclass and a.attnum > 0 and not a.attisdropped;
  if v_cols <> 'campaign_id:uuid,campaign_name:text,campaign_status:text,live:bigint,due_now:bigint,overdue_15m:bigint,waiting:bigint,error:bigint,paused_sender:bigint,expired:bigint,next_run_soonest:timestamp with time zone,last_activity_at:timestamp with time zone,last_dispatch_at:timestamp with time zone,flow_flag:text' then
    raise exception '028: colunas de ob_campaign_health divergentes (%) - ABORTADO', v_cols;
  end if;
end
$guard$;

create or replace view public.ob_campaign_health as
SELECT
  c.id AS campaign_id, c.name AS campaign_name, c.status AS campaign_status,
  h.live, h.due_now, h.overdue_15m, h.waiting, h.error, h.paused_sender, h.expired,
  h.next_run_soonest, act.last_activity_at, act.last_dispatch_at,
  CASE WHEN c.status <> 'active'                                THEN c.status
       WHEN h.live = 0                                          THEN 'idle'
       WHEN act.last_dispatch_at IS NULL                        THEN 'never_dispatched'
       WHEN act.last_dispatch_at < now() - interval '26 hours'  THEN 'stale_gt_26h'
       WHEN h.overdue_15m > 0                                   THEN 'backlog'
       ELSE 'ok' END AS flow_flag
FROM public.ob_campaigns c
LEFT JOIN LATERAL (
  SELECT
    count(*) FILTER (WHERE status IN ('active','waiting'))                                  live,
    count(*) FILTER (WHERE status IN ('active','waiting') AND next_run_at <= now())          due_now,
    count(*) FILTER (WHERE status IN ('active','waiting') AND next_run_at <= now()-interval '15 minutes') overdue_15m,
    count(*) FILTER (WHERE status='waiting')                                                 waiting,
    count(*) FILTER (WHERE status='error')                                                   error,
    count(*) FILTER (WHERE status='paused_sender')                                           paused_sender,
    count(*) FILTER (WHERE status='expired')                                                 expired,
    min(next_run_at) FILTER (WHERE status IN ('active','waiting'))                           next_run_soonest
  FROM public.ob_enrollments e WHERE e.campaign_id=c.id
) h ON true
LEFT JOIN LATERAL (
  SELECT max(created_at) last_activity_at,
         -- envio REAL: convite, mensagem, e-mail e, desde a tarefa 5.0 de
         -- prd-comentarios-linkedin, os tres passos de engajamento CONCLUIDOS
         max(created_at) FILTER (WHERE event_type IN ('li_invite_sent','li_message_sent','email_sent',
                                                      'li_profile_visited','li_post_liked','li_post_commented')) last_dispatch_at
  FROM public.ob_activities a WHERE a.campaign_id=c.id
) act ON true;

comment on view public.ob_campaign_health is
  'Saude de campanha: fila viva, vencida, erros, parkeados e ultimo envio REAL. last_dispatch_at = ultimo li_invite_sent, li_message_sent, email_sent ou passo de engajamento concluido (li_profile_visited, li_post_liked, li_post_commented; tarefa 5.0 de prd-comentarios-linkedin) - nunca o dispatched do ob_tick, que conta lookup. Lida pelo detector ob_engine_alerts (campaign_stale, campaign_starved). Adiamento, incerto e falha nao contam como envio.';

revoke all on public.ob_campaign_health from anon, authenticated, public;
grant select on public.ob_campaign_health to service_role;

do $proof$
declare
  v_def  text := pg_get_viewdef('public.ob_campaign_health'::regclass, true);
  c_new_list constant text := $l$ARRAY['li_invite_sent'::text, 'li_message_sent'::text, 'email_sent'::text, 'li_profile_visited'::text, 'li_post_liked'::text, 'li_post_commented'::text]$l$;
  c_old_list constant text := $l$ARRAY['li_invite_sent'::text, 'li_message_sent'::text, 'email_sent'::text]$l$;
  v_acl  text;
begin
  if md5(v_def) <> '1baf6c76fda96c59f4c718f5174c16bf' then
    raise exception '028: prova falhou: md5 da definicao nova % inesperado', md5(v_def);
  end if;
  if md5(replace(v_def, c_new_list, c_old_list)) <> '5358ad6baa0ceaf3626c06baf25c008e' then
    raise exception '028: prova falhou: fora da lista a definicao mudou (md5 revertido %)',
      md5(replace(v_def, c_new_list, c_old_list));
  end if;
  select c.relacl::text into v_acl from pg_class c where c.oid = 'public.ob_campaign_health'::regclass;
  if v_acl is distinct from '{postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres}' then
    raise exception '028: prova falhou: grants %', v_acl;
  end if;
end
$proof$;
