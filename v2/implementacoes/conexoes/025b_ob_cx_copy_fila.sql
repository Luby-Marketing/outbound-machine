-- =============================================================================
-- 025b_ob_cx_copy_fila.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 6.0 (prd-campanha-conexoes), subtarefa 6.3
--
-- A FILA DO COPY INDIVIDUAL (RF-24), no mesmo desenho da fila da nota (018/023 - CX-51): a edge ob-cx-ai e
-- adaptador; a fila, a reserva por lote, as tentativas, o custo no teto e a fase vivem aqui.
--
--   ob_cx_copy_start  - voz -> copy: fixa toques (1-3) e o teto de caracteres da rodada; idempotente com os
--                       mesmos parametros; parametros diferentes so enquanto nenhum texto foi escrito
--   ob_cx_copy_claim  - reserva um lote de pessoas APROVADAS na revisao 1 sem copy (lease de 5 min, skip locked) e
--                       devolve, por pessoa, SO o enriquecimento (ob_cx_pessoa - sem nome, e-mail nem post: RF-09)
--                       + o primeiro nome (que a edge encaixa DEPOIS da barreira: o nome NAO vai ao modelo) + desde
--                       quando sao conexao; e, da rodada, o offer_snapshot, o voice_snapshot, o idioma, os toques e
--                       o teto - nunca o catalogo nem o cartao vivo
--   ob_cx_copy_apply  - grava o resultado do lote: ok -> copy_pronto com {t1..tN}; reprovado/sem_saida_util ->
--                       volta a fila (tentativa paga; na 3a sem texto, sem_dado/'copy_sem_lastro'); liberado (erro
--                       passageiro sem custo) -> a reserva recua 5 min (na 5a, sem_dado/'ia_indisponivel').
--                       O banco REAPLICA a regra de formato (ob_cx_copy_formato) e a forma t1..tN: texto que a
--                       barreira da edge deixou passar e o banco nao aceita vira 'reprovado' com motivo proprio
--                       (formato_recusado_no_banco), contado na resposta - nunca gravado, nunca silencioso.
-- Eventos: copy_iniciado (fase copy), copy_lote, copy_concluido (quando ninguem mais falta nem esta em voo).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) ob_cx_copy_start
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_copy_start(
  p_round_id   uuid,
  p_toques     integer,
  p_char_limit integer,
  p_actor      text    default 'ob-cx-ai',
  p_dry_run    boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_actor text := btrim(coalesce(p_actor, ''));
  v_round public.ob_cx_rounds%rowtype;
  v_escritos int;
  v_aprov int;
  v_acao text;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem comeca o copy' using errcode = '22023';
  end if;
  if p_toques is null or p_toques not between 1 and 3 then
    raise exception 'toques_invalidos: o copy escreve de 1 a 3 mensagens por pessoa (veio %)', coalesce(p_toques::text, 'NULL')
      using errcode = '22023';
  end if;
  if p_char_limit is null or p_char_limit not between 100 and 1000 then
    raise exception 'limite_de_caracteres_invalido: o teto de cada mensagem vai de 100 a 1000 caracteres (veio %)',
      coalesce(p_char_limit::text, 'NULL') using errcode = '22023';
  end if;

  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase not in ('voz','copy') then
    raise exception 'fase_invalida: o copy comeca com a voz congelada (rodada em %)', v_round.phase using errcode = '22023';
  end if;
  select count(*) filter (where copy is not null), count(*) filter (where status = 'aprovado')
    into v_escritos, v_aprov
    from public.ob_cx_round_items where round_id = p_round_id;

  if v_round.phase = 'copy' and v_round.copy_toques = p_toques and v_round.copy_char_limit = p_char_limit then
    v_acao := 'nada_mudou';
  elsif v_escritos > 0 then
    raise exception 'copy_ja_comecou: a rodada ja tem % pessoa(s) com texto escrito para % toque(s) e teto de % - os parametros nao mudam depois disso',
      v_escritos, v_round.copy_toques, v_round.copy_char_limit using errcode = '22023';
  else
    v_acao := case when v_round.phase = 'voz' then 'iniciado' else 'parametros_trocados' end;
  end if;

  if not p_dry_run and v_acao <> 'nada_mudou' then
    update public.ob_cx_rounds set copy_toques = p_toques, copy_char_limit = p_char_limit, phase = 'copy' where id = p_round_id;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, 'copy', 'copy_' || v_acao, v_actor,
            jsonb_build_object('toques', p_toques, 'limite_caracteres', p_char_limit, 'pessoas', v_aprov,
                               'voice_id', v_round.voice_id, 'fase_anterior', v_round.phase));
  end if;

  return jsonb_build_object('dry_run', p_dry_run, 'round_id', p_round_id, 'acao', v_acao,
                            'fase', case when p_dry_run then v_round.phase else 'copy' end,
                            'toques', p_toques, 'limite_caracteres', p_char_limit, 'a_escrever', v_aprov);
