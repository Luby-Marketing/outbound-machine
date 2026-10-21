-- 023 parte c: a ob_cx_apply_review v2 (a antiga renomeada)

-- a assinatura antiga sai do caminho (renomeada, sem EXECUTE para ninguem): a nova tem p_opcoes
alter function public.ob_cx_apply_review(uuid, text, jsonb, text, boolean) rename to ob_cx_apply_review_v1_obsoleta;
revoke all on function public.ob_cx_apply_review_v1_obsoleta(uuid, text, jsonb, text, boolean) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 10) ob_cx_apply_review - aplica a planilha que voltou (v2, 023 - review da 5.0)
-- -----------------------------------------------------------------------------
-- p_rows: [{linha: <n da linha no arquivo>, id: '<#id>', campos: {chave: texto, ...}}] - so as colunas que vieram no
-- arquivo (coluna ausente nao e comparada nem aplicada).
-- p_opcoes: {codificacao: 'utf-8'|'windows-1252', confirmo_remocao_em_massa: bool}
-- O que a v2 muda (review M3/M4/M5, m2/m4):
--   * o CARIMBO nao regride: 'editada' nunca volta a 'igual' e os campos acumulam entre imports; e a meta
--     aprovadas_sem_ajuste_pct e da RODADA (sobre ob_cx_review_marks depois deste import), nao do arquivo;
--   * enquanto houver linha com #id desconhecido ou sem #id, NINGUEM e removido (a linha pode ser a pessoa "sumida"):
--     os ausentes ficam pendentes e a fase nao anda;
--   * remover mais da metade de quem esta na revisao (3+ pessoas) exige confirmo_remocao_em_massa;
--   * o arquivo sem nenhuma linha de quem esta na revisao, numa rodada que TEM gente na revisao, e a planilha errada
--     (ex.: a lista de quem saiu sem a coluna Motivo) - recusada pelo CONTEUDO, nao pelo titulo de uma coluna;
--   * nota invalida de quem foi cortado por nota tambem e pendente (era um pedido de reinclusao);
--   * a justificativa so e regravada quando mudou; arquivo em windows-1252 compara com a mesma perda (cp1252);
--   * a linha rejeitada devolve so o comeco do #id (o que a pessoa digitou naquela coluna nao volta inteiro).
create or replace function public.ob_cx_apply_review(
  p_round_id uuid,
  p_fase     text,
  p_rows     jsonb,
  p_opcoes   jsonb   default '{}'::jsonb,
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
  v_cp1252 boolean := coalesce(p_opcoes->>'codificacao', '') = 'windows-1252';
  v_confirmo boolean := coalesce((p_opcoes->>'confirmo_remocao_em_massa')::boolean, false);
  v_dec jsonb;
  v_res jsonb;
  v_alter int := 0;
  v_n int;
  v_pend int;
  v_base int;
  v_rem int;
  v_bloq_rem boolean;
  v_massa boolean;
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
  if p_opcoes is null or jsonb_typeof(p_opcoes) <> 'object' then
    raise exception 'opcoes_invalidas: um objeto {codificacao, confirmo_remocao_em_massa}' using errcode = '22023';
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
  select count(*) into v_base from public.ob_cx_round_items where round_id = p_round_id and status in ('pontuado','aprovado');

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
           m.antes as m_antes, m.carimbo as m_carimbo, m.campos as m_campos, m.aplicados as m_aplicados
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
    select v.*,
           coalesce(v.m_antes, jsonb_build_object('nota', v.score, 'justificativa', v.justificativa)) as antes
      from val v
     where v.rejeitada is null
  ), cmp as (
    -- o que voltou x o que saiu (colunas de leitura) e x o que a IA propos (nota/justificativa); em windows-1252 o
    -- esperado passa pela mesma perda do arquivo antes de comparar
    select ok.*,
           array(select k from jsonb_object_keys(ok.campos) k
                  where k not in ('id','nota','justificativa')
                    and ok.valores ? k
                    and public.ob_cx_cell_norm(ok.campos->>k)
                        <> public.ob_cx_cell_norm(case when v_cp1252 then public.ob_cx_cp1252_lossy(ok.valores->>k) else ok.valores->>k end)
                  order by k) as ro_diff,
           (ok.campos ? 'nota' and ok.nota_nova is distinct from (ok.antes->>'nota')::int) as nota_diff,
           (ok.just_nova is not null
             and public.ob_cx_cell_norm(ok.just_nova)
                 <> public.ob_cx_cell_norm(case when v_cp1252 then public.ob_cx_cp1252_lossy(ok.antes->>'justificativa')
                                                else ok.antes->>'justificativa' end)) as just_diff
      from ok
  ), decisao as (
    select c.item_id, c.linha, c.status as status_antes, c.antes,
           -- carimbo MONOTONICO: reincluida fica; editada nunca volta a igual; campos e aplicados acumulam
           case when c.status = 'cortado' or c.m_carimbo = 'reincluida' then 'reincluida'
                when c.m_carimbo = 'editada' or c.nota_diff or c.just_diff or cardinality(c.ro_diff) > 0 then 'editada'
                else 'igual' end as carimbo,
           array(select distinct x from unnest(coalesce(c.m_campos, '{}'::text[])
                   || case when c.nota_diff then array['nota'] else '{}'::text[] end
                   || case when c.just_diff then array['justificativa'] else '{}'::text[] end
                   || c.ro_diff) x order by x) as campos,
           array(select distinct x from unnest(coalesce(c.m_aplicados, '{}'::text[])
                   || case when c.nota_diff then array['nota'] else '{}'::text[] end
                   || case when c.just_diff then array['justificativa'] else '{}'::text[] end) x order by x) as aplicados,
           c.ro_diff,
           c.nota_diff, c.just_diff,
           coalesce(c.nota_nova, c.score) as nota_final,
           -- a justificativa so muda quando mudou (a comparacao normaliza espaco; a gravacao nao precisa)
           case when c.just_diff then c.just_nova else c.justificativa end as just_final
      from cmp c
  ), presentes as (
    -- itens com linha na planilha (aceita OU rejeitada por valor): nao foram removidos
    select distinct v.item_id from val v
     where v.item_id is not null and v.rejeitada in ('nota_invalida','justificativa_vazia','justificativa_longa')
    union
    select d.item_id from decisao d
  ), ausentes as (
    select it.id as item_id, it.status as status_antes,
           coalesce(m.antes, jsonb_build_object('nota', it.score, 'justificativa', it.justificativa)) as antes
      from public.ob_cx_round_items it
      left join public.ob_cx_review_marks m on m.item_id = it.id and m.fase = p_fase
     where it.round_id = p_round_id and it.status in ('pontuado','aprovado')
       and it.id not in (select item_id from presentes)
  )
  select jsonb_build_object(
    'aceitas',   coalesce((select jsonb_agg(to_jsonb(d)) from decisao d), '[]'::jsonb),
    'ausentes',  coalesce((select jsonb_agg(to_jsonb(a)) from ausentes a), '[]'::jsonb),
    'rejeitadas', coalesce((select jsonb_agg(jsonb_build_object(
                     'linha', v.linha,
                     'id', case when v.id_txt ~* '^[0-9a-f]{8}-[0-9a-f-]{27}$' then left(v.id_txt, 8) end,
                     'motivo', v.rejeitada,
                     'detalhe', case when v.rejeitada = 'fora_da_rodada'
                                     then public.ob_cx_motivo_legivel(v.motivo, null) end)
                     order by v.ord)
                   from val v where v.rejeitada is not null), '[]'::jsonb),
    'pendentes', (select count(*) from val v
                   where v.rejeitada in ('nota_invalida','justificativa_vazia','justificativa_longa')
                     and (v.status = 'pontuado' or (v.status = 'cortado' and v.motivo = 'nota_abaixo_do_corte'))),
    'sem_id_valido', (select count(*) from val v where v.rejeitada in ('id_desconhecido','sem_id')),
    'linhas', (select count(*) from lin),
    'na_revisao', (select count(*) from decisao d where d.status_antes in ('pontuado','aprovado')),
    'aceitas_total', (select count(*) from decisao))
  into v_dec;

  if (v_dec->>'aceitas_total')::int = 0 and (v_dec->>'pendentes')::int = 0 then
    raise exception 'planilha_sem_ninguem: nenhuma linha da planilha e de quem esta na revisao desta rodada - arquivo errado, ou ninguem serve (para isso, abortar a rodada)'
      using errcode = '22023';
  end if;
  -- a lista de quem SAIU aplicada como revisao (com ou sem a coluna Motivo): nenhuma linha de quem esta na revisao,
  -- numa rodada que tem gente na revisao - aplicar removeria todos eles (review M5)
  if v_base > 0 and (v_dec->>'na_revisao')::int = 0
     and not exists (select 1 from jsonb_array_elements(v_dec->'rejeitadas') r
                      where r->>'motivo' in ('nota_invalida','justificativa_vazia','justificativa_longa')) then
    raise exception 'planilha_errada: o arquivo nao tem nenhuma das % pessoas que estao na revisao - parece a lista de quem saiu, ou de outra rodada. Para trazer alguem de volta, copie a linha para a planilha da revisao (ou refaca o corte)', v_base
      using errcode = '22023';
  end if;

  v_bloq_rem := (v_dec->>'sem_id_valido')::int > 0;
  v_rem := case when v_bloq_rem then 0 else jsonb_array_length(v_dec->'ausentes') end;
  v_massa := v_rem >= 3 and v_rem * 2 > v_base;
  v_pend := (v_dec->>'pendentes')::int + case when v_bloq_rem then jsonb_array_length(v_dec->'ausentes') else 0 end;

  if v_massa and not v_confirmo and not p_dry_run then
    raise exception 'remocao_em_massa: o arquivo tira % de % pessoas da revisao - confirmar com confirmo_remocao_em_massa', v_rem, v_base
      using errcode = '22023';
  end if;

  -- ---------------------------------------------------------------- gravar
  if not p_dry_run then
    update public.ob_cx_round_items it
       set status = 'aprovado', score = d.nota_final, justificativa = d.just_final,
           motivo = null, motivo_detalhe = null
      from jsonb_to_recordset(v_dec->'aceitas') as d(item_id uuid, nota_final int, just_final text)
     where it.id = d.item_id
       and (it.status, it.score::int, it.justificativa, it.motivo)
           is distinct from ('aprovado', d.nota_final, d.just_final, null::text);
    get diagnostics v_n = row_count;
    v_alter := v_alter + v_n;

    if not v_bloq_rem then
      update public.ob_cx_round_items it
         set status = 'removido', motivo = 'removido_na_' || p_fase, motivo_detalhe = null
        from jsonb_to_recordset(v_dec->'ausentes') as d(item_id uuid)
       where it.id = d.item_id;
      get diagnostics v_n = row_count;
      v_alter := v_alter + v_n;
    end if;

    insert into public.ob_cx_review_marks as m (item_id, round_id, fase, carimbo, campos, aplicados, antes, depois)
    select d.item_id, p_round_id, p_fase, d.carimbo, d.campos, d.aplicados, d.antes,
           jsonb_build_object('nota', d.nota_final, 'justificativa', d.just_final)
      from jsonb_to_recordset(v_dec->'aceitas')
           as d(item_id uuid, carimbo text, campos text[], aplicados text[], antes jsonb, nota_final int, just_final text)
    union all
    select d.item_id, p_round_id, p_fase, 'removida', '{}'::text[], '{}'::text[], d.antes, null
      from jsonb_to_recordset(case when v_bloq_rem then '[]'::jsonb else v_dec->'ausentes' end) as d(item_id uuid, antes jsonb)
    on conflict (item_id, fase) do update
       set carimbo = excluded.carimbo, campos = excluded.campos, aplicados = excluded.aplicados, depois = excluded.depois
     where (m.carimbo, m.campos, m.aplicados, m.depois)
           is distinct from (excluded.carimbo, excluded.campos, excluded.aplicados, excluded.depois);
    get diagnostics v_n = row_count;
    v_alter := v_alter + v_n;
  end if;

  v_fase_nova := case when v_pend = 0 then 'revisao1' else v_round.phase end;

  with arq as (
    select a->>'carimbo' as carimbo from jsonb_array_elements(v_dec->'aceitas') a
  ), rodada as (
    -- o carimbo de cada item da revisao DEPOIS deste import (projetado em dry_run): o deste arquivo, as remocoes
    -- que valem, e o que ja estava gravado para quem nao veio nem saiu agora
    select d->>'carimbo' as carimbo from jsonb_array_elements(v_dec->'aceitas') d
    union all
    select 'removida' from jsonb_array_elements(case when v_bloq_rem then '[]'::jsonb else v_dec->'ausentes' end)
    union all
    select m.carimbo from public.ob_cx_review_marks m
     where m.round_id = p_round_id and m.fase = p_fase
       and m.item_id not in (select (d->>'item_id')::uuid from jsonb_array_elements(v_dec->'aceitas') d)
       and m.item_id not in (select (d->>'item_id')::uuid from jsonb_array_elements(v_dec->'ausentes') d)
  )
  select jsonb_build_object(
    'dry_run',      p_dry_run,
    'round_id',     p_round_id,
    'fase',         p_fase,
    'fase_rodada',  case when p_dry_run then v_round.phase else v_fase_nova end,
    'fase_depois',  v_fase_nova,
    'linhas',       (v_dec->>'linhas')::int,
    'aprovadas',    jsonb_array_length(v_dec->'aceitas'),
    'iguais',       (select count(*) from arq where carimbo = 'igual'),
    'editadas',     (select count(*) from arq where carimbo = 'editada'),
    'reincluidas',  (select count(*) from arq where carimbo = 'reincluida'),
    'removidas',    v_rem,
    'ausentes_com_rejeitadas', case when v_bloq_rem then jsonb_array_length(v_dec->'ausentes') else 0 end,
    'exige_confirmacao', case when v_massa and not v_confirmo then 'remocao_em_massa' end,
    'rejeitadas_total', jsonb_array_length(v_dec->'rejeitadas'),
    'rejeitadas',   (select coalesce(jsonb_agg(x), '[]'::jsonb)
                       from (select x from jsonb_array_elements(v_dec->'rejeitadas') x limit 200) s),
    'pendentes',    v_pend,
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
    -- a META da tarefa, da RODADA: igual / (igual + editada + removida) sobre os carimbos depois deste import (review M3)
    'aprovadas_sem_ajuste_pct',
       (select case when count(*) filter (where carimbo in ('igual','editada','removida')) > 0
                    then round(100.0 * count(*) filter (where carimbo = 'igual')
                               / count(*) filter (where carimbo in ('igual','editada','removida')), 1) end
          from rodada),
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
