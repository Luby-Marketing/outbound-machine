-- =============================================================================
-- 023_ob_cx_score_review_v4.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 5.0 (prd-campanha-conexoes) - o REVIEW (05_task_review.md)
--
-- DELTA sobre a 018 (a 018 no repositorio ja traz o estado atual). O que muda:
--   M2  a fila: erro passageiro sem custo (liberado) RECUA a reserva 5 min e tem teto de 5 por pessoa (ia_indisponivel);
--       'juiz_indisponivel' (o juiz da v5 da edge nao respondeu) e paga e nao conta tentativa, como 'saida_cortada'
--   M3  a meta aprovadas_sem_ajuste_pct e da RODADA e o carimbo nao regride (editada nunca volta a igual)
--   M4  ob_cx_score_recut: o corte refeito sem pagar a nota de novo; review_rows devolve as faixas e o por_motivo;
--       nota invalida de quem foi cortado e pendente
--   M5  ninguem e removido enquanto houver #id desconhecido/sem #id; remocao em massa exige confirmacao; a lista de
--       quem saiu aplicada como revisao e recusada pelo CONTEUDO (planilha_errada)
--   m1  purga de orfaos no Storage + cron diario ob_cx_sheet_purge (45 7 * * *)
--   m2  a linha rejeitada devolve so o comeco do #id;  m4 comparacao tolerante ao windows-1252 e justificativa so
--       regravada quando mudou;  m5 o porque do bloqueio (block_company.motivo) e a contagem por motivo
-- A ob_cx_apply_review ganha p_opcoes (assinatura nova): a de 5 argumentos e RENOMEADA para _v1_obsoleta e fechada
-- (o conector do MCP recusa migration com DROP).
-- =============================================================================

alter table public.ob_cx_round_items add column if not exists ai_liberacoes smallint not null default 0;
alter table public.ob_cx_round_items add constraint ob_cx_round_items_ai_liberacoes_check check (ai_liberacoes >= 0);
comment on column public.ob_cx_round_items.ai_liberacoes is
  'Quantas vezes a nota desta pessoa voltou por erro passageiro SEM custo (429, 5xx, rede). Na 5a, sem_dado/ia_indisponivel (023).';
comment on table public.ob_cx_ai_calls is
  'Custo de cada chamada de IA (OpenRouter) de uma rodada: modelo, tokens e custo REAL (ou estimado para cima). Soma em '
  'ob_cx_rounds.spent_usd. Escrita por ob_cx_score_apply (por pessoa: item_id, resultado, motivo) e por '
  'ob_cx_ai_cost_record (sem item: o custo de um lote que o apply nao conseguiu gravar).';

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
                               and coalesce(a.motivo, '') not in ('saida_cortada','juiz_indisponivel')))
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
  c_max_lib constant int := 5;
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
      -- erro passageiro SEM custo (429, 5xx, rede): a reserva nao e devolvida na hora - RECUA 5 min (a mesma chamada nao
      -- repete a pessoa) - e na 5a vez a pessoa sai como sem_dado/'ia_indisponivel' (review M2, 023)
      v_lib := v_lib + 1;
      if v_item.ai_liberacoes + 1 >= c_max_lib then
        v_esg := v_esg + 1;
        if not p_dry_run then
          update public.ob_cx_round_items
             set status = 'sem_dado', motivo = 'ia_indisponivel',
                 motivo_detalhe = jsonb_build_object('liberacoes', v_item.ai_liberacoes + 1),
                 ai_liberacoes = ai_liberacoes + 1, ai_claim_id = null, ai_claimed_at = null
           where id = r.item_id;
        end if;
      elsif not p_dry_run then
        update public.ob_cx_round_items set ai_liberacoes = ai_liberacoes + 1, ai_claimed_at = now() where id = r.item_id;
      end if;
    else
      if r.resultado = 'reprovado' then v_repr := v_repr + 1; else v_ssu := v_ssu + 1; end if;
      -- tentativas pagas sem nota, contando esta. 'saida_cortada' (o limite de saida acabou antes da resposta) e
      -- configuracao, nao a pessoa: e paga e registrada, mas NAO conta (022 - integracao de 15/10).
      select count(*) into v_tent
        from public.ob_cx_ai_calls a
       where a.item_id = r.item_id and a.purpose = 'score' and a.resultado in ('reprovado','sem_saida_util')
         and coalesce(a.motivo, '') not in ('saida_cortada','juiz_indisponivel');
      if p_dry_run and coalesce(r.motivo, '') not in ('saida_cortada','juiz_indisponivel') then v_tent := v_tent + 1; end if;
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