end;
$$;

-- -----------------------------------------------------------------------------
-- 2) ob_cx_copy_claim
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_copy_claim(
  p_round_id uuid,
  p_limit    integer default 5,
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
  v_a_escrever int;
  v_em_voo int;
  v_hist jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem escreve' using errcode = '22023';
  end if;
  if p_limit is null or p_limit not between 1 and 50 then
    raise exception 'limite_invalido: o lote e de 1 a 50 itens (veio %)', coalesce(p_limit::text, 'NULL') using errcode = '22023';
  end if;

  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  -- em dry_run a rodada ainda pode estar em 'voz' (a skill pergunta o custo ANTES de comecar)
  if v_round.phase not in ('copy') and not (p_dry_run and v_round.phase = 'voz') then
    raise exception 'fase_invalida: o copy roda com a rodada em copy (esta em %)', v_round.phase using errcode = '22023';
  end if;

  select count(*), count(*) filter (where it.ai_claim_id is not null and it.ai_claimed_at > now() - c_lease)
    into v_a_escrever, v_em_voo
    from public.ob_cx_round_items it
   where it.round_id = p_round_id and it.status = 'aprovado';

  select jsonb_build_object('chamadas', count(*), 'custo_medio_usd', round(avg(h.custo), 8))
    into v_hist
    from (select coalesce(a.cost_usd_exato, a.cost_usd) as custo
            from public.ob_cx_ai_calls a
           where a.purpose = 'copy' and a.resultado is not null
           order by a.created_at desc limit 200) h;

  if not p_dry_run then
    v_claim := gen_random_uuid();
    with alvo as (
      select it.id
        from public.ob_cx_round_items it
       where it.round_id = p_round_id and it.status = 'aprovado'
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
             'item_id',          m.id,
             'pessoa',           public.ob_cx_pessoa(v_round.unipile_account_id, m.public_identifier),
             -- so o PRIMEIRO nome, e so para a edge encaixar no lugar de {{nome}} depois da barreira
             'primeiro_nome',    (select nullif(btrim(split_part(btrim(coalesce(n.first_name, '')), ' ', 1)), '')
                                    from public.ob_cx_network n
                                   where n.unipile_account_id = v_round.unipile_account_id
                                     and n.public_identifier = m.public_identifier),
             'conectados_desde', (select to_char(n.connected_at at time zone 'America/Sao_Paulo', 'YYYY-MM')
                                    from public.ob_cx_network n
                                   where n.unipile_account_id = v_round.unipile_account_id
                                     and n.public_identifier = m.public_identifier),
             'tentativas',       (select count(*) from public.ob_cx_ai_calls a
                                   where a.item_id = m.id and a.purpose = 'copy'
                                     and a.resultado in ('reprovado','sem_saida_util')
                                     and coalesce(a.motivo, '') not in ('saida_cortada','juiz_indisponivel')))
             order by m.id), '[]'::jsonb)
      into v_itens
      from marcado m;
  end if;

  return jsonb_build_object(
    'dry_run',           p_dry_run,
    'round_id',          p_round_id,
    'fase',              v_round.phase,
    'claim_id',          v_claim,
    'itens',             v_itens,
    'a_escrever',        v_a_escrever,
    'em_voo',            v_em_voo,
    'disponiveis',       v_a_escrever - v_em_voo,
    'tentativas_max',    3,
    'oferta',            v_round.offer_snapshot,
    'voz',               v_round.voice_snapshot,
    'idioma',            v_round.language,
    'toques',            v_round.copy_toques,
    'limite_caracteres', v_round.copy_char_limit,
    'historico',         v_hist);
end;
$$;

