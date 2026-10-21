-- =============================================================================
-- 025a_ob_cx_voz.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 6.0 (prd-campanha-conexoes), subtarefa 6.1
--
-- O CARTAO DE VOZ (RF-23, decisao 9) e as colunas que o copy individual (RF-24) e a revisao 2 (RF-20/21)
-- precisam. Parte "a" de tres (025a voz, 025b fila do copy, 025c revisao 2) - fatiado porque o conector do MCP
-- recusa migration grande/destrutiva (memoria do projeto).
--
--   ob_cx_copy_formato     - A REGRA DE FORMATO DO TEXTO (RF-25), UMA so: a barreira da edge ob-cx-ai tem a copia
--                            em TypeScript (formatoCopy, mesma ordem e mesmos motivos) e o banco a reaplica no
--                            apply do copy E na volta da planilha (texto reescrito pelo dono). Vazio, caractere de
--                            controle, emoji, limite, placeholder, hashtag, simbolo de formula no inicio.
--   ob_cx_copy_md5         - {t1: md5, t2: md5...} do texto EXATO (bytes UTF-8): o que a 9.0 compara com
--                            li_outbox_steps.body_text.
--   ob_cx_copy_forma_ok    - a forma do jsonb copy: chaves t1..tN contiguas (N <= 3), valores texto.
--   ob_cx_voice_save       - grava um cartao RASCUNHO da conta da rodada (o anterior em rascunho e arquivado)
--   ob_cx_voice_approve    - o GESTO HUMANO: aprova um rascunho (p_by obrigatorio); o aprovado anterior da conta e
--                            arquivado (no maximo um aprovado por conta - uidx da 004)
--   ob_cx_voice_freeze     - congela o cartao APROVADO da conta na rodada (voice_snapshot) e anda revisao1 -> voz
--
-- O QUE MUDA NAS TABELAS (todas da feature; nada vivo do motor e tocado):
--   ob_cx_rounds       + copy_toques (1-3), copy_char_limit (100-1000) - fixados ao comecar o copy (025b)
--                        + CHECK: do copy em diante os dois existem; gatilho NOVO trg_ob_cx_rounds_copy_guard
--                        (o trg_ob_cx_rounds_guard da 004 fica como esta): so mudam em voz/copy e nunca depois que
--                        algum texto foi escrito.
--   ob_cx_round_items  + copy_md5 (o md5 por toque do texto APROVADO na revisao 2 - contrato CX-27), copy_aprovado_em,
--                        copy_liberacoes (erro passageiro sem custo, como ai_liberacoes da nota)
--                        + CHECKs: copy com a forma t1..tN; copy_md5 = md5 do copy (nunca descola do texto); so
--                        copy_pronto/carregado tem md5.
--
-- DECISOES DA DONA (15/10/2026, por pergunta explicita - contrato CX-56 no README): o cartao e o copy sao escritos
-- pelo anthropic/claude-sonnet-5.5; o juiz do copy fica no Haiku 5.5; a rodada de teste usa 2 mensagens por pessoa;
-- o teto de cada mensagem e 600 caracteres (o modelo mira ~400).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) Colunas novas
-- -----------------------------------------------------------------------------
alter table public.ob_cx_rounds add column if not exists copy_toques smallint;
alter table public.ob_cx_rounds add column if not exists copy_char_limit smallint;
alter table public.ob_cx_rounds add constraint ob_cx_rounds_copy_toques_check
  check (copy_toques is null or copy_toques between 1 and 3);
alter table public.ob_cx_rounds add constraint ob_cx_rounds_copy_char_limit_check
  check (copy_char_limit is null or copy_char_limit between 100 and 1000);
-- do copy em diante o copy foi escrito para N toques e um limite: os dois tem de estar la
alter table public.ob_cx_rounds add constraint ob_cx_rounds_copy_params_required_check
  check (phase not in ('copy','revisao2','campanha_pausada','ativada')
         or (copy_toques is not null and copy_char_limit is not null));
