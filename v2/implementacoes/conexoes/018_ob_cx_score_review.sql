-- =============================================================================
-- 018_ob_cx_score_review.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 5.0 (prd-campanha-conexoes)
--
-- A REVISAO 1: a IA pontua quem sobreviveu a triagem, o corte por nota acontece AQUI (decisao
-- 21), a planilha sai, volta ajustada e o servidor a aplica. Nenhuma fase avanca sem o "sim"
-- (RF-22): a skill chama ob_cx_apply_review com dry_run=true, mostra os numeros e so entao grava.
--
--   ob_cx_pessoa             - o que o modelo ve de uma pessoa (o enriquecimento; sem nome/e-mail/post)
--   ob_cx_score_universo     - as empresas que aparecem na rodada (a barreira reprova empresa de OUTRO perfil)
--   ob_cx_score_claim        - reserva um lote de itens para pontuar (lease de 5 min, skip locked)
--   ob_cx_score_apply        - grava o resultado do lote: custo por chamada, nota ou volta a fila
--   ob_cx_score_finish       - sem ninguem a pontuar: aplica o cut_score e anda para 'pontuada'
--   ob_cx_motivo_legivel     - o motivo de saida em portugues para o usuario
--   ob_cx_review_row_values  - OS VALORES DA PLANILHA por item: fonte unica da ida (export) e da
--                              comparacao da volta (import)
--   ob_cx_review_rows        - as linhas da planilha: 'revisao' (quem passou) ou 'fora' (RF-15)
--   ob_cx_apply_review       - aplica a planilha que voltou (dry_run DEFAULT true) + o carimbo
--   ob_cx_sheet_file_*       - o registro dos arquivos no Storage (LGPD: provar a purga)
--
-- O QUE MUDA NAS TABELAS (todas da feature; nada vivo do motor e tocado):
--   ob_cx_ai_calls     + item_id, resultado, motivo, custo_estimado  (o custo POR CHAMADA e POR
--                        PESSOA - CX-27; as tentativas pagas de cada um saem daqui)
--   ob_cx_round_items  + ai_claim_id, ai_claimed_at                  (a reserva do lote)
--   ob_cx_review_marks   (nova) o carimbo igual/editada/removida/reincluida por item e por revisao
--                        (CX-27) - e por ele que a meta ">= 60% aprovadas sem ajuste" e MEDIDA
--   ob_cx_sheet_files    (nova) cada planilha gerada e cada upload, com quando foi importado e
--                        purgado do Storage
--
-- ESTADO ATUAL = a 018 aplicada (ob_cx_score_review_v1) + 019 + 022 + 023 (o review). Para conferir o aplicado,
-- compare cada delta com o seu arquivo; este arquivo e o retrato, nao uma migration a reaplicar.
--
-- REGRAS QUE ESTE ARQUIVO FIXA (contratos CX-49..CX-56 no README):
--   * nota contra o offer_snapshot DA RODADA (a claim devolve o snapshot, nunca o catalogo);
--   * texto reprovado pela barreira VOLTA A FILA; no maximo 3 tentativas PAGAS por pessoa, depois
--     ela sai como sem_dado/'nota_sem_lastro' - nunca texto inventado, nunca laco pagando o mesmo erro;
--   * erro transitorio (429, 5xx, silencio) nao conta tentativa: a reserva e so devolvida;
--   * o corte e >= cut_score passa (a borda passa) e e SUGESTAO: na volta da planilha, uma linha
--     cortada POR NOTA que o usuario traz de volta e reincluida; suprimido/sem_dado nunca;
--   * linha removida = pessoa removida; #id desconhecido = linha rejeitada com motivo, o resto e
--     aplicado; removida nao reabre; reimportar a mesma planilha nao muda nada;
--   * na volta so Nota e Justificativa sao aplicadas; mexer em coluna de leitura (cargo, empresa...)
--     conta como ajuste no carimbo e e DEVOLVIDO como "nao aplicado" - nunca conserto silencioso.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) Colunas novas
-- -----------------------------------------------------------------------------
alter table public.ob_cx_ai_calls add column if not exists item_id uuid;
alter table public.ob_cx_ai_calls add column if not exists resultado text;
alter table public.ob_cx_ai_calls add column if not exists motivo text;
alter table public.ob_cx_ai_calls add column if not exists custo_estimado boolean not null default false;
alter table public.ob_cx_ai_calls add constraint ob_cx_ai_calls_item_id_fkey
  foreign key (item_id) references public.ob_cx_round_items (id) on delete set null;