-- -----------------------------------------------------------------------------
-- 3) ob_cx_copy_apply
-- -----------------------------------------------------------------------------
-- p_results: [{item_id, resultado: ok|reprovado|sem_saida_util|liberado, motivo, copy: {t1..tN},
--              model, tokens_in, tokens_out, cost_usd, custo_estimado}]
create or replace function public.ob_cx_copy_apply(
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
  v_res text;
  v_mot text;
  v_fmt text;
  v_n int;
  v_ok int := 0; v_repr int := 0; v_ssu int := 0; v_lib int := 0; v_esg int := 0; v_perd int := 0; v_pagas int := 0;
  v_banco int := 0;
  v_banco_det jsonb := '[]'::jsonb;
  v_motivos jsonb := '{}'::jsonb;
  v_restantes int;
  v_em_voo int;
  v_concluiu boolean := false;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem escreve' using errcode = '22023';
  end if;
  if p_claim_id is null then
    raise exception 'claim_obrigatorio: diga o claim_id do lote' using errcode = '22023';
  end if;
  if p_results is null or jsonb_typeof(p_results) <> 'array' or jsonb_array_length(p_results) > 50 then
    raise exception 'resultados_invalidos: uma lista de ate 50 resultados' using errcode = '22023';
  end if;

  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase <> 'copy' then
    raise exception 'fase_invalida: so se grava copy com a rodada em copy (esta em %)', v_round.phase using errcode = '22023';
  end if;

  for r in
    select x.*
      from jsonb_to_recordset(p_results) as x(item_id uuid, resultado text, motivo text, copy jsonb,
                                              model text, tokens_in int, tokens_out int, cost_usd numeric,
                                              custo_estimado boolean)
     order by x.item_id
  loop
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
    if r.resultado in ('reprovado','sem_saida_util') and coalesce(r.motivo, '') !~ '^[a-z0-9_]{1,60}$' then
      raise exception 'resultados_invalidos: reprovacao sem motivo nomeado' using errcode = '22023';
    end if;

    v_res := r.resultado;
    v_mot := r.motivo;
    -- o banco reaplica a forma e a regra de formato: o que a barreira da edge deixou passar e o banco nao aceita
    -- volta a fila como tentativa paga, com motivo PROPRIO - nunca gravado, nunca silencioso
    if v_res = 'ok' then
      v_fmt := null;
      if r.copy is null or not public.ob_cx_copy_forma_ok(r.copy) then
        v_fmt := 'forma';
      elsif (select count(*) from jsonb_object_keys(r.copy)) <> v_round.copy_toques then
        v_fmt := 'toques';
      else
        select string_agg(e.key || ':' || public.ob_cx_copy_formato(e.value, v_round.copy_char_limit), ',')
          into v_fmt
          from jsonb_each_text(r.copy) e
         where public.ob_cx_copy_formato(e.value, v_round.copy_char_limit) is not null;
      end if;
      if v_fmt is not null then
        v_res := 'reprovado';
        v_mot := 'formato_recusado_no_banco';
        v_banco := v_banco + 1;
        v_banco_det := v_banco_det || to_jsonb(v_fmt);   -- "t2:emoji", "forma", "toques": nunca o texto
      end if;
    end if;

    if p_dry_run then
      select * into v_item from public.ob_cx_round_items where id = r.item_id and round_id = p_round_id;
    else
      select * into v_item from public.ob_cx_round_items where id = r.item_id and round_id = p_round_id for update;
    end if;
    if not found then
      raise exception 'item_desconhecido: % nao e item desta rodada', r.item_id using errcode = '22023';
    end if;
    v_valido := v_item.status = 'aprovado' and v_item.ai_claim_id = p_claim_id;

    if v_res <> 'liberado' then
      v_cobrado := ceil(r.cost_usd * 10000) / 10000;
      v_gasto := v_gasto + v_cobrado;
      v_pagas := v_pagas + 1;
      if not p_dry_run then
        insert into public.ob_cx_ai_calls (round_id, purpose, model, tokens_in, tokens_out, cost_usd, cost_usd_exato,
                                           actor, item_id, resultado, motivo, custo_estimado)
        values (p_round_id, 'copy', btrim(r.model), r.tokens_in, r.tokens_out, v_cobrado, r.cost_usd,
                v_actor, r.item_id, v_res, case when v_res = 'ok' then null else v_mot end, coalesce(r.custo_estimado, false));
      end if;
    end if;
    if v_res in ('reprovado','sem_saida_util') then
      v_motivos := jsonb_set(v_motivos, array[v_mot], to_jsonb(coalesce((v_motivos->>v_mot)::int, 0) + 1));
    end if;

    if not v_valido then
      v_perd := v_perd + 1;
      continue;
    end if;

    if v_res = 'ok' then
      v_ok := v_ok + 1;
      if not p_dry_run then
        update public.ob_cx_round_items
           set status = 'copy_pronto', copy = r.copy, ai_claim_id = null, ai_claimed_at = null
         where id = r.item_id;
      end if;
    elsif v_res = 'liberado' then
      v_lib := v_lib + 1;
      if v_item.copy_liberacoes + 1 >= c_max_lib then
        v_esg := v_esg + 1;
        if not p_dry_run then
          update public.ob_cx_round_items
             set status = 'sem_dado', motivo = 'ia_indisponivel',
                 motivo_detalhe = jsonb_build_object('liberacoes', v_item.copy_liberacoes + 1, 'etapa', 'copy'),
                 copy_liberacoes = copy_liberacoes + 1, ai_claim_id = null, ai_claimed_at = null
           where id = r.item_id;
        end if;
      elsif not p_dry_run then
        update public.ob_cx_round_items set copy_liberacoes = copy_liberacoes + 1, ai_claimed_at = now() where id = r.item_id;
      end if;
    else
      if v_res = 'reprovado' then v_repr := v_repr + 1; else v_ssu := v_ssu + 1; end if;
      select count(*) into v_tent
        from public.ob_cx_ai_calls a
       where a.item_id = r.item_id and a.purpose = 'copy' and a.resultado in ('reprovado','sem_saida_util')
         and coalesce(a.motivo, '') not in ('saida_cortada','juiz_indisponivel');
      if p_dry_run and coalesce(v_mot, '') not in ('saida_cortada','juiz_indisponivel') then v_tent := v_tent + 1; end if;
      if v_tent >= c_max then
        v_esg := v_esg + 1;
        if not p_dry_run then
          update public.ob_cx_round_items
             set status = 'sem_dado', motivo = 'copy_sem_lastro',
                 motivo_detalhe = jsonb_build_object('tentativas', v_tent, 'ultimo', v_mot),
                 ai_claim_id = null, ai_claimed_at = null
           where id = r.item_id;
        end if;
      elsif not p_dry_run then
        update public.ob_cx_round_items set ai_claim_id = null, ai_claimed_at = null where id = r.item_id;
      end if;
    end if;
  end loop;

  select count(*), count(*) filter (where it.ai_claim_id is not null and it.ai_claimed_at > now() - interval '5 minutes')
    into v_restantes, v_em_voo
    from public.ob_cx_round_items it
   where it.round_id = p_round_id and it.status = 'aprovado';

  if not p_dry_run then
    if v_gasto > 0 then
      update public.ob_cx_rounds set spent_usd = spent_usd + v_gasto where id = p_round_id;
    end if;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, 'copy', 'copy_lote', v_actor,
            jsonb_build_object('escritos', v_ok, 'reprovados', v_repr, 'sem_saida_util', v_ssu, 'liberados', v_lib,
                               'esgotados', v_esg, 'claim_perdido', v_perd, 'recusados_no_banco', v_banco,
                               'recusados_no_banco_detalhe', v_banco_det,
                               'chamadas_pagas', v_pagas, 'custo_usd', v_gasto, 'motivos', v_motivos));
    -- ninguem mais na fila nem em voo: o copy acabou (uma vez por inicio)
    if v_restantes = 0 and not exists (
         select 1 from public.ob_cx_events e
          where e.round_id = p_round_id and e.event_type = 'copy_concluido'
            and e.id > coalesce((select max(e2.id) from public.ob_cx_events e2
                                  where e2.round_id = p_round_id and e2.event_type in ('copy_iniciado','copy_parametros_trocados')), 0)) then
      v_concluiu := true;
      select count(*) into v_n from public.ob_cx_round_items where round_id = p_round_id and status = 'copy_pronto';
      insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
      values (p_round_id, 'copy', 'copy_concluido', v_actor,
              jsonb_build_object('copy_pronto', v_n,
                                 'fora_por_motivo', (select coalesce(jsonb_object_agg(x.motivo, x.n), '{}'::jsonb)
                                                       from (select motivo, count(*) n from public.ob_cx_round_items
                                                              where round_id = p_round_id
                                                                and (motivo = 'copy_sem_lastro'
                                                                     or (motivo = 'ia_indisponivel' and motivo_detalhe->>'etapa' = 'copy'))
                                                              group by motivo) x),
                                 'custo_copy_usd', (select coalesce(sum(cost_usd), 0) from public.ob_cx_ai_calls
                                                     where round_id = p_round_id and purpose = 'copy')));
    end if;
  end if;

  return jsonb_build_object(
    'dry_run', p_dry_run, 'round_id', p_round_id,
    'escritos', v_ok, 'reprovados', v_repr, 'sem_saida_util', v_ssu, 'liberados', v_lib,
    'esgotados', v_esg, 'claim_perdido', v_perd, 'recusados_no_banco', v_banco,
    'recusados_no_banco_detalhe', v_banco_det, 'chamadas_pagas', v_pagas,
    'custo_usd', v_gasto, 'motivos', v_motivos, 'restantes', v_restantes, 'em_voo', v_em_voo, 'concluiu', v_concluiu);
end;
$$;

revoke all on function public.ob_cx_copy_start(uuid, integer, integer, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_copy_claim(uuid, integer, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_copy_apply(uuid, uuid, jsonb, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_copy_start(uuid, integer, integer, text, boolean) to service_role;
grant execute on function public.ob_cx_copy_claim(uuid, integer, text, boolean) to service_role;
grant execute on function public.ob_cx_copy_apply(uuid, uuid, jsonb, text, boolean) to service_role;