comment on column public.ob_cx_rounds.copy_toques is
  'Quantas mensagens por pessoa o copy escreve (1-3, RF-24/RF-27). Fixado ao comecar o copy (ob_cx_copy_start); a 7.0 '
  'monta exatamente esse numero de toques linkedin_message.';
comment on column public.ob_cx_rounds.copy_char_limit is
  'Teto de caracteres de CADA mensagem (decisao da dona: 600). A barreira e a volta da planilha reprovam acima disso; a '
  '7.0 grava msg_char_limit = ceil(maior texto aprovado x 1,1), que nunca passa de ceil(teto x 1,1).';

alter table public.ob_cx_round_items add column if not exists copy_md5 jsonb;
alter table public.ob_cx_round_items add column if not exists copy_aprovado_em timestamptz;
alter table public.ob_cx_round_items add column if not exists copy_liberacoes smallint not null default 0;
alter table public.ob_cx_round_items add constraint ob_cx_round_items_copy_liberacoes_check check (copy_liberacoes >= 0);
comment on column public.ob_cx_round_items.copy_md5 is
  'md5 por toque do texto APROVADO na revisao 2 ({"t1": md5, ...}, bytes UTF-8 do texto exato). Contrato CX-27: a 7.0 '
  'grava o texto em ob_leads.variables e a 9.0 compara li_outbox_steps.body_text contra estes md5. Nulo = nao aprovado.';
comment on column public.ob_cx_round_items.copy_liberacoes is
  'Quantas vezes o copy desta pessoa voltou por erro passageiro SEM custo (429, 5xx, rede). Na 5a, sem_dado/ia_indisponivel.';

-- -----------------------------------------------------------------------------
-- 2) A regra de formato do texto (RF-25) - fonte unica no banco
-- -----------------------------------------------------------------------------
-- Ordem e motivos IDENTICOS a formatoCopy() da edge ob-cx-ai (a suite Node e a de banco provam os mesmos casos):
--   mensagem_vazia      so espaco/tab/quebra (ou nulo)
--   caractere_invalido  caractere de controle que nao e tab/quebra de linha (U+0001-0008, 000B, 000C, 000E-001F, 007F)
--   emoji               qualquer caractere fora do plano basico (U+10000+), simbolos/dingbats (U+2600-27BF), setas e
--                       estrelas (U+2B00-2BFF), seletor de variacao (U+FE00-FE0F), ZWJ (U+200D), tecla (U+20E3).
--                       Rejeitar TODO caractere acima de U+FFFF tambem faz o tamanho bater: o gen-li-copy corta por
--                       String.length (unidades UTF-16) e o banco conta char_length (pontos de codigo) - sem astral,
--                       os dois sao o mesmo numero.
--   mensagem_longa      mais que o teto da rodada
--   placeholder         qualquer { ou }, ou [ ... ] curto numa linha so ("[Nome]", "[empresa]")
--   hashtag             # logo depois do inicio, espaco ou "(", seguido de algo que nao e espaco nem pontuacao
--   comeca_com_simbolo  comeca com = + - @ tab ou CR: a planilha poria um apostrofo na frente (defesa contra formula)
--                       e o texto nao voltaria byte a byte
-- Os caracteres das classes sao montados com chr(): escape de 4 digitos vira o proprio caractere no envio.
create or replace function public.ob_cx_copy_formato(p_texto text, p_limite integer)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case
    when p_texto is null or btrim(p_texto, ' ' || chr(9) || chr(13) || chr(10)) = '' then 'mensagem_vazia'
    when p_texto ~ ('[' || chr(1) || '-' || chr(8) || chr(11) || chr(12) || chr(14) || '-' || chr(31) || chr(127) || ']')
      then 'caractere_invalido'
    when p_texto ~ ('[' || chr(65536) || '-' || chr(1114111) || chr(9728) || '-' || chr(10175)
                        || chr(11008) || '-' || chr(11263) || chr(65024) || '-' || chr(65039) || chr(8205) || chr(8419) || ']')
      then 'emoji'
    when p_limite is null or char_length(p_texto) > p_limite then 'mensagem_longa'
    when p_texto ~ '[{}]' or p_texto ~ ('\[[^]' || chr(10) || ']{1,40}\]') then 'placeholder'
    when p_texto ~ ('(^|[ ' || chr(9) || chr(13) || chr(10) || '(])#[^ ' || chr(9) || chr(13) || chr(10) || '#.,;:!?)]')
      then 'hashtag'
    when p_texto ~ ('^[=+@' || chr(9) || chr(13) || '-]') then 'comeca_com_simbolo'
    else null end;