create or replace function public.ob_cx_score_finish(
  p_round_id uuid,
  p_actor    text    default 'ob-cx-ai',
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round public.ob_cx_rounds%rowtype;
  v_actor text := btrim(coalesce(p_actor, ''));
  v_listado int;
  v_em_voo int;
  v_cortar int;
  v_out jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem fecha a pontuacao' using errcode = '22023';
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
    raise exception 'fase_invalida: o corte por nota fecha a pontuacao de uma rodada triada (esta em %)', v_round.phase
      using errcode = '22023';
  end if;

  select count(*), count(*) filter (where ai_claim_id is not null and ai_claimed_at > now() - interval '5 minutes')
    into v_listado, v_em_voo
    from public.ob_cx_round_items where round_id = p_round_id and status = 'listado';
  if v_listado > 0 then
    raise exception 'pontuacao_incompleta: % pessoa(s) ainda sem nota (% em andamento) - chamar a pontuacao de novo',
      v_listado, v_em_voo using errcode = '22023';
  end if;

  -- A borda PASSA: nota >= cut_score fica; abaixo, sai com a nota e o corte no detalhe.
  select count(*) into v_cortar
    from public.ob_cx_round_items
   where round_id = p_round_id and status = 'pontuado' and score < v_round.cut_score;

  if not p_dry_run and v_round.phase = 'triada' then
    update public.ob_cx_round_items
       set status = 'cortado', motivo = 'nota_abaixo_do_corte',
           motivo_detalhe = jsonb_build_object('nota', score, 'corte', v_round.cut_score)
     where round_id = p_round_id and status = 'pontuado' and score < v_round.cut_score;
    update public.ob_cx_rounds set phase = 'pontuada' where id = p_round_id;
  end if;

  select jsonb_build_object(
           'dry_run',  p_dry_run,
           'round_id', p_round_id,
           'fase',     case when p_dry_run then v_round.phase else 'pontuada' end,
           'corte',    v_round.cut_score,
           -- quem passou: em dry_run (ou triada) ainda pontuado, menos os que o corte tiraria
           'passaram', count(*) filter (where it.status in ('pontuado','aprovado'))
                       - case when v_round.phase = 'triada' and p_dry_run then v_cortar else 0 end,
           'cortados_por_nota', count(*) filter (where it.status = 'cortado' and it.motivo = 'nota_abaixo_do_corte')
                       + case when v_round.phase = 'triada' and p_dry_run then v_cortar else 0 end,
           'nota_sem_lastro', count(*) filter (where it.status = 'sem_dado' and it.motivo = 'nota_sem_lastro'),
           'ia_indisponivel', count(*) filter (where it.status = 'sem_dado' and it.motivo = 'ia_indisponivel'),
           -- RF-15: quem saiu, por motivo, numa conta so (triagem + nota) - antes era preciso juntar dois eventos
           'fora_por_motivo', (select coalesce(jsonb_object_agg(x.motivo, x.n), '{}'::jsonb)
                                 from (select i2.motivo, count(*) n from public.ob_cx_round_items i2
                                        where i2.round_id = p_round_id and i2.status in ('sem_dado','suprimido','cortado','removido')
                                        group by i2.motivo) x),
           'pontuados_total', count(*) filter (where it.score is not null),
           'custo_score_usd', (select coalesce(sum(a.cost_usd), 0) from public.ob_cx_ai_calls a
                                where a.round_id = p_round_id and a.purpose = 'score'),
           'chamadas_score',  (select count(*) from public.ob_cx_ai_calls a
                                where a.round_id = p_round_id and a.purpose = 'score'),
           'faixas', jsonb_build_object(
              '80_100', count(*) filter (where it.score >= 80),
              '50_79',  count(*) filter (where it.score between 50 and 79),
              '0_49',   count(*) filter (where it.score < 50)))
    into v_out
    from public.ob_cx_round_items it
   where it.round_id = p_round_id;

  if not p_dry_run and v_round.phase = 'triada' then
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, 'pontuada', 'pontuacao_concluida', v_actor, v_out - 'dry_run' - 'round_id' - 'fase');
  end if;
  return v_out;
end;
$$;
