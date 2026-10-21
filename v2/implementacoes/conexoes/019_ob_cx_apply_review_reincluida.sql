-- =============================================================================
-- 019_ob_cx_apply_review_reincluida.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 5.0 (prd-campanha-conexoes)
--
-- DELTA sobre a 018 (o corpo novo de ob_cx_apply_review; a 018 no repositorio ja traz o estado atual).
-- Pego pela asercao 13 da suite 018 na primeira rodada (15/10): reimportar a MESMA planilha trocava o
-- carimbo da linha reincluida de 'reincluida' para 'igual' - na 2a volta o item ja esta 'aprovado', nao
-- 'cortado', e a decisao so olhava o status. Agora o carimbo 'reincluida' ja gravado prevalece.
-- Na mesma passada: 'na_revisao' conta TODA linha aceita (uma volta so com reincluidos era recusada como
-- planilha_sem_ninguem).
-- =============================================================================

create or replace function public.ob_cx_apply_review(
  p_round_id uuid,
  p_fase     text,
  p_rows     jsonb,
  p_actor    text    default 'ob-cx-sheet',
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
  v_dec jsonb;
  v_res jsonb;
  v_alter int := 0;
  v_n int;
  v_pend int;
  v_fase_nova text;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem aplica a revisao' using errcode = '22023';
  end if;
  if p_fase is distinct from 'revisao1' then
    raise exception 'fase_nao_suportada: so a revisao1 existe por enquanto (veio %)', coalesce(p_fase, 'NULL') using errcode = '22023';
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'planilha_invalida: as linhas vem numa lista' using errcode = '22023';
  end if;
  if jsonb_array_length(p_rows) > 60000 then
    raise exception 'planilha_grande_demais: ate 60 mil linhas (vieram %)', jsonb_array_length(p_rows) using errcode = '22023';
  end if;
  if exists (select 1 from jsonb_array_elements(p_rows) e
              where jsonb_typeof(e) <> 'object' or jsonb_typeof(coalesce(e->'campos', '{}'::jsonb)) <> 'object') then
    raise exception 'planilha_invalida: cada linha e {linha, id, campos}' using errcode = '22023';
  end if;

  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase not in ('pontuada','revisao1') then
    raise exception 'fase_invalida: a revisao 1 se aplica a rodada pontuada (esta em %)', v_round.phase using errcode = '22023';
  end if;
  if not p_dry_run then
    perform 1 from public.ob_cx_round_items where round_id = p_round_id
       and status in ('pontuado','aprovado','cortado','removido') for update;
  end if;

  -- ---------------------------------------------------------------- a decisao, sem escrever
  with lin as (
    select (e.val->>'linha') as linha, e.ord,
           btrim(coalesce(e.val->>'id', '')) as id_txt,
           coalesce(e.val->'campos', '{}'::jsonb) as campos
      from jsonb_array_elements(p_rows) with ordinality e(val, ord)
  ), lk as (
    select l.*,
           case when l.id_txt ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                then lower(l.id_txt)::uuid end as id_u,
           row_number() over (partition by lower(l.id_txt) order by l.ord) as rn
      from lin l
  ), j as (
    select lk.*, it.id as item_id, it.status, it.motivo, it.score, it.justificativa, v.valores,
           m.antes as m_antes, m.carimbo as m_carimbo
      from lk
      left join public.ob_cx_round_items it on it.id = lk.id_u and it.round_id = p_round_id
      left join public.ob_cx_review_row_values(p_round_id) v on v.item_id = it.id
      left join public.ob_cx_review_marks m on m.item_id = it.id and m.fase = p_fase
  ), cl as (
    -- classificacao da linha
    select j.*,
           case when j.id_txt = '' then 'sem_id'
                when j.item_id is null then 'id_desconhecido'
                when j.rn > 1 then 'linha_repetida'
                when j.status = 'removido' then 'ja_removida'
                when j.status = 'cortado' and j.motivo = 'nota_abaixo_do_corte' then null
                when j.status in ('pontuado','aprovado') then null
                else 'fora_da_rodada' end as rejeicao,
           btrim(j.campos->>'nota') as nota_txt,
           case when j.campos ? 'justificativa'
                then btrim(regexp_replace(j.campos->>'justificativa', '^\s*''([=+@-])', '\1')) end as just_nova
      from j
  ), val as (
    select cl.*,
           case when cl.rejeicao is not null then cl.rejeicao
                when cl.campos ? 'nota' and coalesce(cl.nota_txt, '') !~ '^\d{1,3}([.,]0+)?$' then 'nota_invalida'
                when cl.campos ? 'nota' and split_part(replace(cl.nota_txt, ',', '.'), '.', 1)::int > 100 then 'nota_invalida'
                when cl.just_nova is not null and cl.just_nova = '' then 'justificativa_vazia'
                when cl.just_nova is not null and char_length(cl.just_nova) > 500 then 'justificativa_longa'
                else null end as rejeitada,
           case when cl.campos ? 'nota' and coalesce(cl.nota_txt, '') ~ '^\d{1,3}([.,]0+)?$'
                then split_part(replace(cl.nota_txt, ',', '.'), '.', 1)::int end as nota_nova
      from cl
  ), ok as (
    -- linhas aceitas: o que voltou x o que a IA propos (antes) x o que esta no item
    select v.*,
           coalesce(v.m_antes, jsonb_build_object('nota', v.score, 'justificativa', v.justificativa)) as antes,
           coalesce(v.nota_nova, v.score) as nota_final,
           coalesce(v.just_nova, v.justificativa) as just_final
      from val v
     where v.rejeitada is null
  ), cmp as (
    select ok.*,
           array(select k from jsonb_object_keys(ok.campos) k
                  where k not in ('id','nota','justificativa')
                    and ok.valores ? k
                    and public.ob_cx_cell_norm(ok.campos->>k) <> public.ob_cx_cell_norm(ok.valores->>k)
                  order by k) as ro_diff,
           (ok.campos ? 'nota' and ok.nota_nova is distinct from (ok.antes->>'nota')::int) as nota_diff,
           (ok.just_nova is not null
             and public.ob_cx_cell_norm(ok.just_nova) <> public.ob_cx_cell_norm(ok.antes->>'justificativa')) as just_diff
      from ok
  ), aceitas as (
    select cmp.item_id, cmp.linha, cmp.status as status_antes, cmp.antes, cmp.m_carimbo,
           cmp.nota_final, cmp.just_final,
           (case when cmp.nota_diff then array['nota'] else '{}'::text[] end
            || case when cmp.just_diff then array['justificativa'] else '{}'::text[] end) as aplicados,
           (case when cmp.nota_diff then array['nota'] else '{}'::text[] end
            || case when cmp.just_diff then array['justificativa'] else '{}'::text[] end
            || cmp.ro_diff) as campos,
           cmp.ro_diff
      from cmp
  ), decisao as (
    select a.item_id, a.linha, a.status_antes,
           -- reincluida e a decisao do 1o import; na reimportacao o item ja esta aprovado (asercao 13)
           case when a.status_antes = 'cortado' or a.m_carimbo = 'reincluida' then 'reincluida'
                when cardinality(a.campos) > 0 then 'editada' else 'igual' end as carimbo,
           a.campos, a.aplicados, a.ro_diff, a.antes,
           jsonb_build_object('nota', a.nota_final, 'justificativa', a.just_final) as depois,
           a.nota_final, a.just_final
      from aceitas a
  ), presentes as (
    -- itens com linha na planilha (aceita OU rejeitada por valor): nao foram removidos
    select distinct v.item_id from val v where v.item_id is not null and v.rejeitada in ('nota_invalida','justificativa_vazia','justificativa_longa')
    union
    select d.item_id from decisao d
  ), removidas as (
    select it.id as item_id, it.status as status_antes,
           coalesce(m.antes, jsonb_build_object('nota', it.score, 'justificativa', it.justificativa)) as antes
      from public.ob_cx_round_items it
      left join public.ob_cx_review_marks m on m.item_id = it.id and m.fase = p_fase
     where it.round_id = p_round_id and it.status in ('pontuado','aprovado')
       and it.id not in (select item_id from presentes)
  )
  select jsonb_build_object(
    'aceitas',   coalesce((select jsonb_agg(to_jsonb(d)) from decisao d), '[]'::jsonb),
    'removidas', coalesce((select jsonb_agg(to_jsonb(r)) from removidas r), '[]'::jsonb),
    'rejeitadas', coalesce((select jsonb_agg(jsonb_build_object(
                     'linha', v.linha, 'id', left(v.id_txt, 60), 'motivo', v.rejeitada,
                     'detalhe', case when v.rejeitada = 'fora_da_rodada'
                                     then public.ob_cx_motivo_legivel(v.motivo, null) end)
                     order by v.ord)
                   from val v where v.rejeitada is not null), '[]'::jsonb),
    'pendentes', (select count(*) from val v
                   where v.rejeitada in ('nota_invalida','justificativa_vazia','justificativa_longa')
                     and v.status = 'pontuado'),
    'linhas', (select count(*) from lin),
    -- toda linha aceita conta (inclusive reincluida): so a planilha que nao casa com ninguem e recusada
    'na_revisao', (select count(*) from decisao d))
  into v_dec;

  if (v_dec->>'na_revisao')::int = 0 and (v_dec->>'pendentes')::int = 0 then
    raise exception 'planilha_sem_ninguem: nenhuma linha da planilha e de quem esta na revisao desta rodada - arquivo errado, ou ninguem serve (para isso, abortar a rodada)'
      using errcode = '22023';
  end if;
  v_pend := (v_dec->>'pendentes')::int;

  -- ---------------------------------------------------------------- gravar
  if not p_dry_run then
    -- aceitas: aprovado com a nota/justificativa que voltou (so muda o que e diferente)
    update public.ob_cx_round_items it
       set status = 'aprovado', score = d.nota_final, justificativa = d.just_final,
           motivo = null, motivo_detalhe = null
      from jsonb_to_recordset(v_dec->'aceitas') as d(item_id uuid, nota_final int, just_final text)
     where it.id = d.item_id
       and (it.status, it.score::int, it.justificativa, it.motivo)
           is distinct from ('aprovado', d.nota_final, d.just_final, null::text);
    get diagnostics v_n = row_count;
    v_alter := v_alter + v_n;

    update public.ob_cx_round_items it
       set status = 'removido', motivo = 'removido_na_' || p_fase, motivo_detalhe = null
      from jsonb_to_recordset(v_dec->'removidas') as d(item_id uuid)
     where it.id = d.item_id;
    get diagnostics v_n = row_count;
    v_alter := v_alter + v_n;

    insert into public.ob_cx_review_marks as m (item_id, round_id, fase, carimbo, campos, aplicados, antes, depois)
    select d.item_id, p_round_id, p_fase, d.carimbo, d.campos, d.aplicados, d.antes, d.depois
      from jsonb_to_recordset(v_dec->'aceitas')
           as d(item_id uuid, carimbo text, campos text[], aplicados text[], antes jsonb, depois jsonb)
    union all
    select d.item_id, p_round_id, p_fase, 'removida', '{}'::text[], '{}'::text[], d.antes, null
      from jsonb_to_recordset(v_dec->'removidas') as d(item_id uuid, antes jsonb)
    on conflict (item_id, fase) do update
       set carimbo = excluded.carimbo, campos = excluded.campos, aplicados = excluded.aplicados, depois = excluded.depois
     where (m.carimbo, m.campos, m.aplicados, m.depois)
           is distinct from (excluded.carimbo, excluded.campos, excluded.aplicados, excluded.depois);
    get diagnostics v_n = row_count;
    v_alter := v_alter + v_n;
  end if;

  v_fase_nova := case when v_pend = 0 then 'revisao1' else v_round.phase end;

  select jsonb_build_object(
    'dry_run',      p_dry_run,
    'round_id',     p_round_id,
    'fase',         p_fase,
    'fase_rodada',  case when p_dry_run then v_round.phase else v_fase_nova end,
    'fase_depois',  v_fase_nova,
    'linhas',       (v_dec->>'linhas')::int,
    'aprovadas',    jsonb_array_length(v_dec->'aceitas'),
    'iguais',       (select count(*) from jsonb_array_elements(v_dec->'aceitas') a where a->>'carimbo' = 'igual'),
    'editadas',     (select count(*) from jsonb_array_elements(v_dec->'aceitas') a where a->>'carimbo' = 'editada'),
    'reincluidas',  (select count(*) from jsonb_array_elements(v_dec->'aceitas') a where a->>'carimbo' = 'reincluida'),
    'removidas',    jsonb_array_length(v_dec->'removidas'),
    'rejeitadas_total', jsonb_array_length(v_dec->'rejeitadas'),
    'rejeitadas',   (select coalesce(jsonb_agg(x), '[]'::jsonb)
                       from (select x from jsonb_array_elements(v_dec->'rejeitadas') x limit 200) s),
    'pendentes',    v_pend,
    -- colunas de leitura que vieram mexidas: contam como ajuste, mas NAO sao aplicadas
    'nao_aplicadas', (select coalesce(jsonb_object_agg(k, n), '{}'::jsonb)
                        from (select k, count(*) n
                                from jsonb_array_elements(v_dec->'aceitas') a,
                                     jsonb_array_elements_text(a->'ro_diff') k
                               group by k) s),
    'editadas_por_coluna', (select coalesce(jsonb_object_agg(k, n), '{}'::jsonb)
                              from (select k, count(*) n
                                      from jsonb_array_elements(v_dec->'aceitas') a,
                                           jsonb_array_elements_text(a->'aplicados') k
                                     group by k) s),
    -- a meta da tarefa: aprovadas SEM AJUSTE entre as que a IA propos (reincluidas fora)
    'aprovadas_sem_ajuste_pct',
       (select case when t > 0 then round(100.0 * i / t, 1) end
          from (select count(*) filter (where a->>'carimbo' = 'igual') i,
                       count(*) filter (where a->>'carimbo' in ('igual','editada')) + jsonb_array_length(v_dec->'removidas') t
                  from jsonb_array_elements(v_dec->'aceitas') a) s),
    'alteracoes',   v_alter,
    'nada_mudou',   (not p_dry_run and v_alter = 0 and v_fase_nova = v_round.phase))
  into v_res;

  if not p_dry_run and (v_alter > 0 or v_fase_nova <> v_round.phase) then
    if v_fase_nova <> v_round.phase then
      update public.ob_cx_rounds set phase = v_fase_nova where id = p_round_id;
    end if;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_fase_nova, 'revisao1_aplicada', v_actor,
            v_res - 'rejeitadas' - 'dry_run' - 'round_id' - 'fase' - 'fase_rodada' - 'nada_mudou');
  end if;
  return v_res;
end;
$$;
