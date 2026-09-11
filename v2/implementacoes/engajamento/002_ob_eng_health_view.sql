-- =============================================================================
-- View ob_eng_health - saude por rotina de engajamento  |  Tarefa 2.0
-- (v2 - inclui os achados M6 e "coverage" do review)
--
-- Alimenta o ob_eng_status (tarefa 7.0) e os 4 blocos do RF-14:
--   1) progresso e tempo restante  -> elapsed_pct, days_left
--   2) volume por tipo             -> reactions_*, leads_reached, targets_*
--   3) detalhe por lead            -> NAO sai daqui: sai direto do ledger
--                                     ob_eng_actions (1 linha por post/lead)
--   4) erros e saude da conta      -> failure_pct, leads_no_post, accounts_usage
--
-- security_invoker=true: respeita a RLS de quem consulta, e assim nao entra no
-- alerta security_definer_view. E a convencao da casa (ob_campaign_overview,
-- ob_reply_mailboxes_health). ATENCAO: li_senders e li_market_config estao com
-- RLS ligada e ZERO policy, entao fora do service_role o cap/uso vem null e o
-- business_tz cai no fallback de Nova York - por isso o ob_eng_status da 7.0
-- tem de ser SECURITY DEFINER, no molde do ob_li_budget.
-- =============================================================================

drop view if exists public.ob_eng_health;

create view public.ob_eng_health
with (security_invoker = true) as
select
  r.id                                          as routine_id,
  r.name,
  r.status,
  r.market,
  r.reaction_type,
  r.screen_enabled,
  r.starts_at,
  r.ends_at,
  coalesce(mc.business_tz, 'America/New_York')  as business_tz,

  -- Bloco 1 (RF-14): progresso e tempo restante
  case when r.ends_at is null then null
       else greatest(0, ceil(extract(epoch from (r.ends_at - now())) / 86400.0)::int)
  end                                           as days_left,
  case when r.starts_at is null or r.ends_at is null or r.ends_at <= r.starts_at then null
       else least(100, greatest(0, round(
              100.0 * extract(epoch from (least(now(), r.ends_at) - r.starts_at))
                    / nullif(extract(epoch from (r.ends_at - r.starts_at)), 0), 1)))
  end                                           as elapsed_pct,

  -- Bloco 2 (RF-14): volume por tipo
  coalesce(t.targets_total, 0)                  as targets_total,
  coalesce(t.targets_active, 0)                 as targets_active,
  coalesce(t.targets_stopped, 0)                as targets_stopped,
  coalesce(t.targets_exhausted, 0)              as targets_exhausted,
  coalesce(t.targets_no_profile, 0)             as targets_no_profile,
  coalesce(t.targets_skipped, 0)                as targets_skipped,
  coalesce(a.reactions_done, 0)                 as reactions_done,
  coalesce(a.reactions_undone, 0)               as reactions_undone,
  coalesce(a.reactions_failed, 0)               as reactions_failed,
  coalesce(a.posts_screened_out, 0)             as posts_screened_out,
  coalesce(a.leads_reached, 0)                  as leads_reached,
  coalesce(today.reactions_today, 0)            as reactions_today,
  a.first_reacted_at,
  a.last_reacted_at,

  -- cobertura sobre TODOS os alvos carregados (denominador honesto).
  -- Reacao desfeita sai da conta - o lead deixou de estar engajado.
  round(100.0 * coalesce(a.leads_reached, 0) / nullif(t.targets_total, 0), 1)
                                                as coverage_pct,
  -- cobertura sobre os ALCANCAVEIS: e esta que responde a meta de >=90% do PRD,
  -- porque lead sem perfil / pulado por supressao nunca podera ser engajado.
  round(100.0 * coalesce(a.leads_reached, 0)
        / nullif(coalesce(t.targets_total,0) - coalesce(t.targets_no_profile,0)
                                             - coalesce(t.targets_skipped,0), 0), 1)
                                                as coverage_reachable_pct,
  -- ritmo medio desde o inicio
  case when r.starts_at is null then null
       else round((coalesce(a.reactions_done, 0) + coalesce(a.reactions_undone, 0))::numeric
                  / greatest(1, ceil(extract(epoch from
                      (least(now(), coalesce(r.ends_at, now())) - r.starts_at)) / 86400.0)), 2)
  end                                           as reactions_per_day,
  -- Bloco 4 (RF-14): % de falha. Denominador = tentativas reais de reagir;
  -- "sem post" e "triado pela IA" nao contam (PRD: meta < 5% excluindo os
  -- casos legitimos de sem-post).
  -- CUIDADO (tarefa 8.0): UNIQUE(target_id, post_id) obriga o retry a ser UPDATE,
  -- entao um 'failed' que depois vira 'reacted' some daqui. O alerta eng_error
  -- por TAXA em 2h nao pode ler esta coluna - use ob_activities.
  round(100.0 * coalesce(a.reactions_failed, 0)
        / nullif(coalesce(a.reactions_done, 0) + coalesce(a.reactions_undone, 0)
               + coalesce(a.reactions_failed, 0), 0), 1)
                                                as failure_pct,
  coalesce(t.leads_no_post, 0)                  as leads_no_post,

  -- Bloco 4 (RF-14): uso do teto por conta da rotina.
  -- accounts_total inclui conta removida (is_active=false), porque a linha nunca
  -- e apagada: a skill (RF-16) deve mostrar accounts_active.
  coalesce(acc.accounts_total, 0)               as accounts_total,
  coalesce(acc.accounts_active, 0)              as accounts_active,
  coalesce(acc.accounts_usage, '[]'::jsonb)     as accounts_usage

