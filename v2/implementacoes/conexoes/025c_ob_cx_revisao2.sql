-- =============================================================================
-- 025c_ob_cx_revisao2.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 6.0 (prd-campanha-conexoes), subtarefa 6.4
--
-- A REVISAO 2 (RF-20/21/22): a mesma planilha da revisao 1 com uma coluna por mensagem ("Mensagem 1", "Mensagem 2"...),
-- o dono reescreve o que quiser e devolve; o servidor aplica. As funcoes da 5.0 (ob_cx_review_rows,
-- ob_cx_apply_review) NAO sao tocadas: a edge ob-cx-sheet chama estas duas quando fase = 'revisao2'.
--
--   ob_cx_copy_review_rows   - as linhas: quem tem copy (copy_pronto), por nota, com as colunas da revisao 1 + as
--                              mensagens. Recusa enquanto o copy nao acabou (copy_incompleto).
--   ob_cx_apply_copy_review  - aplica a volta (dry_run DEFAULT true, zero escrita). O TEXTO VOLTA BYTE A BYTE: a
--                              celula da mensagem e comparada e gravada EXATAMENTE como veio do arquivo decodificado -
--                              sem aparar, sem trocar aspa, sem normalizar quebra de linha. Ao aprovar, grava
--                              copy_md5 (md5 por toque dos bytes UTF-8) e copy_aprovado_em: e o md5 que a 9.0 compara
--                              com li_outbox_steps.body_text (contrato CX-27).
--
-- REGRAS DA VOLTA (as da revisao 1 - CX-54 - mais as do texto):
--   * casa pelo #id; linha removida = pessoa removida ('removido_na_revisao2') - mas nao enquanto houver linha com #id
--     desconhecido ou sem #id; remover mais da metade (3+) exige confirmo_remocao_em_massa; arquivo sem ninguem da
--     revisao e planilha_sem_ninguem / planilha_errada;
--   * o texto reescrito pelo dono passa pela MESMA regra de formato do texto da IA (ob_cx_copy_formato: vazio,
--     limite, emoji, hashtag, placeholder, simbolo de formula no inicio). Fora da regra = linha PENDENTE com o motivo e
--     o toque; o texto anterior fica como estava; a fase nao anda. Nunca conserto silencioso;
--   * a regra de LASTRO (nao afirmar o que o perfil nao mostra) NAO se aplica ao texto do dono: quem conhece a conexao
--     e ele. Ela vale para o que a IA escreve (barreira + juiz da ob-cx-ai);
--   * coluna de mensagem ausente no arquivo = linha pendente (mensagem_faltando): sem ela nao ha o que aprovar;
--   * arquivo salvo em windows-1252 (Excel pt-BR) que PERDEU caractere do texto (o que nao existe nessa codificacao
--     vira "?") = linha pendente (codificacao_perdeu_caracteres) - a perda nunca e aprovada como se fosse o texto;
--   * Nota, Justificativa e as outras colunas sao so leitura aqui: mexer nelas conta como ajuste no carimbo e volta em
--     nao_aplicadas;
--   * o carimbo (ob_cx_review_marks, fase 'revisao2') nao regride; "antes"/"depois" guardam o MD5 por toque, nao o
--     texto (o CHECK de 2 KB da tabela e o texto da IA nao precisa ficar duplicado).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) ob_cx_copy_review_rows - a planilha da revisao 2
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_copy_review_rows(p_round_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_round public.ob_cx_rounds%rowtype;
  v_faltam int;
  v_linhas jsonb;
begin
  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase not in ('copy','revisao2') then
    raise exception 'fase_invalida: a planilha da revisao 2 sai depois do copy (rodada em %)', v_round.phase using errcode = '22023';
  end if;
  select count(*) into v_faltam from public.ob_cx_round_items where round_id = p_round_id and status = 'aprovado';
  if v_faltam > 0 then
    raise exception 'copy_incompleto: ainda faltam % pessoa(s) sem mensagem escrita - chamar o copy de novo', v_faltam
      using errcode = '22023';
  end if;

  select coalesce(jsonb_agg((v.valores - 'motivo')
                            || (select coalesce(jsonb_object_agg('mensagem_' || substr(e.key, 2), e.value), '{}'::jsonb)
                                  from jsonb_each(it.copy) e)
                            order by v.score desc nulls last, v.nome_ordem, v.item_id), '[]'::jsonb)
    into v_linhas
    from public.ob_cx_review_row_values(p_round_id) v
    join public.ob_cx_round_items it on it.id = v.item_id
   where v.status = 'copy_pronto';

  return jsonb_build_object('round_id', p_round_id, 'fase', 'revisao2', 'lista', 'revisao', 'fase_rodada', v_round.phase,
                            'toques', v_round.copy_toques, 'limite_caracteres', v_round.copy_char_limit,
                            'total', jsonb_array_length(v_linhas), 'linhas', v_linhas,
                            'por_motivo', (select coalesce(jsonb_object_agg(x.motivo, x.n), '{}'::jsonb)
                                             from (select motivo, count(*) n from public.ob_cx_round_items
                                                    where round_id = p_round_id and status in ('sem_dado','suprimido','cortado','removido')
                                                    group by motivo) x));
end;
$$;

-- -----------------------------------------------------------------------------
-- 2) ob_cx_apply_copy_review - aplica a volta da revisao 2
-- -----------------------------------------------------------------------------
-- p_rows: [{linha, id, campos: {chave: texto}}] como a ob-cx-sheet le o arquivo (mensagem_1..3 + as colunas da
-- revisao 1). p_opcoes: {codificacao, confirmo_remocao_em_massa}.
create or replace function public.ob_cx_apply_copy_review(
  p_round_id uuid,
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
  v_confirmo boolean;
  r record;
  v_it public.ob_cx_round_items%rowtype;
  v_vals jsonb;
  v_mark public.ob_cx_review_marks%rowtype;
  v_id_txt text;
  v_id uuid;
  v_vistos uuid[] := '{}';
  v_presentes uuid[] := '{}';
  v_rej jsonb := '[]'::jsonb;
  v_aceitas jsonb := '[]'::jsonb;
  v_ausentes jsonb := '[]'::jsonb;
  v_pend int := 0;
  v_sem_id int := 0;
  v_base int;
  v_n int;
  v_k text;
  v_cel text;
  v_orig text;
  v_fmt text;
  v_motivo text;
  v_toque int;
  v_nova jsonb;
  v_msg_diff text[];
  v_ro_diff text[];
  v_carimbo text;
  v_campos text[];
  v_aplic text[];
  v_antes jsonb;
  v_rem int;
  v_bloq_rem boolean;
  v_massa boolean;
  v_alter int := 0;
  v_fase_nova text;
  v_res jsonb;
  v_na_revisao int := 0;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem aplica a revisao' using errcode = '22023';
  end if;
  if p_opcoes is null or jsonb_typeof(p_opcoes) <> 'object' then
    raise exception 'opcoes_invalidas: um objeto {codificacao, confirmo_remocao_em_massa}' using errcode = '22023';
  end if;
  v_confirmo := coalesce((p_opcoes->>'confirmo_remocao_em_massa')::boolean, false);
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
  if v_round.phase not in ('copy','revisao2') then
    raise exception 'fase_invalida: a revisao 2 se aplica depois do copy (rodada em %)', v_round.phase using errcode = '22023';
  end if;
  select count(*) into v_n from public.ob_cx_round_items where round_id = p_round_id and status = 'aprovado';
  if v_n > 0 then
    raise exception 'copy_incompleto: ainda faltam % pessoa(s) sem mensagem escrita', v_n using errcode = '22023';
  end if;
  if not p_dry_run then
    perform 1 from public.ob_cx_round_items where round_id = p_round_id and status in ('copy_pronto','removido')
     order by id for update;
  end if;
  select count(*) into v_base from public.ob_cx_round_items where round_id = p_round_id and status = 'copy_pronto';

  -- ---------------------------------------------------------------- a decisao, linha a linha, sem escrever
  for r in
    select e.val, e.ord from jsonb_array_elements(p_rows) with ordinality e(val, ord) order by e.ord
  loop
    v_id_txt := btrim(coalesce(r.val->>'id', ''));
    v_id := case when v_id_txt ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then lower(v_id_txt)::uuid end;
    v_it := null;
    if v_id is not null then
      select * into v_it from public.ob_cx_round_items where id = v_id and round_id = p_round_id;
    end if;
    v_motivo := case when v_id_txt = '' then 'sem_id'
                     when v_it.id is null then 'id_desconhecido'
                     when v_id = any (v_vistos) then 'linha_repetida'
                     when v_it.status = 'removido' then 'ja_removida'
                     when v_it.status <> 'copy_pronto' then 'fora_da_rodada'
                     else null end;
    if v_motivo is not null then
      if v_motivo in ('sem_id','id_desconhecido') then v_sem_id := v_sem_id + 1; end if;
      v_rej := v_rej || jsonb_build_object('linha', r.val->>'linha',
                 'id', case when v_id_txt ~* '^[0-9a-f]{8}-[0-9a-f-]{27}$' then left(v_id_txt, 8) end,
                 'motivo', v_motivo,
                 'detalhe', case when v_motivo = 'fora_da_rodada' then public.ob_cx_motivo_legivel(v_it.motivo, null) end);
      continue;
    end if;
    v_vistos := v_vistos || v_id;
    v_presentes := v_presentes || v_id;
    v_na_revisao := v_na_revisao + 1;

    -- as mensagens: EXATAMENTE como vieram (nenhum btrim, nenhuma normalizacao)
    v_nova := '{}'::jsonb;
    v_msg_diff := '{}';
    v_motivo := null;
    v_toque := null;
    for v_n in 1..v_round.copy_toques loop
      v_k := 'mensagem_' || v_n;
      v_orig := v_it.copy->>('t' || v_n);
      if not ((r.val->'campos') ? v_k) then
        v_motivo := 'mensagem_faltando'; v_toque := v_n; exit;
      end if;
      v_cel := (r.val->'campos')->>v_k;
      if v_cel is distinct from v_orig then
        if v_cp1252 and v_orig is distinct from public.ob_cx_cp1252_lossy(v_orig) then
          v_motivo := 'codificacao_perdeu_caracteres'; v_toque := v_n; exit;
        end if;
        v_fmt := public.ob_cx_copy_formato(v_cel, v_round.copy_char_limit);
        if v_fmt is not null then
          v_motivo := v_fmt; v_toque := v_n; exit;
        end if;
        v_msg_diff := v_msg_diff || v_k;
      end if;
      v_nova := v_nova || jsonb_build_object('t' || v_n, v_cel);
    end loop;
    if v_motivo is not null then
      v_pend := v_pend + 1;
      v_rej := v_rej || jsonb_build_object('linha', r.val->>'linha', 'id', left(v_id::text, 8), 'motivo', v_motivo,
                                           'toque', v_toque, 'pendente', true);
      continue;
    end if;

    -- as colunas so de leitura (inclusive Nota e Justificativa): mexer conta como ajuste e nao e aplicado
    select v.valores into v_vals from public.ob_cx_review_row_values(p_round_id) v where v.item_id = v_id;
    v_ro_diff := array(select k from jsonb_object_keys(r.val->'campos') k
                        where k <> 'id' and k !~ '^mensagem_[1-3]$' and v_vals ? k
                          and public.ob_cx_cell_norm((r.val->'campos')->>k)
                              <> public.ob_cx_cell_norm(case when v_cp1252 then public.ob_cx_cp1252_lossy(v_vals->>k) else v_vals->>k end)
                        order by k);

    select * into v_mark from public.ob_cx_review_marks where item_id = v_id and fase = 'revisao2';
    v_antes := coalesce(v_mark.antes, public.ob_cx_copy_md5(v_it.copy));
    v_carimbo := case when v_mark.carimbo = 'editada' or cardinality(v_msg_diff) > 0 or cardinality(v_ro_diff) > 0
                      then 'editada' else 'igual' end;
    v_campos := array(select distinct x from unnest(coalesce(v_mark.campos, '{}'::text[]) || v_msg_diff || v_ro_diff) x order by x);
    v_aplic := array(select distinct x from unnest(coalesce(v_mark.aplicados, '{}'::text[]) || v_msg_diff) x order by x);
    v_aceitas := v_aceitas || jsonb_build_object('item_id', v_id, 'copy', v_nova, 'carimbo', v_carimbo,
                   'campos', to_jsonb(v_campos), 'aplicados', to_jsonb(v_aplic), 'antes', v_antes,
                   'ro_diff', to_jsonb(v_ro_diff), 'mudou_texto', cardinality(v_msg_diff) > 0);
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object('item_id', it.id,
                    'antes', coalesce(m.antes, public.ob_cx_copy_md5(it.copy))) order by it.id), '[]'::jsonb)
    into v_ausentes
    from public.ob_cx_round_items it
    left join public.ob_cx_review_marks m on m.item_id = it.id and m.fase = 'revisao2'
   where it.round_id = p_round_id and it.status = 'copy_pronto' and it.id <> all (v_presentes);

  if jsonb_array_length(v_aceitas) = 0 and v_pend = 0 then
    raise exception 'planilha_sem_ninguem: nenhuma linha da planilha e de quem esta na revisao 2 desta rodada - arquivo errado, ou ninguem serve (para isso, abortar a rodada)'
      using errcode = '22023';
  end if;
  if v_base > 0 and v_na_revisao = 0 then
    raise exception 'planilha_errada: o arquivo nao tem nenhuma das % pessoas da revisao 2 - parece outra planilha ou outra rodada', v_base
      using errcode = '22023';
  end if;

  v_bloq_rem := v_sem_id > 0;
  v_rem := case when v_bloq_rem then 0 else jsonb_array_length(v_ausentes) end;
  v_massa := v_rem >= 3 and v_rem * 2 > v_base;
  v_pend := v_pend + case when v_bloq_rem then jsonb_array_length(v_ausentes) else 0 end;

  if v_massa and not v_confirmo and not p_dry_run then
    raise exception 'remocao_em_massa: o arquivo tira % de % pessoas da revisao 2 - confirmar com confirmo_remocao_em_massa', v_rem, v_base
      using errcode = '22023';
  end if;

  -- ---------------------------------------------------------------- gravar
  if not p_dry_run then
    -- o texto exato e o md5 dele, juntos (o CHECK copy_md5 = md5(copy) garante que nao descolam)
    update public.ob_cx_round_items it
       set copy = d.copy, copy_md5 = public.ob_cx_copy_md5(d.copy), copy_aprovado_em = now()
      from jsonb_to_recordset(v_aceitas) as d(item_id uuid, copy jsonb)
     where it.id = d.item_id
       and (it.copy is distinct from d.copy or it.copy_md5 is null);
    get diagnostics v_n = row_count;
    v_alter := v_alter + v_n;

    if not v_bloq_rem then
      update public.ob_cx_round_items it
         set status = 'removido', motivo = 'removido_na_revisao2', motivo_detalhe = null,
             copy_md5 = null, copy_aprovado_em = null
        from jsonb_to_recordset(v_ausentes) as d(item_id uuid)
       where it.id = d.item_id;
      get diagnostics v_n = row_count;
      v_alter := v_alter + v_n;
    end if;

    insert into public.ob_cx_review_marks as m (item_id, round_id, fase, carimbo, campos, aplicados, antes, depois)
    select d.item_id, p_round_id, 'revisao2', d.carimbo, d.campos, d.aplicados, d.antes, public.ob_cx_copy_md5(d.copy)
      from jsonb_to_recordset(v_aceitas) as d(item_id uuid, carimbo text, campos text[], aplicados text[], antes jsonb, copy jsonb)
    union all
    select d.item_id, p_round_id, 'revisao2', 'removida', '{}'::text[], '{}'::text[], d.antes, null
      from jsonb_to_recordset(case when v_bloq_rem then '[]'::jsonb else v_ausentes end) as d(item_id uuid, antes jsonb)
    on conflict (item_id, fase) do update
       set carimbo = excluded.carimbo, campos = excluded.campos, aplicados = excluded.aplicados, depois = excluded.depois
     where (m.carimbo, m.campos, m.aplicados, m.depois)
           is distinct from (excluded.carimbo, excluded.campos, excluded.aplicados, excluded.depois);
    get diagnostics v_n = row_count;
    v_alter := v_alter + v_n;
  end if;

  -- sem pendencia, a revisao 2 vale: todo copy_pronto que sobrou esta aprovado (com md5)
  v_fase_nova := case when v_pend = 0 then 'revisao2' else v_round.phase end;

  with rodada as (
    select a->>'carimbo' as carimbo from jsonb_array_elements(v_aceitas) a
    union all
    select 'removida' from jsonb_array_elements(case when v_bloq_rem then '[]'::jsonb else v_ausentes end)
    union all
    select m.carimbo from public.ob_cx_review_marks m
     where m.round_id = p_round_id and m.fase = 'revisao2'
       and m.item_id not in (select (a->>'item_id')::uuid from jsonb_array_elements(v_aceitas) a)
       and m.item_id not in (select (a->>'item_id')::uuid from jsonb_array_elements(v_ausentes) a)
  ), textos as (
    -- o maior texto DEPOIS deste import: o das aceitas + o que fica como estava (linha pendente, ou ausente que nao
    -- sai porque a remocao esta bloqueada) - o limite que a 7.0 grava
    select char_length(t.value) as n
      from jsonb_array_elements(v_aceitas) a, jsonb_each_text(a->'copy') t
    union all
    select char_length(t.value)
      from public.ob_cx_round_items it, jsonb_each_text(it.copy) t
     where it.round_id = p_round_id and it.status = 'copy_pronto'
       and it.id not in (select (a->>'item_id')::uuid from jsonb_array_elements(v_aceitas) a)
       and (v_bloq_rem or it.id not in (select (a->>'item_id')::uuid from jsonb_array_elements(v_ausentes) a))
  )
  select jsonb_build_object(
    'dry_run',      p_dry_run,
    'round_id',     p_round_id,
    'fase',         'revisao2',
    'fase_rodada',  case when p_dry_run then v_round.phase else v_fase_nova end,
    'fase_depois',  v_fase_nova,
    'linhas',       jsonb_array_length(p_rows),
    'aprovadas',    jsonb_array_length(v_aceitas),
    'iguais',       (select count(*) from jsonb_array_elements(v_aceitas) a where a->>'carimbo' = 'igual'),
    'editadas',     (select count(*) from jsonb_array_elements(v_aceitas) a where a->>'carimbo' = 'editada'),
    'textos_reescritos', (select count(*) from jsonb_array_elements(v_aceitas) a, jsonb_array_elements_text(a->'aplicados') x),
    'removidas',    v_rem,
    'ausentes_com_rejeitadas', case when v_bloq_rem then jsonb_array_length(v_ausentes) else 0 end,
    'exige_confirmacao', case when v_massa and not v_confirmo then 'remocao_em_massa' end,
    'rejeitadas_total', jsonb_array_length(v_rej),
    'rejeitadas',   (select coalesce(jsonb_agg(x), '[]'::jsonb)
                       from (select x from jsonb_array_elements(v_rej) x limit 200) s),
    'pendentes',    v_pend,
    'nao_aplicadas', (select coalesce(jsonb_object_agg(k, n), '{}'::jsonb)
                        from (select k, count(*) n
                                from jsonb_array_elements(v_aceitas) a, jsonb_array_elements_text(a->'ro_diff') k
                               group by k) s),
    'toques',       v_round.copy_toques,
    'limite_caracteres', v_round.copy_char_limit,
    'maior_texto',  (select max(n) from textos),
    -- o msg_char_limit que a 7.0 grava (decisao 7 da spec: sempre explicito, ceil(maior x 1,1))
    'msg_char_limit_sugerido', (select ceil(max(n) * 1.1)::int from textos),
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
    values (p_round_id, v_fase_nova, 'revisao2_aplicada', v_actor,
            v_res - 'rejeitadas' - 'dry_run' - 'round_id' - 'fase' - 'fase_rodada' - 'nada_mudou');
  end if;
  -- a invariante da fase: revisao 2 valida = nenhum copy_pronto sem md5
  if not p_dry_run and v_fase_nova = 'revisao2'
     and exists (select 1 from public.ob_cx_round_items where round_id = p_round_id and status = 'copy_pronto' and copy_md5 is null) then
    raise exception 'invariante_revisao2: a rodada % andaria para revisao2 com texto sem md5 de aprovacao', p_round_id
      using errcode = '22023';
  end if;
  return v_res;
end;
$$;

revoke all on function public.ob_cx_copy_review_rows(uuid) from public, anon, authenticated;
revoke all on function public.ob_cx_apply_copy_review(uuid, jsonb, jsonb, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_copy_review_rows(uuid) to service_role;
grant execute on function public.ob_cx_apply_copy_review(uuid, jsonb, jsonb, text, boolean) to service_role;
