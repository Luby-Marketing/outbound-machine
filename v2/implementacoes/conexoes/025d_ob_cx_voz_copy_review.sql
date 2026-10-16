-- =============================================================================
-- 025d_ob_cx_voz_copy_review.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 6.0 (prd-campanha-conexoes) - o REVIEW (06_task_review.md)
--
-- DELTA sobre a 025a/025b/025c (que ficam como foram aplicadas). Os corpos ATUAIS destas 5 funcoes sao os daqui:
--   ob_cx_copy_formato      (m1)  emoji do plano basico (U+231A-231B, 23E9-23F3, 23F8-23FA, 25AA-25AB, 25B6, 25C0,
--                                 25FB-25FE) e invisiveis (U+200B-200F, 202A-202E, 2060-2064, FEFF -> caractere_invalido).
--                                 A edge ob-cx-ai v7 (formatoCopy) tem as MESMAS faixas, na mesma ordem.
--   ob_cx_copy_start        (m6)  nao troca toques/teto com lote em voo (copy_em_voo).
--   ob_cx_copy_apply        (M1)  juiz_indisponivel com TETO proprio (3 -> sem_dado/ia_indisponivel, etapa copy_juiz) e a
--                                 reserva RECUA 5 min (a mesma invocacao nao paga o redator de novo para a pessoa);
--                           (m3)  idempotente por (item, claim): o lote reenviado nao registra a chamada nem conta outra
--                                 tentativa (coluna nova ob_cx_ai_calls.claim_id + indice unico parcial).
--   ob_cx_apply_copy_review (M2)  os valores da planilha calculados UMA vez (era por linha: O(N^2), 28 ms por linha numa
--                                 rodada de 811, passava do statement_timeout de 8 s);
--                           (m2)  a revisao 2 recusa arquivo em windows-1252 (codificacao_nao_suportada).
--   ob_cx_voice_approve     (m4b) trava da conta ANTES de ler o status; update so de rascunho, conferido.
-- So create or replace, coluna e indice novos (o conector do MCP recusa remocao de objeto).
-- =============================================================================

alter table public.ob_cx_ai_calls add column if not exists claim_id uuid;
comment on column public.ob_cx_ai_calls.claim_id is
  'O lote (claim) que pagou a chamada - copy (6.0, review m3). Unico por item: reenviar o mesmo lote nao duplica custo nem tentativa.';
create unique index if not exists uidx_ob_cx_ai_calls_item_claim
  on public.ob_cx_ai_calls (item_id, claim_id) where claim_id is not null;

create or replace function public.ob_cx_copy_formato(p_texto text, p_limite integer)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case
    when p_texto is null or btrim(p_texto, ' ' || chr(9) || chr(13) || chr(10)) = '' then 'mensagem_vazia'
    when p_texto ~ ('[' || chr(1) || '-' || chr(8) || chr(11) || chr(12) || chr(14) || '-' || chr(31) || chr(127)
                        || chr(8203) || '-' || chr(8207) || chr(8234) || '-' || chr(8238) || chr(8288) || '-' || chr(8292)
                        || chr(65279) || ']')
      then 'caractere_invalido'
    when p_texto ~ ('[' || chr(65536) || '-' || chr(1114111) || chr(9728) || '-' || chr(10175)
                        || chr(11008) || '-' || chr(11263) || chr(65024) || '-' || chr(65039) || chr(8205) || chr(8419)
                        || chr(8986) || '-' || chr(8987) || chr(9193) || '-' || chr(9203) || chr(9208) || '-' || chr(9210)
                        || chr(9642) || '-' || chr(9643) || chr(9654) || chr(9664) || chr(9723) || '-' || chr(9726) || ']')
      then 'emoji'
    when p_limite is null or char_length(p_texto) > p_limite then 'mensagem_longa'
    when p_texto ~ '[{}]' or p_texto ~ ('\[[^]' || chr(10) || ']{1,40}\]') then 'placeholder'
    when p_texto ~ ('(^|[ ' || chr(9) || chr(13) || chr(10) || '(])#[^ ' || chr(9) || chr(13) || chr(10) || '#.,;:!?)]')
      then 'hashtag'
    when p_texto ~ ('^[=+@' || chr(9) || chr(13) || '-]') then 'comeca_com_simbolo'
    else null end;