from public.ob_eng_routines r
left join public.li_market_config mc on mc.market = r.market

left join lateral (
  select
    count(*)::int                                            as targets_total,
    count(*) filter (where x.status = 'active')::int         as targets_active,
    count(*) filter (where x.status = 'stopped')::int        as targets_stopped,
    count(*) filter (where x.status = 'exhausted')::int      as targets_exhausted,
    count(*) filter (where x.status = 'no_profile')::int     as targets_no_profile,
    count(*) filter (where x.status = 'skipped')::int        as targets_skipped,
    -- sentinela do contrato em ob_eng_targets.error_reason (RF-15), com CHECK
    count(*) filter (where x.error_reason = 'no_posts')::int as leads_no_post
  from public.ob_eng_targets x
  where x.routine_id = r.id
) t on true

left join lateral (
  select
    count(*) filter (where x.status = 'reacted')::int      as reactions_done,
    count(*) filter (where x.status = 'undone')::int       as reactions_undone,
    count(*) filter (where x.status = 'failed')::int       as reactions_failed,
    count(*) filter (where x.status = 'screened_out')::int as posts_screened_out,
    count(distinct x.target_id) filter (where x.status = 'reacted')::int as leads_reached,
    min(x.reacted_at)                                      as first_reacted_at,
    max(x.reacted_at)                                      as last_reacted_at
  from public.ob_eng_actions x
  where x.routine_id = r.id
) a on true

left join lateral (
  select count(*)::int as reactions_today
  from public.ob_eng_actions x
  where x.routine_id = r.id
    and x.status in ('reacted','undone')
    and x.reacted_at is not null
    and (x.reacted_at at time zone coalesce(mc.business_tz, 'America/New_York'))::date
      = (now()        at time zone coalesce(mc.business_tz, 'America/New_York'))::date
) today on true

left join lateral (
  select
    count(*)::int                             as accounts_total,
    count(*) filter (where ea.is_active)::int as accounts_active,
    jsonb_agg(jsonb_build_object(
      'account',         ea.unipile_account_id,
      'display_name',    s.display_name,
      'market',          s.market,
      'in_routine',      ea.is_active,
      'sender_active',   s.active,
      'daily_react_cap', s.daily_react_cap,
      'used_today',      coalesce(u.used_today, 0),
      -- greatest() ignora NULL e devolveria 0 (=="teto estourado"), o que seria
      -- uma mentira quando o sender nao esta visivel: NULL explicito.
      'left_today',      case when s.daily_react_cap is null then null
                              else greatest(s.daily_react_cap - coalesce(u.used_today, 0), 0) end
    ) order by s.display_name nulls last, ea.unipile_account_id) as accounts_usage
  from public.ob_eng_accounts ea
  -- LEFT (nao INNER): se quem consulta nao enxerga li_senders, a rotina ainda
  -- reporta quantas contas tem; so o cap/uso vem null. Com INNER a view diria
  -- "esta rotina nao tem conta nenhuma", que e uma afirmacao de negocio falsa.
  left join public.li_senders s on s.unipile_account_id = ea.unipile_account_id
  left join public.li_market_config smc on smc.market = lower(s.market)
  left join lateral (
    -- o teto de reacoes e POR CONTA e GLOBAL: conta o dia inteiro da conta, em
    -- TODAS as rotinas, no fuso do mercado dela (mesmo criterio do ob_li_budget).
    select count(*)::int as used_today
    from public.ob_eng_actions y
    where y.unipile_account_id = ea.unipile_account_id
      and y.status in ('reacted','undone')
      and y.reacted_at is not null
      and (y.reacted_at at time zone coalesce(smc.business_tz, 'America/New_York'))::date
        = (now()        at time zone coalesce(smc.business_tz, 'America/New_York'))::date
  ) u on true
  where ea.routine_id = r.id
) acc on true;

comment on view public.ob_eng_health is
  'Saude por rotina de engajamento (RF-14): progresso/tempo restante, volume por tipo, cobertura, % de falha, leads sem post e uso do teto diario por conta (accounts_usage, jsonb). Fonte do ob_eng_status. O detalhe POR LEAD do RF-14 nao sai daqui - sai do ledger ob_eng_actions. accounts_usage conta o uso GLOBAL da conta no dia (o teto e por conta, nao por rotina). ATENCAO (security_invoker): li_senders e li_market_config estao com RLS e sem policy, entao fora do service_role os campos daily_react_cap/used_today/left_today vem null e business_tz cai no fallback de Nova York - o ob_eng_status (tarefa 7.0) tem de ser SECURITY DEFINER, no molde do ob_li_budget.';

revoke all on public.ob_eng_health from anon;
grant select on public.ob_eng_health to authenticated;