alter table public.ob_cx_ai_calls add constraint ob_cx_ai_calls_resultado_check
  check (resultado is null or resultado in ('ok','reprovado','sem_saida_util'));
alter table public.ob_cx_ai_calls add constraint ob_cx_ai_calls_motivo_check
  check (motivo is null or (motivo ~ '^[a-z0-9_]+$' and char_length(motivo) <= 60));
create index if not exists idx_ob_cx_ai_calls_item on public.ob_cx_ai_calls (item_id, purpose) where item_id is not null;
comment on column public.ob_cx_ai_calls.item_id is
  'A pessoa da chamada (5.0+). As tentativas PAGAS de um item sao as linhas com resultado reprovado/sem_saida_util, '
  'menos saida_cortada e juiz_indisponivel (configuracao, nao a pessoa - 022/023).';
comment on column public.ob_cx_ai_calls.custo_estimado is
  'true quando o OpenRouter nao devolveu usage.cost e o custo foi estimado PARA CIMA (preco teto) - nunca zero.';

alter table public.ob_cx_round_items add column if not exists ai_claim_id uuid;
alter table public.ob_cx_round_items add column if not exists ai_claimed_at timestamptz;
alter table public.ob_cx_round_items add constraint ob_cx_round_items_ai_claim_check
  check ((ai_claim_id is null) = (ai_claimed_at is null));
alter table public.ob_cx_round_items add column if not exists ai_liberacoes smallint not null default 0;
alter table public.ob_cx_round_items add constraint ob_cx_round_items_ai_liberacoes_check check (ai_liberacoes >= 0);
comment on column public.ob_cx_round_items.ai_liberacoes is
  'Quantas vezes a nota desta pessoa voltou por erro passageiro SEM custo (429, 5xx, rede). Na 5a, sem_dado/ia_indisponivel (023).';
comment on column public.ob_cx_round_items.ai_claim_id is
  'Reserva do item por um lote da ob-cx-ai (ob_cx_score_claim). Vale 5 min; depois o item volta a fila.';

-- -----------------------------------------------------------------------------
-- 2) ob_cx_review_marks - o carimbo da volta (CX-27)
-- -----------------------------------------------------------------------------
create table if not exists public.ob_cx_review_marks (
  item_id    uuid        not null,
  round_id   uuid        not null,
  fase       text        not null,
  carimbo    text        not null,
  campos     text[]      not null default '{}',
  aplicados  text[]      not null default '{}',
  antes      jsonb       not null,
  depois     jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint ob_cx_review_marks_pkey primary key (item_id, fase),
  constraint ob_cx_review_marks_item_id_fkey
    foreign key (item_id) references public.ob_cx_round_items (id) on delete cascade,
  constraint ob_cx_review_marks_round_id_fkey
    foreign key (round_id) references public.ob_cx_rounds (id) on delete cascade,
  constraint ob_cx_review_marks_fase_check check (fase in ('revisao1','revisao2')),
  constraint ob_cx_review_marks_carimbo_check check (carimbo in ('igual','editada','removida','reincluida')),
  constraint ob_cx_review_marks_campos_check check (aplicados <@ campos),
  constraint ob_cx_review_marks_antes_check
    check (jsonb_typeof(antes) = 'object' and char_length(antes::text) <= 2048),
  constraint ob_cx_review_marks_depois_check
    check (depois is null or (jsonb_typeof(depois) = 'object' and char_length(depois::text) <= 2048)),
  constraint ob_cx_review_marks_removida_check check ((carimbo = 'removida') = (depois is null))
);
create index if not exists idx_ob_cx_review_marks_round on public.ob_cx_review_marks (round_id, fase);
-- (tabela nova: sem "drop trigger if exists" - o conector do MCP recusa migration com DROP)
create trigger ob_cx_review_marks_moddatetime before update on public.ob_cx_review_marks
  for each row execute function extensions.moddatetime (updated_at);

