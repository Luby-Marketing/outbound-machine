-- 023 parte b: legiveis, linhas da planilha, recut e cp1252

create or replace function public.ob_cx_motivo_legivel(p_motivo text, p_detalhe jsonb)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case p_motivo
    when 'empresa_bloqueada' then 'Empresa na lista de bloqueio'
         || case p_detalhe->>'nivel' when 'dominio' then ' (pelo site da empresa)'
                                     when 'nome' then ' (nome parecido - pode ser homônimo)' else '' end
    when 'opt_out'                  then 'Pediu para não ser contatado'
    when 'ja_abordado_nesta_oferta' then 'Já está nesta oferta por outra rodada'
    when 'sem_empresa'              then 'Perfil sem empresa atual'
    when 'fora_da_rede'             then 'Não é mais conexão'
    when 'perfil_nao_encontrado'    then 'Perfil não encontrado na leitura'
    when 'enriquecimento_falhou'    then 'Não foi possível ler o perfil'
    when 'tentativas_esgotadas'     then 'Não foi possível ler o perfil'
    when 'enriquecimento_cancelado' then 'Leitura do perfil cancelada'
    when 'nota_abaixo_do_corte'     then format('Nota %s, abaixo do corte de %s', p_detalhe->>'nota', p_detalhe->>'corte')
    when 'nota_sem_lastro'          then 'A IA não conseguiu justificar uma nota só com o que o perfil mostra'
    when 'ia_indisponivel'          then 'A IA ficou fora do ar para esta pessoa (5 tentativas sem resposta)'
    when 'removido_na_revisao1'     then 'Tirado por você na revisão 1'
    else p_motivo end;
$$;

create or replace function public.ob_cx_review_row_values(p_round_id uuid)
returns table (item_id uuid, status text, score smallint, nome_ordem text, valores jsonb)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select it.id, it.status, it.score,
         lower(coalesce(nullif(btrim(concat_ws(' ', n.first_name, n.last_name)), ''), it.public_identifier)),
         jsonb_build_object(
           'id',            it.id::text,
           'nome',          nullif(btrim(concat_ws(' ', n.first_name, n.last_name)), ''),
           'cargo',         p.title,
           'empresa',       coalesce(nullif(btrim(c.name), ''), p.company_name),
           'industria',     c.industry,
           'porte',         public.ob_cx_porte(c.employee_count_range, c.employee_count),
           'oferta',        r.offer_snapshot->>'name',
           'nota',          it.score::text,
           'justificativa', it.justificativa,
           'idioma',        r.language,
           'em_campanha',   public.ob_cx_em_campanha_legivel(it.em_campanha),
           'ja_respondeu',  case when it.ja_respondeu then 'sim' end,
           'perfil',        coalesce(n.public_profile_url, 'https://www.linkedin.com/in/' || it.public_identifier),
           'motivo',        case when it.status in ('sem_dado','suprimido','cortado','removido')
                                 then public.ob_cx_motivo_legivel(it.motivo, it.motivo_detalhe)
                                      || case when it.motivo = 'empresa_bloqueada' and nullif(btrim(bc.motivo), '') is not null
                                              then ' - motivo: ' || btrim(bc.motivo) else '' end end)
    from public.ob_cx_round_items it
    join public.ob_cx_rounds r on r.id = it.round_id
    left join public.ob_cx_network n on n.unipile_account_id = r.unipile_account_id and n.public_identifier = it.public_identifier
    left join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
    left join public.ob_cx_companies c on c.company_slug = p.company_slug
    left join public.block_company bc on bc.id::text = it.motivo_detalhe->>'block_company_id'
   where it.round_id = p_round_id;
$$;

create or replace function public.ob_cx_review_rows(p_round_id uuid, p_fase text default 'revisao1', p_lista text default 'revisao')
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_round public.ob_cx_rounds%rowtype;
  v_linhas jsonb;
begin
  if p_fase is distinct from 'revisao1' then
    raise exception 'fase_nao_suportada: so a revisao1 existe por enquanto (veio %)', coalesce(p_fase, 'NULL') using errcode = '22023';
  end if;
  if p_lista is null or p_lista not in ('revisao','fora') then
    raise exception 'lista_invalida: revisao (quem passou) ou fora (quem saiu)' using errcode = '22023';
  end if;
  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if p_lista = 'revisao' and v_round.phase not in ('pontuada','revisao1') then
    raise exception 'fase_invalida: a planilha da revisao 1 sai depois da pontuacao (rodada em %)', v_round.phase
      using errcode = '22023';
  end if;
  if p_lista = 'fora' and v_round.phase in ('criada','abortada') then
    raise exception 'fase_invalida: a rodada em % nao tem lista de quem saiu', v_round.phase using errcode = '22023';
  end if;

  if p_lista = 'revisao' then
    select coalesce(jsonb_agg(v.valores - 'motivo' order by v.score desc nulls last, v.nome_ordem, v.item_id), '[]'::jsonb)
      into v_linhas
      from public.ob_cx_review_row_values(p_round_id) v
     where v.status in ('pontuado','aprovado');
  else
    select coalesce(jsonb_agg(v.valores order by v.valores->>'motivo', v.score desc nulls last, v.nome_ordem, v.item_id), '[]'::jsonb)
      into v_linhas
      from public.ob_cx_review_row_values(p_round_id) v
     where v.status in ('sem_dado','suprimido','cortado','removido');
  end if;

  return jsonb_build_object('round_id', p_round_id, 'fase', p_fase, 'lista', p_lista, 'fase_rodada', v_round.phase,
                            'total', jsonb_array_length(v_linhas), 'linhas', v_linhas, 'corte', v_round.cut_score,
                            -- RF-15: quem saiu, por motivo; e as faixas de nota (o que mostrar quando ninguem passou)
                            'por_motivo', (select coalesce(jsonb_object_agg(x.motivo, x.n), '{}'::jsonb)
                                             from (select motivo, count(*) n from public.ob_cx_round_items
                                                    where round_id = p_round_id and status in ('sem_dado','suprimido','cortado','removido')
                                                    group by motivo) x),
                            'faixas', (select jsonb_build_object('80_100', count(*) filter (where score >= 80),
                                                                 '50_79', count(*) filter (where score between 50 and 79),
                                                                 '0_49', count(*) filter (where score < 50))
                                         from public.ob_cx_round_items where round_id = p_round_id and score is not null));