$$;

-- {t1: md5, ...} dos bytes UTF-8 do texto exato. Nulo para copy nulo.
create or replace function public.ob_cx_copy_md5(p_copy jsonb)
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select case when p_copy is null or jsonb_typeof(p_copy) <> 'object' then null
              else (select jsonb_object_agg(e.key, md5(e.value)) from jsonb_each_text(p_copy) e) end;
$$;

-- A forma do copy: objeto nao vazio, chaves t1..tN contiguas com N <= 3, todos os valores texto.
create or replace function public.ob_cx_copy_forma_ok(p_copy jsonb)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  -- CASE (e nao AND): jsonb_object_keys de um array ERRA, e o Postgres nao garante a ordem de um AND
  select case when p_copy is null or jsonb_typeof(p_copy) <> 'object' then false else
         (select count(*) from jsonb_object_keys(p_copy)) between 1 and 3
     and not exists (select 1 from jsonb_each(p_copy) e
                      where case when e.key ~ '^t[1-3]$' and jsonb_typeof(e.value) = 'string'
                                 then substr(e.key, 2)::int > (select count(*) from jsonb_object_keys(p_copy))
                                 else true end) end;
$$;

alter table public.ob_cx_round_items add constraint ob_cx_round_items_copy_forma_check
  check (copy is null or public.ob_cx_copy_forma_ok(copy));
-- o md5 nunca descola do texto: mudar o copy de um item aprovado exige regravar o md5 junto
alter table public.ob_cx_round_items add constraint ob_cx_round_items_copy_md5_check
  check (copy_md5 is null or (copy is not null and copy_md5 = public.ob_cx_copy_md5(copy)));
alter table public.ob_cx_round_items add constraint ob_cx_round_items_copy_md5_status_check
  check (copy_md5 is null or status in ('copy_pronto','carregado'));
alter table public.ob_cx_round_items add constraint ob_cx_round_items_copy_aprovado_check
  check ((copy_md5 is null) = (copy_aprovado_em is null));

-- -----------------------------------------------------------------------------
-- 3) A guarda dos parametros do copy (gatilho NOVO - o da 004 nao e tocado)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_rounds_copy_guard()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if (new.copy_toques is distinct from old.copy_toques or new.copy_char_limit is distinct from old.copy_char_limit) then
    if old.phase not in ('voz','copy') then
      raise exception 'copy_congelado: toques e limite do copy so mudam nas fases voz/copy (rodada % esta em %)', old.id, old.phase
        using errcode = '22023';
    end if;
    if exists (select 1 from public.ob_cx_round_items where round_id = old.id and copy is not null) then
      raise exception 'copy_congelado: a rodada % ja tem texto escrito - toques e limite nao mudam depois disso', old.id
        using errcode = '22023';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.ob_cx_rounds_copy_guard() from public, anon, authenticated;

create trigger trg_ob_cx_rounds_copy_guard before update on public.ob_cx_rounds
  for each row execute function public.ob_cx_rounds_copy_guard();

-- -----------------------------------------------------------------------------
-- 4) Os motivos novos em portugues (a lista de quem saiu)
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
    when 'copy_sem_lastro'          then 'A IA não conseguiu escrever uma mensagem que passasse nas regras (3 tentativas)'
    when 'removido_na_revisao2'     then 'Tirado por você na revisão 2'
    else p_motivo end;
$$;