$$;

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
  v_em_voo int;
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
  select count(*) filter (where copy is not null), count(*) filter (where status = 'aprovado'),
         count(*) filter (where status = 'aprovado' and ai_claim_id is not null and ai_claimed_at > now() - interval '5 minutes')
    into v_escritos, v_aprov, v_em_voo
    from public.ob_cx_round_items where round_id = p_round_id;

  if v_round.phase = 'copy' and v_round.copy_toques = p_toques and v_round.copy_char_limit = p_char_limit then
    v_acao := 'nada_mudou';
  elsif v_escritos > 0 then
    raise exception 'copy_ja_comecou: a rodada ja tem % pessoa(s) com texto escrito para % toque(s) e teto de % - os parametros nao mudam depois disso',
      v_escritos, v_round.copy_toques, v_round.copy_char_limit using errcode = '22023';
  elsif v_round.phase = 'copy' and v_em_voo > 0 then
    -- review m6: o lote em voo voltaria escrito para os parametros antigos e cada pessoa pagaria uma tentativa
    raise exception 'copy_em_voo: % pessoa(s) estao sendo escritas agora com os parametros atuais - esperar o lote voltar (ate 5 min)', v_em_voo
      using errcode = '22023';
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
  c_max_juiz constant int := 3;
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
  v_dup int := 0;
  v_juiz int;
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
      -- review m3: o MESMO lote reenviado (o 1o apply gravou e a resposta se perdeu) nao registra a chamada de novo nem
      -- conta outra tentativa - a chamada paga deste item neste claim ja esta em ob_cx_ai_calls
      if exists (select 1 from public.ob_cx_ai_calls a where a.item_id = r.item_id and a.claim_id = p_claim_id) then
        v_dup := v_dup + 1;
        continue;
      end if;
      v_cobrado := ceil(r.cost_usd * 10000) / 10000;
      v_gasto := v_gasto + v_cobrado;
      v_pagas := v_pagas + 1;
      if not p_dry_run then
        insert into public.ob_cx_ai_calls (round_id, purpose, model, tokens_in, tokens_out, cost_usd, cost_usd_exato,
                                           actor, item_id, resultado, motivo, custo_estimado, claim_id)
        values (p_round_id, 'copy', btrim(r.model), r.tokens_in, r.tokens_out, v_cobrado, r.cost_usd,
                v_actor, r.item_id, v_res, case when v_res = 'ok' then null else v_mot end, coalesce(r.custo_estimado, false),
                p_claim_id);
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
    elsif v_mot = 'juiz_indisponivel' then
      -- review M1: o juiz que nao da veredito legivel nao e tentativa DA PESSOA, mas paga o redator a cada volta. Teto
      -- proprio (3) e a reserva RECUA 5 min (a mesma invocacao nao paga a pessoa de novo no lote seguinte)
      v_ssu := v_ssu + 1;
      select count(*) into v_juiz
        from public.ob_cx_ai_calls a
       where a.item_id = r.item_id and a.purpose = 'copy' and a.motivo = 'juiz_indisponivel';
      if p_dry_run then v_juiz := v_juiz + 1; end if;
      if v_juiz >= c_max_juiz then
        v_esg := v_esg + 1;
        if not p_dry_run then
          update public.ob_cx_round_items
             set status = 'sem_dado', motivo = 'ia_indisponivel',
                 motivo_detalhe = jsonb_build_object('etapa', 'copy_juiz', 'vezes', v_juiz),
                 ai_claim_id = null, ai_claimed_at = null
           where id = r.item_id;
        end if;
      elsif not p_dry_run then
        update public.ob_cx_round_items set ai_claimed_at = now() where id = r.item_id;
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
                               'recusados_no_banco_detalhe', v_banco_det, 'ja_registrados', v_dup,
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
                                                                     or (motivo = 'ia_indisponivel' and motivo_detalhe->>'etapa' in ('copy','copy_juiz')))
                                                              group by motivo) x),
                                 'custo_copy_usd', (select coalesce(sum(cost_usd), 0) from public.ob_cx_ai_calls
                                                     where round_id = p_round_id and purpose = 'copy')));
    end if;
  end if;

  return jsonb_build_object(
    'dry_run', p_dry_run, 'round_id', p_round_id,
    'escritos', v_ok, 'reprovados', v_repr, 'sem_saida_util', v_ssu, 'liberados', v_lib,
    'esgotados', v_esg, 'claim_perdido', v_perd, 'recusados_no_banco', v_banco,
    'recusados_no_banco_detalhe', v_banco_det, 'ja_registrados', v_dup, 'chamadas_pagas', v_pagas,
    'custo_usd', v_gasto, 'motivos', v_motivos, 'restantes', v_restantes, 'em_voo', v_em_voo, 'concluiu', v_concluiu);