comment on table public.ob_cx_review_marks is
  'O que mudou na volta de cada planilha, por item e por revisao (CX-27): igual, editada (campos = as colunas '
  'que vieram diferentes; aplicados = as que valeram), removida ou reincluida (cortada por nota e trazida de '
  'volta). "antes" e o que a IA propos (fixado no PRIMEIRO import, nao muda nos seguintes); "depois" e o que '
  'voltou. A meta ">= 60% aprovadas sem ajuste" = igual / (igual + editada + removida). Escrita SO por '
  'ob_cx_apply_review.';

-- -----------------------------------------------------------------------------
-- 3) ob_cx_sheet_files - os arquivos no Storage (LGPD)
-- -----------------------------------------------------------------------------
create table if not exists public.ob_cx_sheet_files (
  id            uuid        not null default gen_random_uuid(),
  round_id      uuid        not null,
  fase          text        not null,
  kind          text        not null,
  lista         text,
  storage_path  text        not null,
  linhas        integer,
  actor         text        not null,
  created_at    timestamptz not null default now(),
  imported_at   timestamptz,
  import_result jsonb,
  purged_at     timestamptz,
  constraint ob_cx_sheet_files_pkey primary key (id),
  constraint ob_cx_sheet_files_storage_path_key unique (storage_path),
  constraint ob_cx_sheet_files_round_id_fkey
    foreign key (round_id) references public.ob_cx_rounds (id) on delete cascade,
  constraint ob_cx_sheet_files_fase_check check (fase in ('revisao1','revisao2')),
  constraint ob_cx_sheet_files_kind_check check (kind in ('export','upload')),
  constraint ob_cx_sheet_files_lista_check
    check ((kind = 'export' and lista in ('revisao','fora')) or (kind = 'upload' and lista is null)),
  constraint ob_cx_sheet_files_path_check
    check (storage_path ~ ('^conexoes/' || round_id::text || '/[a-z0-9][a-z0-9_.-]{0,120}\.csv$')),
  constraint ob_cx_sheet_files_linhas_check check (linhas is null or linhas >= 0),
  constraint ob_cx_sheet_files_actor_check check (char_length(btrim(actor)) between 1 and 60),
  constraint ob_cx_sheet_files_import_check check (imported_at is null or kind = 'upload'),
  constraint ob_cx_sheet_files_result_check
    check (import_result is null or (jsonb_typeof(import_result) = 'object' and char_length(import_result::text) <= 4096))
);
create index if not exists idx_ob_cx_sheet_files_round on public.ob_cx_sheet_files (round_id, fase) where purged_at is null;

comment on table public.ob_cx_sheet_files is
  'Cada planilha gerada (export) e cada arquivo devolvido (upload) no bucket lead-imports, em '
  'conexoes/<round>/. A planilha nao e o lugar onde o dado mora: depois do import real o upload e as '
  'exportacoes daquela fase sao apagados do Storage (purged_at); arquivo com mais de 24 h tambem. '
  'Apagar a rodada apaga estas linhas, NAO o objeto no Storage - purgar antes.';

-- -----------------------------------------------------------------------------
-- 4) RLS e privilegios (padrao da 004 + CX-24)
-- -----------------------------------------------------------------------------
alter table public.ob_cx_review_marks enable row level security;
alter table public.ob_cx_sheet_files  enable row level security;
revoke all on public.ob_cx_review_marks, public.ob_cx_sheet_files from anon, public;
revoke insert, update, delete, truncate, references, trigger, maintain
  on public.ob_cx_review_marks, public.ob_cx_sheet_files from authenticated;