-- -----------------------------------------------------------------------------
-- 5) ob_cx_voice_save - um cartao RASCUNHO da conta da rodada
-- -----------------------------------------------------------------------------
-- O custo NAO passa por aqui: a edge registra cada chamada paga em ob_cx_ai_calls (purpose 'voice') por
-- ob_cx_ai_cost_record, gravando ou nao o cartao. p_source: so contagens (posts lidos, exemplos colados) - nunca o
-- texto dos posts (CHECK de 2 KB na tabela). O rascunho anterior da conta, se houver, e arquivado: um vivo por vez.
create or replace function public.ob_cx_voice_save(
  p_round_id uuid,
  p_card     jsonb,
  p_source   jsonb,
  p_actor    text    default 'ob-cx-ai',
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  c_chaves constant text[] := array['tom','tratamento','abertura','fechamento','tamanho','vocabulario','evita','exemplos_de_frase'];
  v_round public.ob_cx_rounds%rowtype;
  v_actor text := btrim(coalesce(p_actor, ''));
  v_id uuid;
  v_arq int := 0;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem grava o cartao' using errcode = '22023';
  end if;
  if p_card is null or jsonb_typeof(p_card) <> 'object' or not (p_card ?& c_chaves)
     or exists (select 1 from jsonb_object_keys(p_card) k where k <> all (c_chaves))
     or char_length(p_card::text) > 4096 then
    raise exception 'cartao_invalido: o cartao tem exatamente as chaves % e ate 4 KB', array_to_string(c_chaves, ', ')
      using errcode = '22023';
  end if;
  if p_source is null or jsonb_typeof(p_source) <> 'object' or char_length(p_source::text) > 2048 then
    raise exception 'origem_invalida: a origem do cartao e um objeto de contagens de ate 2 KB' using errcode = '22023';
  end if;

  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase in ('ativada','abortada') then
    raise exception 'fase_invalida: a rodada esta em %, que e terminal', v_round.phase using errcode = '22023';
  end if;

  if not p_dry_run then
    -- uma conta, um rascunho vivo (serializa duas construcoes concorrentes da mesma conta)
    perform pg_advisory_xact_lock(hashtext('ob_cx_voice:' || v_round.unipile_account_id));
    update public.ob_cx_voices set status = 'arquivado'
     where unipile_account_id = v_round.unipile_account_id and status = 'rascunho';
    get diagnostics v_arq = row_count;
    insert into public.ob_cx_voices (unipile_account_id, status, card, source)
    values (v_round.unipile_account_id, 'rascunho', p_card, p_source)
    returning id into v_id;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'voz_rascunho', v_actor,
            jsonb_build_object('voice_id', v_id, 'rascunhos_arquivados', v_arq, 'origem', p_source));
  end if;

  return jsonb_build_object('dry_run', p_dry_run, 'round_id', p_round_id, 'voice_id', v_id, 'status', 'rascunho',
                            'conta', v_round.unipile_account_id, 'rascunhos_arquivados', v_arq);
end;
$$;

-- -----------------------------------------------------------------------------
-- 6) ob_cx_voice_approve - o "sim" do dono (gesto humano, RF-23)
-- -----------------------------------------------------------------------------
-- So um RASCUNHO e aprovado. O aprovado anterior da mesma conta vira 'arquivado' (no maximo um aprovado por conta).
-- Rodada que ja congelou um cartao NAO muda: ela guarda a copia em voice_snapshot (decisao 9).
-- p_round_id e so onde o evento fica registrado (a trilha da rodada em que o dono disse "sim").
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
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_by = '' then
    raise exception 'aprovador_obrigatorio: diga quem aprovou o cartao (o dono da rede disse "sim")' using errcode = '22023';
  end if;
  select * into v_voz from public.ob_cx_voices where id = p_voice_id;
  if not found then
    raise exception 'cartao_inexistente: nao ha cartao %', p_voice_id using errcode = '22023';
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
    perform pg_advisory_xact_lock(hashtext('ob_cx_voice:' || v_voz.unipile_account_id));
    update public.ob_cx_voices set status = 'arquivado' where id = v_antigo;
    update public.ob_cx_voices set status = 'aprovado', approved_at = now(), approved_by = v_by where id = p_voice_id;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'voz_aprovada', v_by,
            jsonb_build_object('voice_id', p_voice_id, 'aprovado_anterior_arquivado', v_antigo));
  end if;

  return jsonb_build_object('dry_run', p_dry_run, 'voice_id', p_voice_id, 'status', 'aprovado', 'aprovado_por', v_by,
                            'aprovado_anterior_arquivado', v_antigo);