end;
$$;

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
  v_confirmo boolean;
  r record;
  v_it public.ob_cx_round_items%rowtype;
  v_vals jsonb;
  v_vals_todos jsonb;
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
  -- review m2: em windows-1252 o que o dono DIGITA fora do codigo de pagina ja chega como "?" (o emoji vira um caractere
  -- que passa na regra) - e a perda nao se distingue do texto. A revisao 2 so aceita UTF-8 (o Google Sheets baixa assim).
  if coalesce(p_opcoes->>'codificacao', '') = 'windows-1252' then
    raise exception 'codificacao_nao_suportada: a planilha das mensagens voltou em windows-1252 (Excel "CSV"), que troca o que nao cabe nele por "?" - salvar como "CSV UTF-8" ou baixar do Google Sheets'
      using errcode = '22023';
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
  -- review M2: os valores da planilha da rodada, UMA vez (por linha, dava O(N^2) e passava do statement_timeout)
  select coalesce(jsonb_object_agg(v.item_id::text, v.valores), '{}'::jsonb) into v_vals_todos
    from public.ob_cx_review_row_values(p_round_id) v where v.status = 'copy_pronto';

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
    v_vals := v_vals_todos -> v_id::text;
    v_ro_diff := array(select k from jsonb_object_keys(r.val->'campos') k
                        where k <> 'id' and k !~ '^mensagem_[1-3]$' and v_vals ? k
                          and public.ob_cx_cell_norm((r.val->'campos')->>k)
                              <> public.ob_cx_cell_norm(v_vals->>k)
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

create or replace function public.ob_cx_voice_approve(
  p_voice_id uuid,
  p_round_id uuid,
  p_by       text,
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_by text := btrim(coalesce(p_by, ''));
  v_voz public.ob_cx_voices%rowtype;
  v_round public.ob_cx_rounds%rowtype;
  v_antigo uuid;
  v_conta text;
  v_n int;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_by = '' then
    raise exception 'aprovador_obrigatorio: diga quem aprovou o cartao (o dono da rede disse "sim")' using errcode = '22023';
  end if;
  -- review m4b: TRAVA da conta antes de ler o status (um voice_save concorrente arquiva o rascunho entre a leitura e o
  -- update); e o cartao relido com for update
  select unipile_account_id into v_conta from public.ob_cx_voices where id = p_voice_id;
  if not found then
    raise exception 'cartao_inexistente: nao ha cartao %', p_voice_id using errcode = '22023';
  end if;
  if not p_dry_run then
    perform pg_advisory_xact_lock(hashtext('ob_cx_voice:' || v_conta));
    select * into v_voz from public.ob_cx_voices where id = p_voice_id for update;
  else
    select * into v_voz from public.ob_cx_voices where id = p_voice_id;
  end if;
  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.unipile_account_id <> v_voz.unipile_account_id then
    raise exception 'cartao_de_outra_conta: o cartao % e de outra conta, nao da conta da rodada', p_voice_id using errcode = '22023';
  end if;
  if v_voz.status <> 'rascunho' then
    raise exception 'cartao_nao_e_rascunho: so um rascunho e aprovado (o cartao % esta %)', p_voice_id, v_voz.status
      using errcode = '22023';
  end if;

  select id into v_antigo from public.ob_cx_voices
   where unipile_account_id = v_voz.unipile_account_id and status = 'aprovado';

  if not p_dry_run then
    update public.ob_cx_voices set status = 'arquivado' where id = v_antigo;
    update public.ob_cx_voices set status = 'aprovado', approved_at = now(), approved_by = v_by
     where id = p_voice_id and status = 'rascunho';
    get diagnostics v_n = row_count;
    if v_n <> 1 then
      raise exception 'cartao_nao_e_rascunho: o cartao % deixou de ser rascunho durante a aprovacao', p_voice_id using errcode = '22023';
    end if;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'voz_aprovada', v_by,
            jsonb_build_object('voice_id', p_voice_id, 'aprovado_anterior_arquivado', v_antigo));
  end if;

  return jsonb_build_object('dry_run', p_dry_run, 'voice_id', p_voice_id, 'status', 'aprovado', 'aprovado_por', v_by,
                            'aprovado_anterior_arquivado', v_antigo);
end;
$$;
