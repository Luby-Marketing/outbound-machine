-- =============================================================================
-- 022_ob_cx_score_saida_cortada.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 5.0 (prd-campanha-conexoes)
--
-- DELTA sobre a 018 (os corpos novos de ob_cx_score_claim e ob_cx_score_apply; a 018 no repositorio ja traz o
-- estado atual). Pego pela INTEGRACAO REAL de 15/10 na rodada de teste d8c9f666: o Haiku 5.5 gastou os 400 tokens
-- de saida raciocinando e devolveu conteudo vazio nas 15 chamadas - e as 3 tentativas de cada pessoa foram
-- queimadas por um erro de CONFIGURACAO. Agora a resposta paga com o motivo 'saida_cortada' (conteudo vazio e
-- limite de saida esgotado - quem decide e a edge ob-cx-ai v4) e registrada em ob_cx_ai_calls, mas NAO conta
-- como tentativa da pessoa, nem no apply (quem sai como nota_sem_lastro) nem na claim (o que a edge ve).
-- =============================================================================

create or replace function public.ob_cx_score_claim(
  p_round_id uuid,
  p_limit    integer default 10,
  p_actor    text    default 'ob-cx-ai',
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  c_lease constant interval := interval '5 minutes';
  v_round public.ob_cx_rounds%rowtype;
  v_actor text := btrim(coalesce(p_actor, ''));
  v_claim uuid;
  v_itens jsonb := '[]'::jsonb;
  v_a_pontuar int;
  v_em_voo int;
  v_hist jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem pontua' using errcode = '22023';
  end if;
  if p_limit is null or p_limit not between 1 and 100 then
    raise exception 'limite_invalido: o lote e de 1 a 100 itens (veio %)', coalesce(p_limit::text, 'NULL') using errcode = '22023';
  end if;

  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase not in ('triada','pontuada') then
    raise exception 'fase_invalida: a pontuacao roda com a rodada triada (esta em %)', v_round.phase using errcode = '22023';
  end if;

  select count(*), count(*) filter (where it.ai_claim_id is not null and it.ai_claimed_at > now() - c_lease)
    into v_a_pontuar, v_em_voo
    from public.ob_cx_round_items it
   where it.round_id = p_round_id and it.status = 'listado';

  -- Historico de custo (todas as rodadas, ultimas 200 chamadas pagas): a projecao do dry_run.
  select jsonb_build_object('chamadas', count(*), 'custo_medio_usd', round(avg(h.custo), 8))
    into v_hist
    from (select coalesce(a.cost_usd_exato, a.cost_usd) as custo
            from public.ob_cx_ai_calls a
           where a.purpose = 'score' and a.resultado is not null
           order by a.created_at desc limit 200) h;

  if not p_dry_run and v_round.phase = 'triada' then
    v_claim := gen_random_uuid();
    with alvo as (
      select it.id
        from public.ob_cx_round_items it
       where it.round_id = p_round_id and it.status = 'listado'
         and (it.ai_claim_id is null or it.ai_claimed_at <= now() - c_lease)
       order by it.id
       limit p_limit
       for update skip locked
    ), marcado as (
      update public.ob_cx_round_items it
         set ai_claim_id = v_claim, ai_claimed_at = now()
        from alvo
       where it.id = alvo.id
      returning it.id, it.public_identifier
    )
    select coalesce(jsonb_agg(jsonb_build_object(
             'item_id',    m.id,
             'pessoa',     public.ob_cx_pessoa(v_round.unipile_account_id, m.public_identifier),
             'tentativas', (select count(*) from public.ob_cx_ai_calls a
                             where a.item_id = m.id and a.purpose = 'score'
                               and a.resultado in ('reprovado','sem_saida_util')
                               and a.motivo is distinct from 'saida_cortada'))
             order by m.id), '[]'::jsonb)
      into v_itens
      from marcado m;
  end if;

  return jsonb_build_object(
    'dry_run',        p_dry_run,
    'round_id',       p_round_id,
    'fase',           v_round.phase,
    'claim_id',       v_claim,
    'itens',          v_itens,
    'a_pontuar',      v_a_pontuar,
    'em_voo',         v_em_voo,
    'disponiveis',    v_a_pontuar - v_em_voo,
    'tentativas_max', 3,
    'corte',          v_round.cut_score,
    'oferta',         v_round.offer_snapshot,
    'historico',      v_hist);
end;
$$;

create or replace function public.ob_cx_score_apply(
  p_round_id uuid,
  p_claim_id uuid,
  p_results  jsonb,
  p_actor    text    default 'ob-cx-ai',
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  c_max constant int := 3;
  v_round public.ob_cx_rounds%rowtype;
  v_actor text := btrim(coalesce(p_actor, ''));
  r record;
  v_item public.ob_cx_round_items%rowtype;
  v_valido boolean;
  v_cobrado numeric;
  v_gasto numeric := 0;
  v_tent int;
  v_pont int := 0; v_repr int := 0; v_ssu int := 0; v_lib int := 0; v_esg int := 0; v_perd int := 0; v_pagas int := 0;
  v_motivos jsonb := '{}'::jsonb;
  v_restantes int;
  v_em_voo int;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem pontua' using errcode = '22023';
  end if;
  if p_claim_id is null then
    raise exception 'claim_obrigatorio: diga o claim_id do lote' using errcode = '22023';
  end if;
  if p_results is null or jsonb_typeof(p_results) <> 'array' or jsonb_array_length(p_results) > 100 then
    raise exception 'resultados_invalidos: uma lista de ate 100 resultados' using errcode = '22023';
  end if;

  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase <> 'triada' then
    raise exception 'fase_invalida: so se grava nota com a rodada triada (esta em %)', v_round.phase using errcode = '22023';
  end if;

  -- Na ordem do item (a mesma da claim): duas aplicacoes nunca se travam em ordem cruzada.
  for r in
    select x.*
      from jsonb_to_recordset(p_results) as x(item_id uuid, resultado text, motivo text, nota int, justificativa text,
                                              model text, tokens_in int, tokens_out int, cost_usd numeric,
                                              custo_estimado boolean)
     order by x.item_id
  loop
    -- Contrato edge x banco: resultado fora do contrato e erro da EDGE, nao do item.
    if r.item_id is null or r.resultado is null
       or r.resultado not in ('ok','reprovado','sem_saida_util','liberado') then
      raise exception 'resultados_invalidos: item_id e resultado (ok/reprovado/sem_saida_util/liberado) sao obrigatorios'
        using errcode = '22023';
    end if;
    if r.resultado <> 'liberado' then
      if char_length(btrim(coalesce(r.model, ''))) not between 1 and 100 then
        raise exception 'resultados_invalidos: chamada paga sem modelo' using errcode = '22023';
      end if;
      if r.cost_usd is null or r.cost_usd < 0 then
        raise exception 'custo_invalido: o custo real da chamada e obrigatorio e >= 0 (custo desconhecido nao e zero)'
          using errcode = '22023';
      end if;
    end if;
    if r.resultado = 'ok' and (r.nota is null or r.nota not between 0 and 100
        or char_length(btrim(coalesce(r.justificativa, ''))) not between 1 and 300
        or r.justificativa ~ '[\r\n]') then
      raise exception 'resultados_invalidos: resultado ok exige nota 0-100 e justificativa de 1 a 300 caracteres numa linha'
        using errcode = '22023';
    end if;
    if r.resultado in ('reprovado','sem_saida_util') and coalesce(r.motivo, '') !~ '^[a-z0-9_]{1,60}$' then
      raise exception 'resultados_invalidos: reprovacao sem motivo nomeado' using errcode = '22023';
    end if;

    if p_dry_run then
      select * into v_item from public.ob_cx_round_items where id = r.item_id and round_id = p_round_id;
    else
      select * into v_item from public.ob_cx_round_items where id = r.item_id and round_id = p_round_id for update;
    end if;
    if not found then
      raise exception 'item_desconhecido: % nao e item desta rodada', r.item_id using errcode = '22023';
    end if;
    -- A reserva ainda e deste lote? Se expirou e outro lote pegou o item, o resultado nao vale -
    -- mas a chamada paga e registrada do mesmo jeito.
    v_valido := v_item.status = 'listado' and v_item.ai_claim_id = p_claim_id;

    if r.resultado <> 'liberado' then
      v_cobrado := ceil(r.cost_usd * 10000) / 10000;
      v_gasto := v_gasto + v_cobrado;
      v_pagas := v_pagas + 1;
      if not p_dry_run then
        insert into public.ob_cx_ai_calls (round_id, purpose, model, tokens_in, tokens_out, cost_usd, cost_usd_exato,
                                           actor, item_id, resultado, motivo, custo_estimado)
        values (p_round_id, 'score', btrim(r.model), r.tokens_in, r.tokens_out, v_cobrado, r.cost_usd,
                v_actor, r.item_id, r.resultado, r.motivo, coalesce(r.custo_estimado, false));
      end if;
    end if;
    if r.resultado in ('reprovado','sem_saida_util') then
      v_motivos := jsonb_set(v_motivos, array[r.motivo], to_jsonb(coalesce((v_motivos->>r.motivo)::int, 0) + 1));
    end if;

    if not v_valido then
      v_perd := v_perd + 1;
      continue;
    end if;

    if r.resultado = 'ok' then
      v_pont := v_pont + 1;
      if not p_dry_run then
        update public.ob_cx_round_items
           set status = 'pontuado', score = r.nota, justificativa = btrim(r.justificativa),
               ai_claim_id = null, ai_claimed_at = null
         where id = r.item_id;
      end if;
    elsif r.resultado = 'liberado' then
      v_lib := v_lib + 1;
      if not p_dry_run then
        update public.ob_cx_round_items set ai_claim_id = null, ai_claimed_at = null where id = r.item_id;
      end if;
    else
      if r.resultado = 'reprovado' then v_repr := v_repr + 1; else v_ssu := v_ssu + 1; end if;
      -- tentativas pagas sem nota, contando esta. 'saida_cortada' (o limite de saida acabou antes da resposta) e
      -- configuracao, nao a pessoa: e paga e registrada, mas NAO conta (022 - integracao de 15/10).
      select count(*) into v_tent
        from public.ob_cx_ai_calls a
       where a.item_id = r.item_id and a.purpose = 'score' and a.resultado in ('reprovado','sem_saida_util')
         and a.motivo is distinct from 'saida_cortada';
      if p_dry_run and r.motivo is distinct from 'saida_cortada' then v_tent := v_tent + 1; end if;
      if v_tent >= c_max then
        v_esg := v_esg + 1;
        if not p_dry_run then
          update public.ob_cx_round_items
             set status = 'sem_dado', motivo = 'nota_sem_lastro',
                 motivo_detalhe = jsonb_build_object('tentativas', v_tent, 'ultimo', r.motivo),
                 ai_claim_id = null, ai_claimed_at = null
           where id = r.item_id;
        end if;
      elsif not p_dry_run then
        update public.ob_cx_round_items set ai_claim_id = null, ai_claimed_at = null where id = r.item_id;
      end if;
    end if;
  end loop;

  if not p_dry_run then
    if v_gasto > 0 then
      update public.ob_cx_rounds set spent_usd = spent_usd + v_gasto where id = p_round_id;
    end if;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'pontuacao_lote', v_actor,
            jsonb_build_object('pontuados', v_pont, 'reprovados', v_repr, 'sem_saida_util', v_ssu,
                               'liberados', v_lib, 'esgotados', v_esg, 'claim_perdido', v_perd,
                               'chamadas_pagas', v_pagas, 'custo_usd', v_gasto, 'motivos', v_motivos));
  end if;

  select count(*), count(*) filter (where it.ai_claim_id is not null and it.ai_claimed_at > now() - interval '5 minutes')
    into v_restantes, v_em_voo
    from public.ob_cx_round_items it
   where it.round_id = p_round_id and it.status = 'listado';

  return jsonb_build_object(
    'dry_run', p_dry_run, 'round_id', p_round_id,
    'pontuados', v_pont, 'reprovados', v_repr, 'sem_saida_util', v_ssu, 'liberados', v_lib,
    'esgotados', v_esg, 'claim_perdido', v_perd, 'chamadas_pagas', v_pagas, 'custo_usd', v_gasto,
    'motivos', v_motivos, 'restantes', v_restantes, 'em_voo', v_em_voo);
end;
$$;