grant select on public.ob_cx_review_marks, public.ob_cx_sheet_files to authenticated;
create policy team_read on public.ob_cx_review_marks
  for select to authenticated using ((select public.is_luby_team()));
create policy team_read on public.ob_cx_sheet_files
  for select to authenticated using ((select public.is_luby_team()));

-- -----------------------------------------------------------------------------
-- 5) ob_cx_pessoa - o que o modelo ve
-- -----------------------------------------------------------------------------
-- So o enriquecimento (o que "o perfil mostrou", RF-12) e a headline da lista. NADA de nome,
-- e-mail, foto, post (RF-09), nem as marcas em_campanha/ja_respondeu (nao dizem nada da aderencia).
-- O porte vai com a palavra "funcionarios": "11-50" puro vira DATA no Google Sheets.
create or replace function public.ob_cx_porte(p_range text, p_count integer)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case when nullif(btrim(p_range), '') is not null then btrim(p_range) || ' funcionários'
              when p_count is not null then p_count::text || ' funcionários' end;
$$;

create or replace function public.ob_cx_pessoa(p_account text, p_public_identifier text)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select jsonb_strip_nulls(jsonb_build_object(
           'headline',      n.headline,
           'cargo',         p.title,
           'empresa_atual', p.company_name,
           'localidade',    p.location,
           'experiencia',   (select jsonb_agg(e - 'empresa_slug' order by o)
                               from jsonb_array_elements(coalesce(p.experience, '[]')) with ordinality x(e, o)),
           'formacao',      p.education,
           'competencias',  p.skills,
           'empresa',       nullif(jsonb_strip_nulls(jsonb_build_object(
                              'nome',      c.name,
                              'industria', c.industry,
                              'porte',     public.ob_cx_porte(c.employee_count_range, c.employee_count),
                              'sede',      c.hq_location,
                              'site',      c.website)), '{}'::jsonb)))
    from (select p_public_identifier as pi) k
    left join public.ob_cx_network  n on n.unipile_account_id = p_account and n.public_identifier = k.pi
    left join public.ob_cx_profiles p on p.public_identifier = k.pi
    left join public.ob_cx_companies c on c.company_slug = p.company_slug;
$$;


-- As empresas que aparecem na rodada (perfil, pagina e experiencias): a barreira reprova uma
-- justificativa que cita empresa de OUTRO perfil (RF-12: "so afirma o que o enriquecimento mostrou").
create or replace function public.ob_cx_score_universo(p_round_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(jsonb_agg(distinct nome), '[]'::jsonb)
    from (select btrim(p.company_name) as nome
            from public.ob_cx_round_items it join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
           where it.round_id = p_round_id
          union
          select btrim(c.name)
            from public.ob_cx_round_items it join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
            join public.ob_cx_companies c on c.company_slug = p.company_slug
           where it.round_id = p_round_id
          union
          select btrim(e->>'empresa')
            from public.ob_cx_round_items it join public.ob_cx_profiles p on p.public_identifier = it.public_identifier,
                 jsonb_array_elements(coalesce(p.experience, '[]')) e
           where it.round_id = p_round_id) u
   where char_length(coalesce(nome, '')) between 2 and 200;
$$;

-- -----------------------------------------------------------------------------
-- 6) ob_cx_score_claim - reserva um lote
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- 7) ob_cx_score_apply - grava o resultado de um lote
-- -----------------------------------------------------------------------------
-- p_results: [{item_id, resultado: ok|reprovado|sem_saida_util|liberado, motivo, nota, justificativa,
--              model, tokens_in, tokens_out, cost_usd, custo_estimado}]
--   ok             -> pontuado, com nota e justificativa (a barreira da edge ja passou)
--   reprovado      -> a barreira reprovou o texto: volta a fila (tentativa paga)
--   sem_saida_util -> o modelo nao devolveu nada aproveitavel: volta a fila (tentativa paga)
--   liberado       -> erro transitorio, sem custo: so devolve a reserva (nao conta tentativa)
-- Toda chamada PAGA e registrada, mesmo se a reserva ja tiver expirado (claim_perdido): o dinheiro
-- foi gasto. Na 3a tentativa paga sem nota, a pessoa sai: sem_dado/'nota_sem_lastro'.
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

