-- =============================================================================
-- 042e_ob_cx_site_review_3_0.sql  -  migration ob_cx_site_v3e_review (review da 3.0 de prd-site-empresa-e-ofertas)
-- Tratamento do 03_task_review.md - a parte do BANCO (a edge e a v3). Estado atual: 042b + esta.
--
--   M5  o motivo do bom alvo vira CODIGO de lista fechada (ob_cx_site_motivos_bom_alvo), com a traducao legivel no
--       banco (ob_cx_site_motivo_legivel, para a planilha da 7.0) e COERENTE com as evidencias ja gravadas: sim/nao do
--       valor, pouca_informacao so com confianca baixa, concorrente <=> concorrente = sim, nao_e_potencial_cliente so com
--       potencial_cliente = nao, setor_da_oferta/fora_dos_setores so com setor conferido. O validador
--       ob_cx_site_decisao_erro (v2) devolve motivo_invalido / motivo_incoerente; o CHECK e o apply leem dele.
--   m2  os tokens de cada chamada de IA (entrada, saida e raciocinio, quando o provedor diz) em ob_cx_site_calls - para
--       medir de onde vem o custo. O apply (v4) aceita tokens_entrada/tokens_saida/tokens_raciocinio no p_custo, so em
--       chamada de IA.
--   m11 ob_cx_sites.redireciona_outro_dominio: o endereco do cadastro levou a OUTRO dominio (aquisicao, rastreio de outro
--       dominio) - o item 1 do RF-09; a edge manda `redirecionado` no p_resultado da home.
--   M4  (releitura) ob_cx_sites.invalidado_em + a RPC ob_cx_site_reler: invalidar a leitura de empresas (a proxima rodada
--       le de novo) e reabrir os jobs home delas numa rodada ATIVA. valido_ate passa a ser invalidado_em quando ha um
--       (SET EXPRESSION, como na 041b): todos os leitores (destino, plano, deeps_faltando, o apply do deep) ja usam so
--       valido_ate, entao nenhum muda. O apply da home zera invalidado_em ao gravar a leitura nova.
--
-- Aditiva: colunas novas (nulas), um CHECK novo, expressao gerada trocada, funcoes novas, validador e apply trocados.
-- Sem DROP nem TRUNCATE. As 17 decisoes gravadas na 3.5 tem motivo LIVRE (a v1): o CHECK nao revalida linha existente; a
-- releitura as substitui (e enquanto isso nenhuma e lida por ninguem - sem cron, a 5.0 nao existe).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) Colunas novas e a validade com a invalidacao
-- -----------------------------------------------------------------------------
alter table public.ob_cx_site_calls
  add column tokens_entrada    integer,
  add column tokens_saida      integer,
  add column tokens_raciocinio integer;
alter table public.ob_cx_site_calls
  add constraint ob_cx_site_calls_tokens_check check (
    num_nulls(tokens_entrada, tokens_saida, tokens_raciocinio) = 3
    or (fonte like 'openrouter\_%' and coalesce(tokens_entrada, 0) >= 0 and coalesce(tokens_saida, 0) >= 0
        and coalesce(tokens_raciocinio, 0) >= 0));

comment on column public.ob_cx_site_calls.tokens_raciocinio is
  'Tokens de raciocinio da chamada de IA (usage.completion_tokens_details.reasoning_tokens), quando o provedor diz.';

alter table public.ob_cx_sites
  add column redireciona_outro_dominio boolean,
  add column invalidado_em timestamptz;

comment on column public.ob_cx_sites.redireciona_outro_dominio is
  'O site do cadastro levou a OUTRO dominio (ex.: faurecia -> forvia): o item 1 do RF-09. Nulo = sem endereco seguido.';
comment on column public.ob_cx_sites.invalidado_em is
  'Leitura invalidada (ob_cx_site_reler): valido_ate passa a ser este instante e a proxima rodada le de novo. O apply da '
  'home zera ao gravar a leitura nova.';

alter table public.ob_cx_sites alter column valido_ate set expression as (
  case when invalidado_em is not null then invalidado_em
       else ((lido_em at time zone 'UTC')
             + case when situacao in ('fora_do_ar', 'robots_inalcancavel', 'bloqueado') or (situacao = 'lido' and decisao is null)
                    then interval '7 days' else interval '90 days' end)
            at time zone 'UTC' end);

comment on column public.ob_cx_sites.valido_ate is
  'Gerada: invalidado_em quando a leitura foi invalidada (ob_cx_site_reler); senao lido_em + 7 dias (UTC) para falha '
  'passageira - fora_do_ar, robots_inalcancavel, bloqueado e lido sem decisao - e + 90 dias para o resto.';

-- -----------------------------------------------------------------------------
-- 2) M5: a lista fechada dos motivos do bom alvo e a traducao legivel
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_motivos_bom_alvo()
returns text[]
language sql
immutable
parallel safe
set search_path = ''
as $$
  select array['setor_da_oferta', 'sinal_da_oferta', 'pouca_informacao',
               'concorrente', 'contraindicacao_em_todas', 'fora_dos_setores', 'nao_e_potencial_cliente']::text[]
$$;

comment on function public.ob_cx_site_motivos_bom_alvo() is
  'Lista fechada do motivo do bom alvo (os 3 primeiros com "sim", os 4 ultimos com "nao"). Mudar = migration nova.';