end;
$$;

-- ----------------------------------------------------------------------------- [023] o corte refeito
-- O corte e SUGESTAO (RF-15, review M4): enquanto a rodada esta 'pontuada', a dona pode trocar o corte sem pagar a nota
-- de novo. Refaz cortado/nota_abaixo_do_corte <-> pontuado pelo corte novo; aprovado/removido (revisao ja feita) nao mexe.
create or replace function public.ob_cx_score_recut(
  p_round_id  uuid,
  p_cut_score integer,
  p_actor     text    default 'ob-cx-ai',
  p_dry_run   boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round public.ob_cx_rounds%rowtype;
  v_actor text := btrim(coalesce(p_actor, ''));
  v_entram int;
  v_saem int;
  v_passam int;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem refaz o corte' using errcode = '22023';
  end if;
  if p_cut_score is null or p_cut_score not between 0 and 100 then
    raise exception 'corte_invalido: o corte e de 0 a 100 (veio %)', coalesce(p_cut_score::text, 'NULL') using errcode = '22023';
  end if;
  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase <> 'pontuada' then
    raise exception 'fase_invalida: o corte so e refeito com a rodada pontuada, antes da revisao (esta em %)', v_round.phase
      using errcode = '22023';
  end if;

  select count(*) filter (where status = 'cortado' and motivo = 'nota_abaixo_do_corte' and score >= p_cut_score),
         count(*) filter (where status = 'pontuado' and score < p_cut_score),
         count(*) filter (where (status = 'pontuado' and score >= p_cut_score)
                             or (status = 'cortado' and motivo = 'nota_abaixo_do_corte' and score >= p_cut_score))
    into v_entram, v_saem, v_passam
    from public.ob_cx_round_items where round_id = p_round_id;

  if not p_dry_run and (v_entram > 0 or v_saem > 0 or v_round.cut_score <> p_cut_score) then
    update public.ob_cx_round_items
       set status = 'pontuado', motivo = null, motivo_detalhe = null
     where round_id = p_round_id and status = 'cortado' and motivo = 'nota_abaixo_do_corte' and score >= p_cut_score;
    update public.ob_cx_round_items
       set status = 'cortado', motivo = 'nota_abaixo_do_corte',
           motivo_detalhe = jsonb_build_object('nota', score, 'corte', p_cut_score)
     where round_id = p_round_id and status = 'pontuado' and score < p_cut_score;
    -- quem segue cortado passa a citar o corte NOVO no motivo
    update public.ob_cx_round_items
       set motivo_detalhe = jsonb_build_object('nota', score, 'corte', p_cut_score)
     where round_id = p_round_id and status = 'cortado' and motivo = 'nota_abaixo_do_corte';
    update public.ob_cx_rounds set cut_score = p_cut_score where id = p_round_id;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'corte_refeito', v_actor,
            jsonb_build_object('corte_antes', v_round.cut_score, 'corte_depois', p_cut_score,
                               'entraram', v_entram, 'sairam', v_saem, 'passam', v_passam));
  end if;
  return jsonb_build_object('dry_run', p_dry_run, 'round_id', p_round_id, 'corte_antes', v_round.cut_score,
                            'corte_depois', p_cut_score, 'entram', v_entram, 'saem', v_saem, 'passam', v_passam);
end;
$$;

-- ----------------------------------------------------------------------------- [023] o Excel "CSV" (windows-1252)
-- O que NAO cabe no cp1252 volta como '?' quando o arquivo e salvo pelo Excel: para COMPARAR, o valor esperado passa
-- pela mesma perda (review m4) - senao todo nome com emoji vira "editada" sem a dona ter mexido.
create or replace function public.ob_cx_cp1252_lossy(p text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  -- a classe e montada com chr() (sem escape no texto: um escape de 4 digitos vira o proprio caractere no envio)
  select regexp_replace(coalesce(p, ''),
    '[^' || chr(1) || '-' || chr(255)
         || chr(8364) || chr(8218) || chr(402) || chr(8222) || chr(8230) || chr(8224) || chr(8225) || chr(710) || chr(8240)
         || chr(352) || chr(8249) || chr(338) || chr(381) || chr(8216) || chr(8217) || chr(8220) || chr(8221) || chr(8226)
         || chr(8211) || chr(8212) || chr(732) || chr(8482) || chr(353) || chr(8250) || chr(339) || chr(382) || chr(376) || ']',
    '?', 'g');
$$;