-- -----------------------------------------------------------------------------
-- 8) ob_cx_score_finish - o corte por nota (decisao 21) e a fase 'pontuada'
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- 9) Os valores da planilha - fonte UNICA da ida e da volta
-- -----------------------------------------------------------------------------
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

-- Estado da matricula em portugues (a mesma definicao de "em andamento" do CX-43).
create or replace function public.ob_cx_em_campanha_legivel(p_em_campanha jsonb)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select nullif(string_agg(
           coalesce(e->>'campanha', 'campanha sem nome') || ' ('
           || case when e->>'status_campanha' = 'paused' then 'campanha pausada'
                   when e->>'status_matricula' = 'paused_sender' then 'remetente pausado'
                   when e->>'status_matricula' = 'error' then 'com erro'
                   else 'em andamento' end || ')',
           ' | ' order by e->>'campanha'), '')
    from jsonb_array_elements(case when jsonb_typeof(p_em_campanha) = 'array' then p_em_campanha else '[]'::jsonb end) e;
$$;

-- Uma linha por item da rodada (qualquer status), com TODAS as colunas da planilha como texto.
-- Chaves internas (a edge e dona dos titulos): id, nome, cargo, empresa, industria, porte, oferta,
-- nota, justificativa, idioma, em_campanha, ja_respondeu, perfil, motivo.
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

-- As linhas da planilha. 'revisao': quem passou (pontuado) ou ja aprovado, por nota. 'fora': a lista
-- nominal dos que sairam, com o motivo (RF-15, segunda metade) - triagem, corte por nota e remocao.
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