create or replace function public.ob_cx_site_motivo_legivel(p_motivo text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select case p_motivo
    when 'setor_da_oferta'         then 'O setor da empresa é atendido por uma oferta da Luby'
    when 'sinal_da_oferta'         then 'O site mostra um sinal de que uma oferta da Luby encaixa'
    when 'pouca_informacao'        then 'O site diz pouco: vale olhar com mais calma'
    when 'concorrente'             then 'A empresa vende o mesmo que a Luby (concorrente)'
    when 'contraindicacao_em_todas' then 'O site mostra uma contraindicação em todas as ofertas'
    when 'fora_dos_setores'        then 'O setor da empresa não é atendido por nenhuma oferta'
    when 'nao_e_potencial_cliente' then 'O site mostra que a empresa não é potencial cliente'
    else p_motivo end
$$;

comment on function public.ob_cx_site_motivo_legivel(text) is
  'O motivo do bom alvo em portugues, para a planilha (7.0) - no padrao de ob_cx_motivo_legivel.';

-- -----------------------------------------------------------------------------
-- 3) O validador da decisao, v2 (o motivo fechado e coerente)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_decisao_erro(p_decisao jsonb)
returns text
language plpgsql
immutable
parallel safe
set search_path = ''
as $$
declare
  c_chaves  constant text[] := array['versao','setor','vende','publico','potencial_cliente','concorrente',
                                     'setor_regulado','ti_propria','sinais_legado','paises','idioma_site','bom_alvo',
                                     'descartados','ajustes'];
  c_unicos  constant text[] := array['setor','vende','publico','potencial_cliente','concorrente','setor_regulado',
                                     'ti_propria','bom_alvo'];
  c_listas  constant text[] := array['sinais_legado','paises'];
  c_ajustes constant text[] := array['concorrente_nao_e_cliente'];
  c_juizo   constant text[] := array['potencial_cliente','concorrente','setor_regulado','bom_alvo'];
  c_sim     constant text[] := array['setor_da_oferta','sinal_da_oferta','pouca_informacao'];
  v_v2  boolean;
  v_k   text;
  v_e   jsonb;
  v_ev  jsonb;
  v_val text;
