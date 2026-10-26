-- =============================================================================
-- 054_ob_cx_site_retomar.sql
-- Catalogo de ofertas e leitura do site das empresas  |  Tarefa 8.0 (prd-site-empresa-e-ofertas) - religar a leitura do site
--
-- O disjuntor da ob-cx-site (CX-110) para a leitura do site de uma rodada quando o erro nao depende da pagina - credito
-- ou teto do crawl4ai (402), a conta do crawl4ai (401/403 sem codigo), a chave, o credito, os parametros, a politica de
-- dados ou o modelo do OpenRouter. O apply grava `site_credito_esgotado` / `site_configuracao` e a rodada fica parada ate
-- um `site_retomado` (ob_cx_site_rodada_ativa, 041) - e a triagem recusa enquanto isso (CX-131). Ate aqui NINGUEM escrevia
-- o `site_retomado`: na integracao da 5.0 ele foi gravado por INSERT a mao (evento 1962, 22/10). Esta RPC e o caminho
-- sancionado, que a skill chama depois de perguntar a dona da rede se a causa foi resolvida (receitas §5).
--
-- ob_cx_site_retomar(p_round_id, p_actor, p_dry_run DEFAULT true):
--   * so religa a parada POR CONFIGURACAO: rodada em `enriquecendo`, com o "sim" (o ultimo evento de autorizacao e
--     `enriquecimento_autorizado`) e nao ativa (o ultimo site_credito_esgotado/site_configuracao depois do "sim"/da ultima
--     retomada). Diz qual servico parou (`leitura_do_site` = crawl4ai, `ia` = OpenRouter) e a causa (`credito`, `conta`,
--     `configuracao_da_ia`) pelo motivo que o apply gravou - a skill traduz;
--   * a parada PELO TETO (ob_cx_site_pendencia.parou_por = site_teto_insuficiente) NAO se religa aqui: o saldo nao muda, e
--     o `site_retomado` apagaria o aviso de teto (ob_cx_site_teto_avisado) - a claim avisaria de novo e nada andaria. Recusa
--     `parada_pelo_teto` com as duas saidas (cancelar o resto do site ou rodada nova com teto maior, CX-138);
--   * leitura andando = `nada_a_retomar` (nao e erro; a 2a chamada de uma retomada cai aqui);
--   * gravando: UM evento `site_retomado`, so com codigos e contadores (nunca nome de empresa nem de pessoa); depois a
--     skill chama `select public.ob_cx_site_kick()` - sem ele, a fila espera o cron de hora em hora (CX-134).
--   * NAO confere se o credito voltou (o banco nao ve a conta do provedor): se a causa continuar, a 1a empresa do poll
--     seguinte para de novo pelo disjuntor, pagando no maximo a leitura dela (o "religar e conferir" da 5.0).
-- Trava a linha da rodada com FOR NO KEY UPDATE (duas retomadas juntas: a 2a ve a rodada ativa e devolve nada_a_retomar);
-- nao conflita com o FOR KEY SHARE da FK dos eventos que o apply e a claim gravam, e nao trava job nenhum (sem ciclo
-- com a ordem job -> rodada do apply e do ob_cx_site_cancel).
-- Funcao NOVA: nenhuma funcao viva muda, nenhum objeto removido.
-- =============================================================================