-- Normalizacao de celula para COMPARAR (nunca para gravar): apara, tira o apostrofo que a
-- exportacao poe na frente de = + - @ (defesa contra formula), junta espacos.
create or replace function public.ob_cx_cell_norm(p text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select regexp_replace(regexp_replace(btrim(coalesce(p, '')), '^''([=+@-])', '\1'), '\s+', ' ', 'g');
$$;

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

-- -----------------------------------------------------------------------------
-- 11) O registro dos arquivos no Storage
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_sheet_file_register(
  p_round_id uuid, p_fase text, p_kind text, p_lista text, p_path text, p_linhas integer, p_actor text
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_id uuid;
begin
  if not exists (select 1 from public.ob_cx_rounds where id = p_round_id) then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  begin
    insert into public.ob_cx_sheet_files (round_id, fase, kind, lista, storage_path, linhas, actor)
    values (p_round_id, p_fase, p_kind, p_lista, p_path, p_linhas, btrim(coalesce(p_actor, '')))
    returning id into v_id;
  exception when check_violation or unique_violation then
    raise exception 'arquivo_invalido: % (%)', sqlerrm, p_path using errcode = '22023';
  end;
  return jsonb_build_object('id', v_id, 'storage_path', p_path);
end;
$$;

create or replace function public.ob_cx_sheet_file_get(p_round_id uuid, p_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select to_jsonb(f) - 'import_result'
    from public.ob_cx_sheet_files f
   where f.id = p_id and f.round_id = p_round_id;
$$;

-- Marca importado (p_result nao nulo) e/ou purgado (p_purged). Purgar so se marca depois que o
-- Storage confirmou a remocao - o registro nunca diz "apagado" sem ter apagado.
create or replace function public.ob_cx_sheet_file_done(p_paths text[], p_result jsonb, p_purged boolean)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_n int;
begin
  update public.ob_cx_sheet_files
     set imported_at   = case when p_result is not null and kind = 'upload' then coalesce(imported_at, now()) else imported_at end,
         import_result = case when p_result is not null and kind = 'upload' then p_result else import_result end,
         purged_at     = case when p_purged then coalesce(purged_at, now()) else purged_at end
   where storage_path = any (p_paths);
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;

-- O que apagar do Storage de UMA rodada: (a) depois de um import real da fase, o upload importado e as exportacoes
-- daquela fase; (b) sempre, todo arquivo registrado com mais de 24 h; (c) objeto ORFAO na pasta da rodada - sem registro,
-- ou com o registro ja purgado (ex.: um 2o PUT na URL de upload depois do import - review m1).
create or replace function public.ob_cx_sheet_files_to_purge(p_round_id uuid, p_fase text, p_apos_import boolean)
returns text[]
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(array_agg(distinct x.path), '{}'::text[])
    from (select f.storage_path as path
            from public.ob_cx_sheet_files f
           where f.round_id = p_round_id and f.purged_at is null
             and (f.created_at < now() - interval '24 hours'
                  or (p_apos_import and f.fase = p_fase and (f.kind = 'export' or f.imported_at is not null)))
          union
          select o.name
            from storage.objects o
           where o.bucket_id = 'lead-imports' and o.name like 'conexoes/' || p_round_id::text || '/%'
             and not exists (select 1 from public.ob_cx_sheet_files f where f.storage_path = o.name and f.purged_at is null)) x;
$$;

-- O mesmo, para TODAS as rodadas (o cron diario): registrado com mais de 24 h, e orfao com mais de 1 h (um upload em
-- voo tem registro aberto; um orfao novo pode ser o PUT de agora).
create or replace function public.ob_cx_sheet_files_to_purge_all()
returns text[]
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(array_agg(distinct x.path), '{}'::text[])
    from (select f.storage_path as path
            from public.ob_cx_sheet_files f
           where f.purged_at is null and f.created_at < now() - interval '24 hours'
          union
          select o.name
            from storage.objects o
           where o.bucket_id = 'lead-imports' and o.name like 'conexoes/%' and o.created_at < now() - interval '1 hour'
             and not exists (select 1 from public.ob_cx_sheet_files f where f.storage_path = o.name and f.purged_at is null)) x;
$$;

-- O cron da purga: so chama a edge (ob-cx-sheet {action:"purge"}) quando ha o que apagar. Mesmo padrao do 010 -
-- LI_PUSH_SECRET lido do Vault aqui, secret_lookup_failed (transitorio) x secret_ausente (configuracao).
create or replace function public.ob_cx_sheet_purge_kick(p_secret_name text default 'LI_PUSH_SECRET')
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_secret text;
  v_req    bigint;
  v_n      int;
begin
  if p_secret_name is distinct from 'LI_PUSH_SECRET' and coalesce(p_secret_name, '') !~ '^t023-ausente-' then
    raise exception 'segredo_invalido: a purga so usa o LI_PUSH_SECRET' using errcode = '22023';
  end if;
  v_n := cardinality(public.ob_cx_sheet_files_to_purge_all());
  if v_n = 0 then
    return jsonb_build_object('chamado', false, 'motivo', 'nada_a_apagar');
  end if;
  begin
    select decrypted_secret into v_secret from vault.decrypted_secrets where name = p_secret_name limit 1;
  exception when others then
    raise exception 'secret_lookup_failed: a leitura do Vault falhou (%) - transitorio, o proximo dia tenta de novo', sqlstate
      using errcode = '22023';
  end;
  if coalesce(v_secret, '') = '' then
    raise exception 'secret_ausente: % nao esta no Vault - cadastrar (configuracao)', p_secret_name using errcode = '22023';
  end if;
  select net.http_post(
           url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-cx-sheet',
           headers := jsonb_build_object('Content-Type', 'application/json', 'x-li-secret', v_secret),
           body := '{"action": "purge"}'::jsonb,
           timeout_milliseconds := 60000)
    into v_req;
  return jsonb_build_object('chamado', true, 'arquivos', v_n, 'request_id', v_req);
end;
$$;

comment on function public.ob_cx_sheet_purge_kick(text) is
  'O que o cron ob_cx_sheet_purge chama (diario): so faz net.http_post -> ob-cx-sheet {action:"purge"} quando ha '
  'planilha a apagar (ob_cx_sheet_files_to_purge_all). LGPD: a planilha nominal nao fica no Storage de rodada abandonada.';

-- -----------------------------------------------------------------------------
-- 12) Privilegios das funcoes
-- -----------------------------------------------------------------------------
revoke all on function public.ob_cx_pessoa(text, text) from public, anon, authenticated;
revoke all on function public.ob_cx_porte(text, integer) from public, anon, authenticated;
revoke all on function public.ob_cx_score_universo(uuid) from public, anon, authenticated;
revoke all on function public.ob_cx_score_claim(uuid, integer, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_score_apply(uuid, uuid, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_score_finish(uuid, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_motivo_legivel(text, jsonb) from public, anon, authenticated;
revoke all on function public.ob_cx_em_campanha_legivel(jsonb) from public, anon, authenticated;
revoke all on function public.ob_cx_review_row_values(uuid) from public, anon, authenticated;
revoke all on function public.ob_cx_review_rows(uuid, text, text) from public, anon, authenticated;
revoke all on function public.ob_cx_cell_norm(text) from public, anon, authenticated;
revoke all on function public.ob_cx_sheet_file_register(uuid, text, text, text, text, integer, text) from public, anon, authenticated;
revoke all on function public.ob_cx_sheet_file_get(uuid, uuid) from public, anon, authenticated;
revoke all on function public.ob_cx_sheet_file_done(text[], jsonb, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_sheet_files_to_purge(uuid, text, boolean) from public, anon, authenticated;

grant execute on function public.ob_cx_score_universo(uuid) to service_role;
grant execute on function public.ob_cx_score_claim(uuid, integer, text, boolean) to service_role;
grant execute on function public.ob_cx_score_apply(uuid, uuid, jsonb, text, boolean) to service_role;
grant execute on function public.ob_cx_score_finish(uuid, text, boolean) to service_role;
grant execute on function public.ob_cx_review_rows(uuid, text, text) to service_role;
grant execute on function public.ob_cx_sheet_file_register(uuid, text, text, text, text, integer, text) to service_role;
grant execute on function public.ob_cx_sheet_file_get(uuid, uuid) to service_role;
grant execute on function public.ob_cx_sheet_file_done(text[], jsonb, boolean) to service_role;
grant execute on function public.ob_cx_sheet_files_to_purge(uuid, text, boolean) to service_role;
revoke all on function public.ob_cx_score_recut(uuid, integer, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_cp1252_lossy(text) from public, anon, authenticated;
revoke all on function public.ob_cx_apply_review(uuid, text, jsonb, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_sheet_files_to_purge_all() from public, anon, authenticated;
revoke all on function public.ob_cx_sheet_purge_kick(text) from public, anon, authenticated;
grant execute on function public.ob_cx_score_recut(uuid, integer, text, boolean) to service_role;
grant execute on function public.ob_cx_apply_review(uuid, text, jsonb, jsonb, text, boolean) to service_role;
grant execute on function public.ob_cx_sheet_files_to_purge_all() to service_role;
grant execute on function public.ob_cx_sheet_purge_kick(text) to service_role;

-- O cron da purga (review m1): diario, 07:45 UTC (04:45 em Brasilia) - minuto impar, fora de ...9/...3/37 e dos
-- 17/27/47/57 do poll (CX-12); o warmup_tick usa 41 so das 11h as 23h. So chama a edge quando ha o que apagar.
select cron.schedule('ob_cx_sheet_purge', '45 7 * * *', 'select public.ob_cx_sheet_purge_kick()');