begin
  if p_decisao is null or jsonb_typeof(p_decisao) <> 'object' then
    return 'decisao_nao_e_objeto';
  end if;
  -- as chaves: todas e so elas
  select min(k) into v_k from jsonb_object_keys(p_decisao) k where k <> all (c_chaves);
  if v_k is not null then
    return 'chave_desconhecida:' || left(v_k, 40);
  end if;
  select min(k) into v_k from unnest(c_chaves) k where not (p_decisao ? k);
  if v_k is not null then
    return 'chave_faltando:' || v_k;
  end if;
  -- versao 1 = o formato da 3.0 antes do review (motivo livre): o CHECK ainda a aceita so para as linhas gravadas antes
  -- da 042e (o apply v4 so grava a 2). Versao 2 = o motivo em codigo coerente e o trecho de juizo com >= 20.
  if p_decisao -> 'versao' is distinct from '1'::jsonb and p_decisao -> 'versao' is distinct from '2'::jsonb then
    return 'versao_invalida';
  end if;
  v_v2 := p_decisao -> 'versao' = '2'::jsonb;

  -- os campos de um valor: null ou {valor, trecho, url} (o bom_alvo leva tambem motivo e confianca)
  foreach v_k in array c_unicos loop
    v_e := p_decisao -> v_k;
    continue when jsonb_typeof(v_e) = 'null';
    if jsonb_typeof(v_e) is distinct from 'object' then
      return 'campo_invalido:' || v_k;
    end if;
    if (select array_agg(k order by k) from jsonb_object_keys(v_e) k)
       is distinct from (case when v_k = 'bom_alvo' then array['confianca','motivo','trecho','url','valor']
                              else array['trecho','url','valor'] end) then
      return 'chaves_do_campo:' || v_k;
    end if;
    if jsonb_typeof(v_e -> 'valor') is distinct from 'string' then
      return 'valor_invalido:' || v_k;
    end if;
    v_val := v_e ->> 'valor';
    if not coalesce(case v_k
                      when 'setor'   then v_val = any (public.ob_cx_setores())
                      when 'vende'   then v_val in ('produto_proprio', 'servico', 'ambos')
                      when 'publico' then v_val in ('empresas', 'consumidor', 'ambos')
                      else v_val in ('sim', 'nao')
                    end, false) then
      return 'valor_invalido:' || v_k;
    end if;
    if v_k = 'bom_alvo' then
      if jsonb_typeof(v_e -> 'motivo') is distinct from 'string'
         or (not v_v2 and char_length(btrim(v_e ->> 'motivo')) not between 1 and 300)
         or (v_v2 and (v_e ->> 'motivo') <> all (public.ob_cx_site_motivos_bom_alvo())) then
        return 'motivo_invalido';
      end if;
      if jsonb_typeof(v_e -> 'confianca') is distinct from 'string'
         or (v_e ->> 'confianca') not in ('alta', 'media', 'baixa') then
        return 'confianca_invalida';
      end if;
    end if;
  end loop;

  -- as listas: itens {valor, trecho, url}; paises em ISO-2 sem repetir
  foreach v_k in array c_listas loop
    v_e := p_decisao -> v_k;
    if jsonb_typeof(v_e) is distinct from 'array' then
      return 'lista_invalida:' || v_k;
    end if;
    if jsonb_array_length(v_e) > (case v_k when 'sinais_legado' then 10 else 30 end) then
      return 'lista_longa:' || v_k;
    end if;
    for v_ev in select x from jsonb_array_elements(v_e) as t(x) loop
      if jsonb_typeof(v_ev) is distinct from 'object'
         or (select array_agg(k order by k) from jsonb_object_keys(v_ev) k) is distinct from array['trecho','url','valor'] then
        return 'item_invalido:' || v_k;
      end if;
      if jsonb_typeof(v_ev -> 'valor') is distinct from 'string'
         or not (case when v_k = 'paises' then (v_ev ->> 'valor') ~ '^[A-Z]{2}$'
                      else char_length(btrim(v_ev ->> 'valor')) between 1 and 120 end) then
        return 'valor_invalido:' || v_k;
      end if;
    end loop;
    if v_k = 'paises'
       and (select count(distinct x ->> 'valor') from jsonb_array_elements(v_e) as t(x)) <> jsonb_array_length(v_e) then
      return 'pais_repetido';
    end if;
  end loop;

  -- TODA evidencia, em todos os niveis: trecho curto (8 a 300) e endereco http(s) de ate 500
  for v_ev in
    select e.x
      from (select p_decisao -> u.k as x from unnest(c_unicos) as u(k)
            union all
            select s.x from jsonb_array_elements(p_decisao -> 'sinais_legado') as s(x)
            union all
            select p.x from jsonb_array_elements(p_decisao -> 'paises') as p(x)) e
     where jsonb_typeof(e.x) = 'object'
  loop
    if jsonb_typeof(v_ev -> 'trecho') is distinct from 'string'
       or char_length(v_ev ->> 'trecho') not between 8 and 300 then
      return 'trecho_invalido';
    end if;
    if jsonb_typeof(v_ev -> 'url') is distinct from 'string'
       or (v_ev ->> 'url') !~* '^https?://[^\s]+$' or char_length(v_ev ->> 'url') > 500 then
      return 'url_invalida';
    end if;
  end loop;

  -- v2 (review da 3.0, m8): o campo de JUIZO leva um trecho de pelo menos 20 caracteres (8 nao mostra o valor)
  if v_v2 then
    foreach v_k in array c_juizo loop
      if jsonb_typeof(p_decisao -> v_k) = 'object' and char_length(p_decisao #>> array[v_k, 'trecho']) < 20 then
        return 'trecho_curto:' || v_k;
      end if;
    end loop;
  end if;

  if jsonb_typeof(p_decisao -> 'idioma_site') not in ('null', 'string')
     or (jsonb_typeof(p_decisao -> 'idioma_site') = 'string' and (p_decisao ->> 'idioma_site') !~ '^[a-z]{2}$') then
    return 'idioma_invalido';
  end if;

  -- descartados: campos (de um valor ou listas) sem repetir; ajustes: da lista fechada, sem repetir
  if jsonb_typeof(p_decisao -> 'descartados') is distinct from 'array'
     or exists (select 1 from jsonb_array_elements(p_decisao -> 'descartados') as t(d)
                 where jsonb_typeof(t.d) <> 'string' or (t.d #>> '{}') <> all (c_unicos || c_listas))
     or (select count(distinct t.d) from jsonb_array_elements(p_decisao -> 'descartados') as t(d))
        <> jsonb_array_length(p_decisao -> 'descartados') then
    return 'descartados_invalido';
  end if;
  if jsonb_typeof(p_decisao -> 'ajustes') is distinct from 'array'
     or exists (select 1 from jsonb_array_elements(p_decisao -> 'ajustes') as t(a)
                 where jsonb_typeof(t.a) <> 'string' or (t.a #>> '{}') <> all (c_ajustes))
     or (select count(distinct t.a) from jsonb_array_elements(p_decisao -> 'ajustes') as t(a))
        <> jsonb_array_length(p_decisao -> 'ajustes') then
    return 'ajustes_invalido';
  end if;

  -- a definicao fechada com a dona: concorrente nunca e potencial cliente (nem bom alvo)
  if p_decisao #>> '{concorrente,valor}' = 'sim'
     and (p_decisao #>> '{potencial_cliente,valor}' = 'sim' or p_decisao #>> '{bom_alvo,valor}' = 'sim') then
    return 'concorrente_como_cliente';
  end if;
  -- v2 (review da 3.0, M4/M5): o motivo e um CODIGO coerente com o valor e com as evidencias gravadas. "nao" so por
  -- motivo visto (nunca por falta de informacao, que e "sim" de confianca baixa) e nunca de quem e potencial cliente.
  if v_v2 and jsonb_typeof(p_decisao -> 'bom_alvo') = 'object' then
    v_val := p_decisao #>> '{bom_alvo,motivo}';
    if ((p_decisao #>> '{bom_alvo,valor}') = 'sim') <> (v_val = any (c_sim))
       or (v_val = 'pouca_informacao' and (p_decisao #>> '{bom_alvo,confianca}') <> 'baixa')
       or ((v_val = 'concorrente') <> coalesce(p_decisao #>> '{concorrente,valor}' = 'sim', false))
       or (v_val = 'nao_e_potencial_cliente' and coalesce(p_decisao #>> '{potencial_cliente,valor}', '') <> 'nao')
       or (v_val in ('setor_da_oferta', 'fora_dos_setores') and jsonb_typeof(p_decisao -> 'setor') <> 'object')
       or ((p_decisao #>> '{bom_alvo,valor}') = 'nao' and coalesce(p_decisao #>> '{potencial_cliente,valor}', '') = 'sim') then
      return 'motivo_incoerente';
    end if;
  end if;
  return null;
end;
$$;


comment on function public.ob_cx_site_decisao_erro(jsonb) is
  'Validador da decisao da home (RF-09; v2 na 042e, review da 3.0): o PRIMEIRO problema como codigo (nunca o valor), '
  'ou NULL. Chaves fechadas, valores por campo, trecho 8-300 e url http(s) em toda evidencia, paises ISO-2 sem repetir, '
  'idioma ISO 639-1, descartados/ajustes fechados, concorrente nunca potencial cliente nem bom alvo. Versao 2: motivo do '
  'bom alvo da lista ob_cx_site_motivos_bom_alvo() e coerente (motivo_incoerente), trecho de juizo >= 20 (trecho_curto). '
  'Versao 1 (motivo livre) so para as linhas gravadas antes da 042e.';

-- -----------------------------------------------------------------------------
-- 4) ob_cx_site_apply (v4) - o ESCRITOR UNICO: = 042b + versao 2 + redirecionado + tokens + invalidado_em zerado
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_apply(
  p_job_id    uuid,
  p_claim_id  uuid,
  p_resultado jsonb,
  p_custo     jsonb   default '[]'::jsonb,
  p_actor     text    default 'ob-cx-site',
  p_dry_run   boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  c_par     constant jsonb := public.ob_cx_site_parametros();
  c_chaves  constant text[] := array['desfecho','situacao','url_lida','decisao','modelo','resumo','storage_prefix',
                                     'aprofundar','motivo','lido_em','redirecionado'];
  c_ckeys   constant text[] := array['fonte','creditos','cost_usd','modelo','paginas','ok','motivo','status_http',
                                     'duracao_ms','tokens_entrada','tokens_saida','tokens_raciocinio'];
  v_actor   text := btrim(coalesce(p_actor, ''));
  v_job     public.ob_cx_site_jobs%rowtype;
  v_round   public.ob_cx_rounds%rowtype;
  v_site    public.ob_cx_sites%rowtype;
  v_txt     text;
  v_des     text;
  v_sit     text;
  v_url     text;
  v_dec     jsonb;
  v_resumo  jsonb;
  v_mod     text;
  v_pref    text;
  v_aprof   boolean;
  v_mot     text;
  v_lido    timestamptz;
  v_redir   boolean;
  v_e       jsonb;
  v_fonte   text;
  v_exato   numeric;
  v_cob     numeric;
  v_calls   jsonb := '[]'::jsonb;
  v_total   numeric := 0;
  v_ncalls  int := 0;
  v_valido  boolean;
  v_status  text;
  v_tent    int;
  v_lib     int;
  v_mjob    text;
  v_prox    timestamptz;
  v_evento  text;
  v_deep    boolean := false;
  v_deepn   int := 0;
  v_acima   boolean := false;
  v_web     text;
  v_k       text;
  v_liq     int := 0;
begin
  -- ------------------------------------------------------------- o contrato (erro da EDGE, nao da empresa)
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' or char_length(v_actor) > 60 then
    raise exception 'autor_obrigatorio: diga quem grava (ate 60 caracteres)' using errcode = '22023';
  end if;
  if p_job_id is null then
    raise exception 'job_obrigatorio: diga o job_id' using errcode = '22023';
  end if;
  if p_claim_id is null then
    raise exception 'claim_obrigatorio: diga o claim_id que a claim devolveu' using errcode = '22023';
  end if;
  if p_resultado is null or jsonb_typeof(p_resultado) <> 'object' then
    raise exception 'resultado_invalido: o resultado e um objeto' using errcode = '22023';
  end if;
  select string_agg(k, ', ' order by k) into v_txt from jsonb_object_keys(p_resultado) k where k <> all (c_chaves);
  if v_txt is not null then
    raise exception 'resultado_invalido: chave desconhecida (%)', v_txt using errcode = '22023';
  end if;
  foreach v_k in array array['desfecho','situacao','url_lida','modelo','storage_prefix','motivo','lido_em'] loop
    if coalesce(jsonb_typeof(p_resultado -> v_k), 'null') not in ('string','null') then
      raise exception 'resultado_invalido: % e texto', v_k using errcode = '22023';
    end if;
  end loop;
  foreach v_k in array array['decisao','resumo'] loop
    if coalesce(jsonb_typeof(p_resultado -> v_k), 'null') not in ('object','null') then
      raise exception 'resultado_invalido: % e um objeto', v_k using errcode = '22023';
    end if;
  end loop;
  if coalesce(jsonb_typeof(p_resultado -> 'aprofundar'), 'null') not in ('boolean','null') then
    raise exception 'resultado_invalido: aprofundar e verdadeiro ou falso' using errcode = '22023';
  end if;
  if coalesce(jsonb_typeof(p_resultado -> 'redirecionado'), 'null') not in ('boolean','null') then
    raise exception 'resultado_invalido: redirecionado e verdadeiro ou falso' using errcode = '22023';
  end if;
  v_des    := p_resultado ->> 'desfecho';
  v_sit    := p_resultado ->> 'situacao';
  v_url    := nullif(btrim(p_resultado ->> 'url_lida'), '');
  v_dec    := case when jsonb_typeof(p_resultado -> 'decisao') = 'object' then p_resultado -> 'decisao' end;
  v_resumo := case when jsonb_typeof(p_resultado -> 'resumo') = 'object' then p_resultado -> 'resumo' end;
  v_mod    := nullif(btrim(p_resultado ->> 'modelo'), '');
  v_pref   := nullif(btrim(p_resultado ->> 'storage_prefix'), '');
  v_aprof  := coalesce((p_resultado ->> 'aprofundar')::boolean, false);
  v_mot    := p_resultado ->> 'motivo';
  v_redir  := (p_resultado ->> 'redirecionado')::boolean;
  if (p_resultado ->> 'lido_em') is not null then
    begin
      v_lido := (p_resultado ->> 'lido_em')::timestamptz;
    exception when others then
      raise exception 'resultado_invalido: lido_em nao e uma data (o carimbo que a claim devolveu em site.lido_em)'
        using errcode = '22023';
    end;
  end if;
  if v_des is null or v_des not in ('concluido','retentar','configuracao','falhou') then
    raise exception 'resultado_invalido: desfecho e concluido, retentar, configuracao ou falhou (veio %)', coalesce(v_des, 'NULL')
      using errcode = '22023';
  end if;
  if v_mot is not null and v_mot !~ '^[a-z0-9_]{1,60}$' then
    raise exception 'resultado_invalido: motivo e um codigo (a-z, 0-9, _)' using errcode = '22023';
  end if;
  if v_des <> 'concluido' and v_mot is null then
    raise exception 'resultado_invalido: % sem motivo nomeado', v_des using errcode = '22023';
  end if;
  if v_mod is not null and char_length(v_mod) > 100 then
    raise exception 'resultado_invalido: modelo com mais de 100 caracteres' using errcode = '22023';
  end if;

  -- ------------------------------------------------------------- o custo
  if p_custo is null or jsonb_typeof(p_custo) <> 'array' or jsonb_array_length(p_custo) > 50 then
    raise exception 'custo_invalido: uma lista de ate 50 chamadas' using errcode = '22023';
  end if;
  for v_e in select value from jsonb_array_elements(p_custo) loop
    if jsonb_typeof(v_e) <> 'object' then
      raise exception 'custo_invalido: cada chamada e um objeto' using errcode = '22023';
    end if;
    select string_agg(k, ', ' order by k) into v_txt from jsonb_object_keys(v_e) k where k <> all (c_ckeys);
    if v_txt is not null then
      raise exception 'custo_invalido: chave desconhecida (%)', v_txt using errcode = '22023';
    end if;
    foreach v_k in array array['creditos','cost_usd','paginas','status_http','duracao_ms','tokens_entrada','tokens_saida',
                               'tokens_raciocinio'] loop
      if coalesce(jsonb_typeof(v_e -> v_k), 'null') not in ('number','null') then
        raise exception 'custo_invalido: % e numero', v_k using errcode = '22023';
      end if;
    end loop;
    v_fonte := v_e ->> 'fonte';
    if v_fonte is null or v_fonte not in ('crawl4ai_scrape','crawl4ai_batch','crawl4ai_robots',
                                         'openrouter_site_home','openrouter_site_deep') then
      raise exception 'custo_invalido: fonte desconhecida (%)', coalesce(v_fonte, 'NULL') using errcode = '22023';
    end if;
    if jsonb_typeof(v_e -> 'ok') is distinct from 'boolean' then
      raise exception 'custo_invalido: ok (verdadeiro ou falso) e obrigatorio' using errcode = '22023';
    end if;
    if (v_e ->> 'motivo') is not null and (v_e ->> 'motivo') !~ '^[a-z0-9_]{1,60}$' then
      raise exception 'custo_invalido: motivo e um codigo (a-z, 0-9, _)' using errcode = '22023';
    end if;
    if v_fonte like 'crawl4ai\_%' then
      -- custo desconhecido NAO e zero: o crawl4ai informa os creditos (x-c4-cost)
      if (v_e ->> 'creditos') is null or (v_e ->> 'creditos')::numeric not between 0 and 100000
         or v_e ? 'cost_usd' or v_e ? 'modelo' or v_e ? 'tokens_entrada' or v_e ? 'tokens_saida' or v_e ? 'tokens_raciocinio' then
        raise exception 'custo_invalido: chamada do crawl4ai leva creditos >= 0 (e nao cost_usd, modelo nem tokens)' using errcode = '22023';
      end if;
      v_exato := (v_e ->> 'creditos')::numeric * (c_par ->> 'credito_usd')::numeric;
    else
      if (v_e ->> 'cost_usd') is null or (v_e ->> 'cost_usd')::numeric not between 0 and 1000
         or char_length(btrim(coalesce(v_e ->> 'modelo', ''))) not between 1 and 100 or v_e ? 'creditos' then
        raise exception 'custo_invalido: chamada de IA leva cost_usd >= 0 e o modelo usado (e nao creditos)' using errcode = '22023';
      end if;
      v_exato := (v_e ->> 'cost_usd')::numeric;
    end if;
    foreach v_k in array array['paginas','status_http','duracao_ms','tokens_entrada','tokens_saida','tokens_raciocinio'] loop
      if (v_e ->> v_k) is not null and (v_e ->> v_k)::numeric <> trunc((v_e ->> v_k)::numeric) then
        raise exception 'custo_invalido: % e inteiro', v_k using errcode = '22023';
      end if;
    end loop;
    if (v_e ->> 'paginas') is not null and (v_e ->> 'paginas')::numeric not between 0 and 100
       or (v_e ->> 'status_http') is not null and (v_e ->> 'status_http')::numeric not between 100 and 599
       or (v_e ->> 'duracao_ms') is not null and (v_e ->> 'duracao_ms')::numeric not between 0 and 2000000000 then
      raise exception 'custo_invalido: paginas 0-100, status_http 100-599, duracao_ms >= 0' using errcode = '22023';
    end if;
    -- m2 (review da 3.0): os tokens da chamada de IA (entrada, saida, raciocinio), para medir de onde vem o custo
    if (v_e ->> 'tokens_entrada') is not null and (v_e ->> 'tokens_entrada')::numeric not between 0 and 10000000
       or (v_e ->> 'tokens_saida') is not null and (v_e ->> 'tokens_saida')::numeric not between 0 and 10000000
       or (v_e ->> 'tokens_raciocinio') is not null and (v_e ->> 'tokens_raciocinio')::numeric not between 0 and 10000000 then
      raise exception 'custo_invalido: tokens de 0 a 10 milhoes' using errcode = '22023';
    end if;
    v_cob := ceil(v_exato * 10000) / 10000;
    v_total := v_total + v_cob;
    v_ncalls := v_ncalls + 1;
    v_calls := v_calls || jsonb_build_array(jsonb_build_object(
      'fonte', v_fonte, 'creditos', v_e -> 'creditos', 'paginas', v_e -> 'paginas', 'exato', v_exato, 'cobrado', v_cob,
      'modelo', nullif(btrim(v_e ->> 'modelo'), ''), 'ok', v_e -> 'ok', 'motivo', v_e -> 'motivo',
      'status_http', v_e -> 'status_http', 'duracao_ms', v_e -> 'duracao_ms', 'tokens_entrada', v_e -> 'tokens_entrada',
      'tokens_saida', v_e -> 'tokens_saida', 'tokens_raciocinio', v_e -> 'tokens_raciocinio'));
  end loop;

  -- ------------------------------------------------------------- o job (trava: job -> rodada -> site)
  if p_dry_run then
    select * into v_job from public.ob_cx_site_jobs where id = p_job_id;
  else
    select * into v_job from public.ob_cx_site_jobs where id = p_job_id for update;
  end if;
  if not found then
    raise exception 'job_inexistente: nao ha job %', p_job_id using errcode = '22023';
  end if;

  -- o resultado tem de caber na etapa (contrato), mesmo que o lease tenha sido perdido
  if v_des = 'concluido' and v_job.etapa = 'home' then
    if v_sit is null or v_sit <> all (public.ob_cx_site_situacoes()) then
      raise exception 'resultado_invalido: situacao desconhecida (%)', coalesce(v_sit, 'NULL') using errcode = '22023';
    end if;
    if v_resumo is not null or v_lido is not null then
      raise exception 'resultado_invalido: resumo e lido_em sao da etapa deep' using errcode = '22023';
    end if;
    if v_dec is not null and v_sit <> 'lido' then
      raise exception 'decisao_sem_leitura: situacao % nao tem decisao (RF-11: falha nunca vira "nao")', v_sit using errcode = '22023';
    end if;
    if v_aprof and (v_sit <> 'lido' or v_dec is null) then
      raise exception 'decisao_sem_leitura: so se aprofunda site lido com decisao (RF-11/RF-14)' using errcode = '22023';
    end if;
    if v_sit = 'lido' and (v_url is null or v_url !~* '^https?://[^\s]+$' or char_length(v_url) > 500) then
      raise exception 'resultado_invalido: site lido exige url_lida http(s) de ate 500 caracteres' using errcode = '22023';
    end if;
    if v_dec is not null and v_mod is null then
      raise exception 'resultado_invalido: decisao sem o modelo usado' using errcode = '22023';
    end if;
    -- m11 (review da 3.0): redirecionado diz se o endereco do cadastro levou a outro dominio - so com o endereco lido
    if v_redir is not null and v_url is null then
      raise exception 'resultado_invalido: redirecionado so com url_lida' using errcode = '22023';
    end if;
    -- m7 (review da 2.0, 042b): o conteudo da decisao e o do RF-09, fechado - o codigo da regra, nunca o valor
    -- 042e: e so a VERSAO 2 se grava (a 1, de motivo livre, fica no CHECK so para as linhas de antes)
    if v_dec is not null then
      v_txt := coalesce(public.ob_cx_site_decisao_erro(v_dec),
                        case when v_dec -> 'versao' is distinct from '2'::jsonb then 'versao_1_so_registro' end);
      if v_txt is not null then
        raise exception 'resultado_invalido: decisao fora do contrato do RF-09 (%)', v_txt using errcode = '22023';
      end if;
    end if;
    -- RF-14 no banco (042b): aprofundar so com bom alvo = sim, ou nao com confianca baixa - e nunca concorrente
    if v_aprof and (v_dec #>> '{concorrente,valor}' = 'sim'
                    or not coalesce(v_dec #>> '{bom_alvo,valor}' = 'sim'
                                    or (v_dec #>> '{bom_alvo,valor}' = 'nao' and v_dec #>> '{bom_alvo,confianca}' = 'baixa'),
                                    false)) then
      raise exception 'resultado_invalido: aprofundar so com bom alvo = sim, ou nao com confianca baixa, e nunca concorrente (RF-14)'
        using errcode = '22023';
    end if;
  elsif v_des = 'concluido' then
    if v_resumo is null or v_mod is null or v_lido is null then
      raise exception 'resultado_invalido: o aprofundamento concluido leva resumo, o modelo usado e o lido_em da leitura'
        using errcode = '22023';
    end if;
    if v_sit is not null or v_dec is not null or v_aprof or v_url is not null or v_redir is not null then
      raise exception 'resultado_invalido: situacao, url_lida, decisao, aprofundar e redirecionado sao da etapa home' using errcode = '22023';
    end if;
  elsif v_sit is not null or v_dec is not null or v_resumo is not null or v_aprof or v_redir is not null then
    raise exception 'resultado_invalido: % nao leva situacao, decisao, resumo, aprofundar nem redirecionado', v_des using errcode = '22023';
  end if;

  -- replay: o mesmo (job, claim) ja foi aplicado (resultado, ou o custo de um lease perdido)
  if v_job.ultimo_claim = p_claim_id
     or exists (select 1 from public.ob_cx_site_calls c where c.claim_id = p_claim_id and c.job_id = p_job_id) then
    return jsonb_build_object('dry_run', p_dry_run, 'job_id', p_job_id, 'replay', true, 'status', v_job.status,
                              'custo_usd', 0, 'chamadas', 0);
  end if;

  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = v_job.round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = v_job.round_id for no key update;
  end if;
  v_valido := v_job.status = 'em_voo' and v_job.claim_id = p_claim_id;

  -- ------------------------------------------------------------- o custo, SEMPRE (chamada paga nunca se perde)
  if not p_dry_run and v_ncalls > 0 then
    insert into public.ob_cx_site_calls (round_id, job_id, claim_id, company_slug, fonte, creditos, paginas, cost_usd,
                                         cost_usd_exato, modelo_usado, ok, motivo, status_http, duracao_ms, actor,
                                         tokens_entrada, tokens_saida, tokens_raciocinio)
    select v_job.round_id, v_job.id, p_claim_id, v_job.company_slug, x.fonte, x.creditos, x.paginas, x.cobrado, x.exato,
           x.modelo, x.ok, x.motivo, x.status_http, x.duracao_ms, v_actor,
           x.tokens_entrada, x.tokens_saida, x.tokens_raciocinio
      from jsonb_to_recordset(v_calls) as x(fonte text, creditos numeric, paginas smallint, exato numeric,
                                            cobrado numeric, modelo text, ok boolean, motivo text,
                                            status_http smallint, duracao_ms integer, tokens_entrada integer,
                                            tokens_saida integer, tokens_raciocinio integer);
    update public.ob_cx_rounds set spent_usd = spent_usd + v_total where id = v_job.round_id;
  end if;

  if not v_valido then
    -- M2: o lease perdido liquida o seu presumido - troca a presuncao pelo custo real (zero, se a edge nao gastou)
    if not p_dry_run then
      update public.ob_cx_site_presumidos
         set liquidado_em = now(), liquidado_usd = v_total
       where claim_id = p_claim_id and job_id = p_job_id and liquidado_em is null;
      get diagnostics v_liq = row_count;
      if v_total > 0 or v_liq > 0 then
        insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
        values (v_job.round_id, v_round.phase, 'site_claim_perdido', v_actor,
                jsonb_build_object('job_id', v_job.id, 'company_slug', v_job.company_slug, 'etapa', v_job.etapa,
                                   'desfecho', v_des, 'chamadas', v_ncalls, 'custo_usd', v_total,
                                   'presumido_liquidado', v_liq > 0));
      end if;
    else
      select count(*) into v_liq from public.ob_cx_site_presumidos
       where claim_id = p_claim_id and job_id = p_job_id and liquidado_em is null;
    end if;
    return jsonb_build_object('dry_run', p_dry_run, 'job_id', p_job_id, 'round_id', v_job.round_id, 'replay', false,
                              'claim_perdido', true, 'status', v_job.status, 'chamadas', v_ncalls, 'custo_usd', v_total,
                              'presumido_liquidado', v_liq > 0,
                              'gasto_depois_usd', v_round.spent_usd + case when p_dry_run then 0 else v_total end);
  end if;

  -- ------------------------------------------------------------- o desfecho
  v_tent := v_job.tentativas;
  v_lib  := v_job.liberacoes;
  v_mjob := v_mot;
  v_prox := null;
  v_acima := v_total > v_job.reservado_usd;

  if v_des = 'concluido' and v_job.etapa = 'home' then
    v_status := 'feito';
    v_mjob := null;
    v_evento := case when v_sit = 'lido' then 'site_lido'
                     when v_sit in ('sem_site','so_vagas_de_terceiros','nao_e_o_site') then 'site_sem_site'
                     when v_sit in ('bloqueado','bloqueado_robots','robots_inalcancavel','so_login') then 'site_bloqueado'
                     else 'site_fora_do_ar' end;
    v_deep := v_aprof;
  elsif v_des = 'concluido' then
    if p_dry_run then
      select * into v_site from public.ob_cx_sites where company_slug = v_job.company_slug;
    else
      select * into v_site from public.ob_cx_sites where company_slug = v_job.company_slug for update;
    end if;
    if found and v_site.valido_ate > now() and v_site.situacao = 'lido' and v_site.decisao is not null
       and v_site.lido_em = v_lido then
      v_status := 'feito';
      v_mjob := null;
      v_evento := 'site_aprofundado';
    else
      -- m1: a leitura a que o resumo pertence venceu ou foi trocada durante o voo - nada a quem ligar o resumo
      v_status := 'cancelado';
      v_mjob := case when found and v_site.lido_em is distinct from v_lido then 'leitura_trocada' else 'sem_leitura_da_home' end;
      v_evento := 'site_falhou';
    end if;
  elsif v_des = 'retentar' then
    if v_total > 0 then
      v_tent := v_tent + 1;
    else
      v_lib := v_lib + 1;
    end if;
    if v_tent >= (c_par ->> 'tentativas_max')::int then
      v_status := 'falhou';
      v_mjob := 'tentativas_esgotadas';
      v_evento := 'site_falhou';
    elsif v_lib >= (c_par ->> 'liberacoes_max')::int then
      v_status := 'falhou';
      v_mjob := 'provedor_indisponivel';
      v_evento := 'site_falhou';
    else
      v_status := 'pendente';
      v_prox := now() + make_interval(secs => (c_par ->> 'recuo_s')::int);
      v_evento := 'site_retentar';
    end if;
  elsif v_des = 'configuracao' then
    v_status := 'pendente';
    v_evento := case when v_mot ~ '^(no_credit|plan_cap|spend_cap)' then 'site_credito_esgotado' else 'site_configuracao' end;
  else
    v_status := 'falhou';
    v_evento := 'site_falhou';
  end if;

  if not p_dry_run then
    if v_des = 'concluido' and v_job.etapa = 'home' then
      select nullif(btrim(website), '') into v_web from public.ob_cx_companies where company_slug = v_job.company_slug;
      insert into public.ob_cx_sites as s (company_slug, url_cadastro, url_lida, situacao, decisao, resumo, storage_prefix,
                                          modelo_home, modelo_resumo, motivo, lido_em, aprofundado_em, aprofundar,
                                          redireciona_outro_dominio, invalidado_em)
      values (v_job.company_slug, v_web, v_url, v_sit, v_dec, null, v_pref,
              case when v_dec is not null then v_mod end, null, v_mot, now(), null, v_aprof, v_redir, null)
      on conflict (company_slug) do update
         set url_cadastro = excluded.url_cadastro, url_lida = excluded.url_lida, situacao = excluded.situacao,
             decisao = excluded.decisao, resumo = null, storage_prefix = excluded.storage_prefix,
             modelo_home = excluded.modelo_home, modelo_resumo = null, motivo = excluded.motivo,
             lido_em = excluded.lido_em, aprofundado_em = null, aprofundar = excluded.aprofundar,
             redireciona_outro_dominio = excluded.redireciona_outro_dominio, invalidado_em = null;
      if v_deep then
        insert into public.ob_cx_site_jobs (round_id, company_slug, etapa)
        values (v_job.round_id, v_job.company_slug, 'deep')
        on conflict (round_id, company_slug, etapa) do nothing;
        get diagnostics v_deepn = row_count;
      end if;
    elsif v_des = 'concluido' and v_status = 'feito' then
      update public.ob_cx_sites
         set resumo = v_resumo, modelo_resumo = v_mod, aprofundado_em = now(),
             storage_prefix = coalesce(v_pref, storage_prefix)
       where company_slug = v_job.company_slug;
    end if;

    update public.ob_cx_site_jobs
       set status = v_status, tentativas = v_tent, liberacoes = v_lib, claim_id = null, lease_ate = null,
           reservado_usd = null, ultimo_claim = p_claim_id, proxima_em = v_prox, motivo = v_mjob
     where id = p_job_id;

    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (v_job.round_id, v_round.phase, v_evento, v_actor,
            jsonb_build_object('job_id', v_job.id, 'company_slug', v_job.company_slug, 'etapa', v_job.etapa,
                               'desfecho', v_des, 'situacao', v_sit, 'motivo', coalesce(v_mjob, v_mot),
                               'status', v_status, 'tentativas', v_tent, 'liberacoes', v_lib, 'chamadas', v_ncalls,
                               'custo_usd', v_total, 'acima_da_reserva', v_acima, 'deep_criado', v_deepn > 0));
  elsif v_deep then
    v_deepn := case when exists (select 1 from public.ob_cx_site_jobs
                                  where round_id = v_job.round_id and company_slug = v_job.company_slug
                                    and etapa = 'deep') then 0 else 1 end;
  end if;

  return jsonb_build_object(
    'dry_run', p_dry_run,
    'job_id', p_job_id,
    'round_id', v_job.round_id,
    'company_slug', v_job.company_slug,
    'etapa', v_job.etapa,
    'replay', false,
    'claim_perdido', false,
    'desfecho', v_des,
    'evento', v_evento,
    'status', v_status,
    'motivo', v_mjob,
    'situacao', v_sit,
    'tentativas', v_tent,
    'liberacoes', v_lib,
    'deep_criado', v_deepn > 0,
    'chamadas', v_ncalls,
    'custo_usd', v_total,
    'acima_da_reserva', v_acima,
    'gasto_depois_usd', v_round.spent_usd + case when p_dry_run then 0 else v_total end,
    'teto_usd', v_round.budget_usd);
end;
$$;


comment on function public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean) is
  'O ESCRITOR UNICO da leitura do site (v4, 042e): cache (com aprofundar e redireciona_outro_dominio; a leitura nova '
  'zera invalidado_em), custo de cada chamada com os tokens da IA (sempre - lease perdido inclusive, e o presumido daquele '
  'claim e liquidado), spent_usd, o deep (aprofundar) e UM evento site_*. A decisao da home passa no validador '
  'ob_cx_site_decisao_erro (RF-09) e e da VERSAO 2; aprofundar segue o RF-14. O deep leva lido_em: leitura trocada = '
  'cancelado/leitura_trocada. Idempotente por (job, claim). dry_run DEFAULT true.';

-- -----------------------------------------------------------------------------
-- 5) ob_cx_site_reler - invalidar a leitura de empresas e reabrir os jobs home numa rodada ativa
-- -----------------------------------------------------------------------------
-- Util de verdade (o dono quer o site lido de novo: mudou, ou a leitura antiga foi feita com outra regra) e o caminho da
-- releitura do review da 3.0. Para cada empresa da lista: a leitura em cache e INVALIDADA (invalidado_em = agora; a
-- validade gerada cai junto e a claim deixa de reaproveitar), nunca apagada. Com p_round_id (rodada ATIVA): o job home da
-- empresa e reaberto (feito/falhou/cancelado -> pendente, tentativas e devolucoes zeradas: e um pedido novo) ou criado;
-- em voo fica como esta (o apply dele grava a leitura nova); pendente ja esta na fila. Trava: jobs (FOR UPDATE) -> rodada
-- (pela FK do evento) -> cache, a ordem do apply. Um evento site_releitura_pedida, so com contadores.
create or replace function public.ob_cx_site_reler(
  p_company_slugs text[],
  p_round_id      uuid    default null,
  p_actor         text    default 'ob-cx-site',
  p_dry_run       boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_actor   text := btrim(coalesce(p_actor, ''));
  v_slugs   text[];
  v_round   public.ob_cx_rounds%rowtype;
  v_job     public.ob_cx_site_jobs%rowtype;
  v_s       text;
  v_inval   int := 0;
  v_reab    int := 0;
  v_criados int := 0;
  v_fila    int := 0;
  v_voo     int := 0;
  v_semcad  int := 0;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' or char_length(v_actor) > 60 then
    raise exception 'autor_obrigatorio: diga quem pede a releitura (ate 60 caracteres)' using errcode = '22023';
  end if;
  select array_agg(distinct btrim(s) order by btrim(s)) into v_slugs
    from unnest(coalesce(p_company_slugs, '{}'::text[])) s where nullif(btrim(s), '') is not null;
  if v_slugs is null or cardinality(v_slugs) > 500 then
    raise exception 'empresas_obrigatorias: diga de 1 a 500 empresas (company_slug)' using errcode = '22023';
  end if;
  if p_round_id is not null then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
    if not found then
      raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
    end if;
    if not public.ob_cx_site_rodada_ativa(p_round_id) then
      raise exception 'rodada_inativa: a rodada % nao anda a fila do site (enriquecendo e autorizada)', p_round_id
        using errcode = '22023';
    end if;
  end if;

  foreach v_s in array v_slugs loop
    if not exists (select 1 from public.ob_cx_companies c where c.company_slug = v_s) then
      v_semcad := v_semcad + 1;
      continue;
    end if;
    if p_round_id is not null then
      if p_dry_run then
        select * into v_job from public.ob_cx_site_jobs
         where round_id = p_round_id and company_slug = v_s and etapa = 'home';
      else
        select * into v_job from public.ob_cx_site_jobs
         where round_id = p_round_id and company_slug = v_s and etapa = 'home' for update;
      end if;
      if not found then
        v_criados := v_criados + 1;
        if not p_dry_run then
          insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) values (p_round_id, v_s, 'home');
        end if;
      elsif v_job.status = 'pendente' then
        v_fila := v_fila + 1;
      elsif v_job.status = 'em_voo' then
        v_voo := v_voo + 1;
      else
        v_reab := v_reab + 1;
        if not p_dry_run then
          update public.ob_cx_site_jobs
             set status = 'pendente', motivo = null, proxima_em = null, tentativas = 0, liberacoes = 0
           where id = v_job.id;
        end if;
      end if;
    end if;
    if exists (select 1 from public.ob_cx_sites x where x.company_slug = v_s and x.invalidado_em is null) then
      v_inval := v_inval + 1;
      if not p_dry_run then
        update public.ob_cx_sites set invalidado_em = now() where company_slug = v_s and invalidado_em is null;
      end if;
    end if;
  end loop;

  if not p_dry_run and p_round_id is not null then
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'site_releitura_pedida', v_actor,
            jsonb_build_object('empresas', cardinality(v_slugs), 'cache_invalidado', v_inval, 'jobs_reabertos', v_reab,
                               'jobs_criados', v_criados, 'ja_na_fila', v_fila, 'em_voo', v_voo, 'sem_cadastro', v_semcad));
  end if;

  return jsonb_build_object(
    'dry_run', p_dry_run,
    'round_id', p_round_id,
    'empresas', cardinality(v_slugs),
    'cache_invalidado', v_inval,
    'jobs_reabertos', v_reab,
    'jobs_criados', v_criados,
    'ja_na_fila', v_fila,
    'em_voo', v_voo,
    'sem_cadastro', v_semcad);
end;
$$;

comment on function public.ob_cx_site_reler(text[], uuid, text, boolean) is
  'Invalida a leitura do site de 1 a 500 empresas (invalidado_em; a validade gerada cai junto, nada e apagado) e, com '
  'p_round_id de uma rodada ATIVA, reabre (ou cria) o job home delas. Em voo fica; pendente ja esta na fila. Um evento '
  'site_releitura_pedida so com contadores. dry_run DEFAULT true.';

-- -----------------------------------------------------------------------------
-- 6) Blindagem (a guarda 006 e o caso 36 da 040 cobrem pelo prefixo)
-- -----------------------------------------------------------------------------
revoke all on function public.ob_cx_site_motivos_bom_alvo() from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_motivo_legivel(text) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_decisao_erro(jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_site_reler(text[], uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean) to service_role;
grant execute on function public.ob_cx_site_reler(text[], uuid, text, boolean) to service_role;
