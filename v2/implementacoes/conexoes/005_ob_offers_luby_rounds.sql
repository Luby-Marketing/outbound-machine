-- =============================================================================
-- 005_ob_offers_luby_rounds.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 1.0 (prd-campanha-conexoes)
--
-- As tres RPCs por onde o catalogo e a rodada nascem:
--   ob_offers_luby_upsert   - cadastrar / editar (e reativar) uma oferta (RF-13/14)
--   ob_offers_luby_disable  - desativar uma oferta (RF-14)
--   ob_cx_round_create      - criar a rodada, congelando a oferta (RF-02/04/14/26)
--
-- As tres tem p_dry_run DEFAULT TRUE (padrao da cold-call/006 e regra do motor:
-- dry-run antes de mutar). Em dry_run nada e escrito - nem evento.
--
-- Erros: `raise ... using errcode = '22023'`, com a mensagem comecando por um
-- CODIGO estavel (oferta_incompleta, idioma_obrigatorio, conta_inativa, ...)
-- seguido de ':' e do texto em portugues. A skill (8.0) le o codigo.
--
-- Blindagem: SECURITY DEFINER, search_path fixo, EXECUTE so para service_role.
-- Guardada pela suite 006_ob_cx_blindagem.test.sql.
--
-- APLICADO em 2026-10-14 como ob_offers_luby_rounds_v1 e, depois da suite 005 (asercao 01:
-- `text[] || 'literal'` le o literal como ARRAY e estourava 22P02 em vez de dizer o que
-- falta), ob_offers_luby_rounds_v1_array_append, e depois do review da 1.0, ob_cx_review_1_0
-- (p_dry_run nulo recusado, id da oferta normalizado na rodada, teto que arredonda para
-- zero recusado com codigo, default ausente nomeado). Este arquivo ja reflete o estado final.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) ob_offers_luby_upsert
-- -----------------------------------------------------------------------------
-- Cadastrar e editar sao o mesmo gesto. A oferta sai ATIVA: editar uma oferta
-- desativada a reativa (acao 'reativada'). version sobe so quando o CONTEUDO
-- muda. Rodadas ja criadas nao sao tocadas: carregam offer_snapshot (RF-14).
create or replace function public.ob_offers_luby_upsert(
  p_id               text,
  p_name             text,
  p_resolve          text,
  p_para_quem        text,
  p_sinais           text[],
  p_contraindicacoes text[],
  p_by               text    default null,
  p_dry_run          boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_id      text := lower(btrim(coalesce(p_id, '')));
  v_name    text := btrim(coalesce(p_name, ''));
  v_resolve text := btrim(coalesce(p_resolve, ''));
  v_quem    text := btrim(coalesce(p_para_quem, ''));
  v_sinais  text[];
  v_contra  text[];
  v_falta   text[] := '{}';
  v_old     public.ob_offers_luby%rowtype;
  v_mudou   text[] := '{}';
  v_acao    text;
  v_version integer;
begin
  -- NULL nao e "simular": a resposta diria 'criada' sem gravar nada.
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;

  -- Campos obrigatorios (RF-14), todos de uma vez: a conversa pergunta o que
  -- falta, nao um campo por tentativa.
  if v_id = ''      then v_falta := array_append(v_falta, 'id'); end if;
  if v_name = ''    then v_falta := array_append(v_falta, 'name'); end if;
  if v_resolve = '' then v_falta := array_append(v_falta, 'resolve'); end if;
  if v_quem = ''    then v_falta := array_append(v_falta, 'para_quem'); end if;
  if coalesce(cardinality(p_sinais), 0) = 0 then v_falta := array_append(v_falta, 'sinais'); end if;
  if coalesce(cardinality(p_contraindicacoes), 0) = 0 then v_falta := array_append(v_falta, 'contraindicacoes'); end if;
  if cardinality(v_falta) > 0 then
    raise exception 'oferta_incompleta: faltam %', array_to_string(v_falta, ', ')
      using errcode = '22023';
  end if;

  -- Item em branco nao e "conserto silencioso": e recusado.
  if exists (select 1 from unnest(p_sinais) x where btrim(coalesce(x, '')) = '') then
    raise exception 'oferta_invalida: ha item em branco em sinais' using errcode = '22023';
  end if;
  if exists (select 1 from unnest(p_contraindicacoes) x where btrim(coalesce(x, '')) = '') then
    raise exception 'oferta_invalida: ha item em branco em contraindicacoes' using errcode = '22023';
  end if;
  if v_id !~ '^[a-z0-9]+(-[a-z0-9]+)*$' or char_length(v_id) > 60 then
    raise exception 'oferta_invalida: o id "%" tem de ser minusculo, sem acento, com hifen entre palavras (ate 60)', v_id
      using errcode = '22023';
  end if;
  if char_length(v_name) > 120 then
    raise exception 'oferta_invalida: o nome passa de 120 caracteres' using errcode = '22023';
  end if;

  select array_agg(btrim(x) order by o) into v_sinais
    from unnest(p_sinais) with ordinality as u(x, o);
  select array_agg(btrim(x) order by o) into v_contra
    from unnest(p_contraindicacoes) with ordinality as u(x, o);

  select * into v_old from public.ob_offers_luby where id = v_id for update;

  if not found then
    v_acao := 'criada';
    v_version := 1;
    v_mudou := array['name','resolve','para_quem','sinais','contraindicacoes'];
  else
    if v_old.name             is distinct from v_name    then v_mudou := array_append(v_mudou, 'name'); end if;
    if v_old.resolve          is distinct from v_resolve then v_mudou := array_append(v_mudou, 'resolve'); end if;
    if v_old.para_quem        is distinct from v_quem    then v_mudou := array_append(v_mudou, 'para_quem'); end if;
    if v_old.sinais           is distinct from v_sinais  then v_mudou := array_append(v_mudou, 'sinais'); end if;
    if v_old.contraindicacoes is distinct from v_contra  then v_mudou := array_append(v_mudou, 'contraindicacoes'); end if;
    v_version := v_old.version + case when cardinality(v_mudou) > 0 then 1 else 0 end;
    v_acao := case when not v_old.active then 'reativada'
                   when cardinality(v_mudou) > 0 then 'editada'
                   else 'sem_mudanca' end;
  end if;

  if not p_dry_run then
    if v_acao = 'criada' then
      insert into public.ob_offers_luby
        (id, name, resolve, para_quem, sinais, contraindicacoes, created_by, updated_by)
      values (v_id, v_name, v_resolve, v_quem, v_sinais, v_contra, p_by, p_by);
    elsif v_acao <> 'sem_mudanca' then
      update public.ob_offers_luby
         set name = v_name, resolve = v_resolve, para_quem = v_quem,
             sinais = v_sinais, contraindicacoes = v_contra,
             version = v_version, active = true, disabled_at = null, updated_by = p_by
       where id = v_id;
    end if;
  end if;

  return jsonb_build_object(
    'dry_run',          p_dry_run,
    'acao',             v_acao,
    'id',               v_id,
    'version',          v_version,
    'version_anterior', case when v_acao = 'criada' then null else v_old.version end,
    'campos_mudados',   to_jsonb(v_mudou),
    'ativa',            true,
    'aviso',            'Rodadas ja criadas continuam com a copia da oferta de quando nasceram; a mudanca vale da proxima rodada em diante.'
  );
end;
$$;

comment on function public.ob_offers_luby_upsert(text, text, text, text, text[], text[], text, boolean) is
  'Cadastra/edita (e reativa) uma oferta do catalogo (RF-13/14). Recusa oferta sem resolve, para_quem, sinais ou '
  'contraindicacoes (oferta_incompleta) e item em branco (oferta_invalida). dry_run DEFAULT TRUE. version sobe so '
  'quando o conteudo muda. Rodadas ja criadas nao mudam (offer_snapshot).';

-- -----------------------------------------------------------------------------
-- 2) ob_offers_luby_disable
-- -----------------------------------------------------------------------------
-- Desativar = a oferta some da escolha de rodada nova. Nao apaga (as rodadas
-- antigas apontam para ela) e nao toca rodada nem campanha existente.
create or replace function public.ob_offers_luby_disable(
  p_id      text,
  p_by      text    default null,
  p_dry_run boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_id    text := lower(btrim(coalesce(p_id, '')));
  v_old   public.ob_offers_luby%rowtype;
  v_acao  text;
  v_abert integer;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;

  select * into v_old from public.ob_offers_luby where id = v_id for update;
  if not found then
    raise exception 'oferta_inexistente: nao ha oferta "%" no catalogo', v_id using errcode = '22023';
  end if;

  v_acao := case when v_old.active then 'desativada' else 'ja_desativada' end;

  select count(*) into v_abert
    from public.ob_cx_rounds r
   where r.offer_id = v_id and r.phase not in ('ativada','abortada');

  if not p_dry_run and v_old.active then
    update public.ob_offers_luby
       set active = false, disabled_at = now(), updated_by = p_by
     where id = v_id;
  end if;

  return jsonb_build_object(
    'dry_run',               p_dry_run,
    'acao',                  v_acao,
    'id',                    v_id,
    'rodadas_em_andamento',  v_abert,
    'aviso',                 'Rodadas e campanhas que ja usam esta oferta seguem como estao; ela so deixa de aparecer para rodada nova.'
  );
end;
$$;

comment on function public.ob_offers_luby_disable(text, text, boolean) is
  'Desativa uma oferta do catalogo (RF-14). Nao apaga e nao toca rodada/campanha existente. dry_run DEFAULT TRUE.';

-- -----------------------------------------------------------------------------
-- 3) ob_cx_round_create
-- -----------------------------------------------------------------------------
-- A rodada so nasce com: idioma explicito (RF-26), conta existente e ATIVA em
-- li_senders (RF-02), oferta existente e ATIVA (RF-04). O catalogo e copiado
-- para offer_snapshot aqui, e nada depois le o catalogo para decidir (RF-14).
-- p_budget_usd / p_cut_score nulos = o DEFAULT da coluna (fonte unica: a DDL).
create or replace function public.ob_cx_round_create(
  p_account    text,
  p_offer_id   text,
  p_language   text,
  p_budget_usd numeric,
  p_created_by text,
  p_cut_score  integer default null,
  p_dry_run    boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_sender  public.li_senders%rowtype;
  v_offer   public.ob_offers_luby%rowtype;
  v_budget  numeric;
  v_cut     integer;
  v_by      text := btrim(coalesce(p_created_by, ''));
  v_offer_id text := lower(btrim(coalesce(p_offer_id, '')));
  v_id      uuid;
  v_prefix  text;
  v_label   text;
  v_snap    jsonb;
  v_abert   integer;
  v_try     integer := 0;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;

  if p_language is null or btrim(p_language) = '' then
    raise exception 'idioma_obrigatorio: a rodada precisa de idioma explicito (pt-BR ou en-US); sem ele o motor cai em ingles fixo'
      using errcode = '22023';
  end if;
  if p_language not in ('pt-BR','en-US') then
    raise exception 'idioma_invalido: "%" nao e pt-BR nem en-US', p_language using errcode = '22023';
  end if;

  select * into v_sender from public.li_senders where unipile_account_id = p_account;
  if not found then
    raise exception 'conta_inexistente: a conta "%" nao esta conectada ao motor', p_account using errcode = '22023';
  end if;
  if not v_sender.active then
    raise exception 'conta_inativa: a conta de % esta desativada no motor', coalesce(v_sender.display_name, p_account)
      using errcode = '22023';
  end if;

  -- Mesma normalizacao do upsert: caixa e espaco nao fazem a oferta "sumir".
  select * into v_offer from public.ob_offers_luby where id = v_offer_id;
  if not found then
    raise exception 'oferta_inexistente: nao ha oferta "%" no catalogo', v_offer_id using errcode = '22023';
  end if;
  if not v_offer.active then
    raise exception 'oferta_desativada: a oferta "%" esta desativada no catalogo', v_offer.name using errcode = '22023';
  end if;

  -- budget_usd e numeric(10,2): 0.001 vira 0.00 e estouraria o CHECK sem codigo.
  if p_budget_usd is not null and round(p_budget_usd, 2) <= 0 then
    raise exception 'teto_invalido: o teto de gasto tem de ser maior que zero (veio %)', p_budget_usd using errcode = '22023';
  end if;
  if p_cut_score is not null and (p_cut_score < 0 or p_cut_score > 100) then
    raise exception 'corte_invalido: a nota de corte vai de 0 a 100 (veio %)', p_cut_score using errcode = '22023';
  end if;
  if v_by = '' then
    raise exception 'autor_obrigatorio: diga quem esta criando a rodada' using errcode = '22023';
  end if;

  -- Defaults da propria coluna: um lugar so para o numero (CX-18).
  select coalesce(p_budget_usd, pg_get_expr(d.adbin, d.adrelid)::numeric) into v_budget
    from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum
   where d.adrelid = 'public.ob_cx_rounds'::regclass and a.attname = 'budget_usd';
  select coalesce(p_cut_score, pg_get_expr(d.adbin, d.adrelid)::integer) into v_cut
    from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum
   where d.adrelid = 'public.ob_cx_rounds'::regclass and a.attname = 'cut_score';
  if v_budget is null or v_cut is null then
    raise exception 'default_ausente: ob_cx_rounds perdeu o DEFAULT de budget_usd ou cut_score (CX-18)'
      using errcode = '22023';
  end if;

  v_snap := jsonb_build_object(
    'id',               v_offer.id,
    'name',             v_offer.name,
    'resolve',          v_offer.resolve,
    'para_quem',        v_offer.para_quem,
    'sinais',           to_jsonb(v_offer.sinais),
    'contraindicacoes', to_jsonb(v_offer.contraindicacoes),
    'version',          v_offer.version,
    'congelada_em',     now());

  select count(*) into v_abert
    from public.ob_cx_rounds r
   where r.unipile_account_id = p_account and r.phase not in ('ativada','abortada');

  if not p_dry_run then
    -- O prefixo da copy e unico (ob_cx_rounds_copy_slug_prefix_key): 8 hex podem
    -- colidir, e colidir aqui faria duas rodadas lerem a copy uma da outra.
    loop
      v_try := v_try + 1;
      v_id := gen_random_uuid();
      v_prefix := 'cx' || left(v_id::text, 8);
      exit when not exists (select 1 from public.ob_cx_rounds where copy_slug_prefix = v_prefix);
      if v_try >= 5 then
        raise exception 'prefixo_em_colisao: 5 tentativas de prefixo de copy colidiram' using errcode = '23505';
      end if;
    end loop;

    v_label := 'conexoes-' || v_offer.id || '-'
               || to_char(now() at time zone 'America/Sao_Paulo', 'YYYYMMDD') || '-' || left(v_id::text, 8);

    insert into public.ob_cx_rounds
      (id, unipile_account_id, offer_id, offer_snapshot, language, cut_score, budget_usd, batch_label, created_by)
    values (v_id, p_account, v_offer.id, v_snap, p_language, v_cut, v_budget, v_label, v_by);

    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (v_id, 'criada', 'rodada_criada', v_by,
            jsonb_build_object('conta', p_account, 'oferta', v_offer.id, 'oferta_versao', v_offer.version,
                               'idioma', p_language, 'teto_usd', v_budget, 'corte', v_cut,
                               'batch_label', v_label));
  end if;

  return jsonb_build_object(
    'dry_run',                  p_dry_run,
    'round_id',                 v_id,
    'fase',                     case when p_dry_run then null else 'criada' end,
    'conta',                    p_account,
    'conta_nome',               v_sender.display_name,
    'mercado',                  v_sender.market,
    'oferta',                   v_offer.id,
    'oferta_nome',              v_offer.name,
    'oferta_versao',            v_offer.version,
    'idioma',                   p_language,
    'teto_usd',                 v_budget,
    'corte',                    v_cut,
    'batch_label',              v_label,
    'copy_slug_prefix',         v_prefix,
    'rodadas_abertas_da_conta', v_abert
  );
end;
$$;

comment on function public.ob_cx_round_create(text, text, text, numeric, text, integer, boolean) is
  'Cria a rodada (fase criada) com a oferta congelada em offer_snapshot e um evento rodada_criada. Recusa: idioma '
  'ausente/invalido, conta inexistente/inativa, oferta inexistente/desativada, teto <= 0, corte fora de 0..100, autor '
  'vazio. budget/corte nulos = default da coluna. dry_run DEFAULT TRUE (nao escreve nada).';

-- -----------------------------------------------------------------------------
-- 4) Blindagem: EXECUTE so para service_role
-- -----------------------------------------------------------------------------
revoke all on function public.ob_offers_luby_upsert(text, text, text, text, text[], text[], text, boolean)
  from public, anon, authenticated;
revoke all on function public.ob_offers_luby_disable(text, text, boolean)
  from public, anon, authenticated;
revoke all on function public.ob_cx_round_create(text, text, text, numeric, text, integer, boolean)
  from public, anon, authenticated;

grant execute on function public.ob_offers_luby_upsert(text, text, text, text, text[], text[], text, boolean)
  to service_role;
grant execute on function public.ob_offers_luby_disable(text, text, boolean)
  to service_role;
grant execute on function public.ob_cx_round_create(text, text, text, numeric, text, integer, boolean)
  to service_role;