create or replace function public.ob_cx_site_retomar(
  p_round_id uuid,
  p_actor    text    default 'ob_cx_site_retomar',
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_actor  text := btrim(coalesce(p_actor, ''));
  v_round  public.ob_cx_rounds%rowtype;
  v_pend   jsonb;
  v_ev     public.ob_cx_events%rowtype;
  v_mot    text;
  v_serv   text;
  v_causa  text;
  v_base   jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if not p_dry_run and v_actor in ('', 'ob_cx_site_retomar') then
    raise exception 'autor_obrigatorio: para religar a leitura do site, diga quem disse "sim" (p_actor)' using errcode = '22023';
  end if;
  if char_length(v_actor) > 120 then
    raise exception 'autor_obrigatorio: o autor tem ate 120 caracteres' using errcode = '22023';
  end if;

  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for no key update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', coalesce(p_round_id::text, 'NULL') using errcode = '22023';
  end if;
  if v_round.phase <> 'enriquecendo' then
    raise exception 'fase_invalida: a leitura do site so e religada com a rodada em enriquecendo (esta em %)', v_round.phase
      using errcode = '22023';
  end if;

  v_pend := public.ob_cx_site_pendencia(p_round_id);
  if not coalesce((v_pend ->> 'autorizada')::boolean, false) then
    raise exception 'leitura_nao_autorizada: a leitura do site desta rodada nao esta autorizada (sem o "sim" da etapa 5, ou cancelada) - religar nao autoriza: o "sim" e o start da etapa 5'
      using errcode = '22023';
  end if;

  v_base := jsonb_build_object('dry_run', p_dry_run, 'round_id', p_round_id, 'fase', v_round.phase);

  if coalesce((v_pend ->> 'ativa')::boolean, false) then
    if coalesce((v_pend ->> 'sem_saldo')::int, 0) > 0 then
      raise exception 'parada_pelo_teto: a leitura do site parou porque o teto da rodada acabou (% leitura(s) sem saldo) - religar nao resolve: cancelar o resto da leitura do site (ob_cx_site_cancel) ou criar uma rodada nova com teto maior',
        (v_pend ->> 'sem_saldo')::int using errcode = '22023';
    end if;
    return v_base || jsonb_build_object('acao', 'nada_a_retomar', 'ativa', true,
                                        'pendentes', (v_pend ->> 'pendentes')::int);
  end if;

  -- em leitura e nao ativa = parada por configuracao: o ultimo evento de parada depois do "sim"/da ultima retomada
  select e.* into v_ev
    from public.ob_cx_events e
   where e.round_id = p_round_id and e.event_type in ('site_credito_esgotado', 'site_configuracao')
   order by e.id desc
   limit 1;
  v_mot := v_ev.data ->> 'motivo';
  v_serv := case when v_mot ~ '^(no_credit|plan_cap|spend_cap)$' or v_mot ~ '^crawl4ai_' then 'leitura_do_site'
                 when v_mot ~ '^openrouter_' then 'ia' end;
  v_causa := case when v_mot ~ '^(no_credit|plan_cap|spend_cap)$' or v_mot = 'openrouter_sem_credito' then 'credito'
                  when v_mot in ('crawl4ai_chave_recusada', 'crawl4ai_403', 'openrouter_chave_recusada') then 'conta'
                  when v_mot ~ '^openrouter_' then 'configuracao_da_ia' end;

  if not p_dry_run then
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'site_retomado', v_actor,
            jsonb_build_object('parou_por', v_ev.event_type, 'motivo', v_mot, 'evento_da_parada', v_ev.id,
                               'pendentes', (v_pend ->> 'pendentes')::int));
  end if;

  return v_base || jsonb_build_object(
    'acao', case when p_dry_run then 'simulada' else 'retomada' end,
    'parou_por', v_ev.event_type,
    'parada_em', v_ev.created_at,
    'motivo', v_mot,
    'servico', v_serv,
    'causa', v_causa,
    'pendentes', (v_pend ->> 'pendentes')::int,
    'ativa', case when p_dry_run then false else public.ob_cx_site_rodada_ativa(p_round_id) end,
    'proximo', case when p_dry_run then 'gravar com p_dry_run => false depois do "sim"'
                    else 'chamar select public.ob_cx_site_kick() para a fila andar agora (senao, o cron de hora em hora)' end);
end;
$$;

comment on function public.ob_cx_site_retomar(uuid, text, boolean) is
  'Religa a leitura do site de UMA rodada parada pelo disjuntor (site_credito_esgotado/site_configuracao, CX-110): grava '
  'site_retomado com o autor do "sim" (nunca o padrao). Diz o servico (leitura_do_site/ia) e a causa (credito/conta/'
  'configuracao_da_ia) pelo motivo da parada. A parada pelo teto recusa (parada_pelo_teto: cancelar o resto ou rodada nova); '
  'leitura andando = nada_a_retomar. Nao confere o provedor. Depois de gravar: ob_cx_site_kick(). dry_run DEFAULT true. 054.';

revoke all on function public.ob_cx_site_retomar(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_site_retomar(uuid, text, boolean) to service_role;