end;
$$;

-- -----------------------------------------------------------------------------
-- 7) ob_cx_voice_freeze - a rodada congela o cartao aprovado: revisao1 -> voz
-- -----------------------------------------------------------------------------
-- Pre-condicoes: rodada em revisao1 (a revisao 1 aplicada sem pendencia) ou ainda em voz (re-congelar um cartao
-- aprovado depois, antes de o copy comecar); ao menos uma pessoa aprovada; a conta tem cartao APROVADO. O gatilho
-- da 004 confere de novo (aprovado, da propria conta, igual ao card - CX-22) e recusa o resto (voz_invalida).
create or replace function public.ob_cx_voice_freeze(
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
  v_actor text := btrim(coalesce(p_actor, ''));
  v_round public.ob_cx_rounds%rowtype;
  v_voz public.ob_cx_voices%rowtype;
  v_aprov int;
  v_muda boolean;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem congela a voz' using errcode = '22023';
  end if;
  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase not in ('revisao1','voz') then
    raise exception 'fase_invalida: a voz e fixada depois da revisao 1 aplicada e antes do copy (rodada em %)', v_round.phase
      using errcode = '22023';
  end if;
  select count(*) into v_aprov from public.ob_cx_round_items where round_id = p_round_id and status = 'aprovado';
  if v_aprov = 0 then
    raise exception 'ninguem_aprovado: a revisao 1 nao deixou ninguem aprovado - nao ha para quem escrever' using errcode = '22023';
  end if;
  select * into v_voz from public.ob_cx_voices where unipile_account_id = v_round.unipile_account_id and status = 'aprovado';
  if not found then
    raise exception 'voz_nao_aprovada: a conta da rodada nao tem cartao de voz aprovado - construir (ob-cx-ai voice) e o dono aprovar'
      using errcode = '22023';
  end if;
  v_muda := v_round.voice_id is distinct from v_voz.id or v_round.voice_snapshot is distinct from v_voz.card
            or v_round.phase <> 'voz';

  if not p_dry_run and v_muda then
    update public.ob_cx_rounds set voice_id = v_voz.id, voice_snapshot = v_voz.card, phase = 'voz' where id = p_round_id;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, 'voz', 'voz_congelada', v_actor,
            jsonb_build_object('voice_id', v_voz.id, 'aprovado_em', v_voz.approved_at, 'aprovado_por', v_voz.approved_by,
                               'aprovados', v_aprov, 'fase_anterior', v_round.phase));
  end if;

  return jsonb_build_object('dry_run', p_dry_run, 'round_id', p_round_id, 'voice_id', v_voz.id,
                            'fase', case when p_dry_run then v_round.phase else 'voz' end, 'aprovados', v_aprov,
                            'mudou', v_muda);
end;
$$;

-- -----------------------------------------------------------------------------
-- 8) Privilegios (padrao da feature: so service_role executa)
-- -----------------------------------------------------------------------------
revoke all on function public.ob_cx_copy_formato(text, integer) from public, anon, authenticated;
revoke all on function public.ob_cx_copy_md5(jsonb) from public, anon, authenticated;
revoke all on function public.ob_cx_copy_forma_ok(jsonb) from public, anon, authenticated;
revoke all on function public.ob_cx_voice_save(uuid, jsonb, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_voice_approve(uuid, uuid, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_voice_freeze(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_copy_formato(text, integer) to service_role;
grant execute on function public.ob_cx_copy_md5(jsonb) to service_role;
grant execute on function public.ob_cx_copy_forma_ok(jsonb) to service_role;
grant execute on function public.ob_cx_voice_save(uuid, jsonb, jsonb, text, boolean) to service_role;
grant execute on function public.ob_cx_voice_approve(uuid, uuid, text, boolean) to service_role;
grant execute on function public.ob_cx_voice_freeze(uuid, text, boolean) to service_role;
