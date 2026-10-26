-- =============================================================================
-- 042b_ob_cx_site_decisao.sql  -  migration ob_cx_site_v3b_decisao (tarefa 3.0 de prd-site-empresa-e-ofertas)
--
-- O que a 3.0 precisa no banco ANTES de gravar decisao real (herdado do review da 2.0, m7 - 03_task.md):
--   * ob_cx_site_decisao_erro(jsonb) / ob_cx_site_decisao_ok(jsonb): o validador IMUTAVEL do conteudo da decisao, no
--     molde dos validadores da 1.0 (ob_offers_luby_ausencia & cia). Fecha as chaves (os campos do RF-09, nem uma a mais),
--     os valores de cada campo, o tamanho de cada trecho de evidencia (8 a 300 caracteres) e o endereco de cada
--     evidencia (http/https), em TODOS os niveis (campos de um valor e os itens das listas). Nada de texto livre de
--     pagina: o unico texto da pagina que entra sao os trechos curtos, e o unico texto do modelo e o motivo (ate 300).
--     E a definicao fechada com a dona: concorrente nunca e potencial cliente (nem bom alvo).
--   * CHECK ob_cx_sites_decisao_conteudo_check (add constraint, sem DROP): a mesma regra na tabela.
--   * ob_cx_site_apply (v3): = 041d + o validador na home (resultado_invalido com o codigo da regra, nunca o valor) + o
--     RF-14 imposto no banco (aprofundar so com bom alvo = sim, ou nao com confianca baixa, e nunca concorrente).
--   * ob_cx_site_cancel(p_round_id, p_actor, p_dry_run default true): a acao `cancel` da edge (techspec). Fecha os jobs
--     pendente/em_voo da rodada como cancelado/rodada_cancelada; a reserva de um em_voo vira PRESUMIDO (causa
--     'cancelado' - 042c): a edge pode estar no meio dele e o apply atrasado liquida com o custo real (CX-97). Trava na
--     ordem do apply (job FOR UPDATE -> rodada, pela FK do evento): sem ciclo. Um evento site_cancelado. NAO para a
--     rodada (quem para e o enriquecimento_cancelado da ob-cx-enrich, que tira a rodada de ativa): fecha a fila dela.
--
-- O formato da decisao (versao 1), gravado so pela edge ob-cx-site e conferido aqui:
--   { versao: 1,
--     setor | vende | publico | potencial_cliente | concorrente | setor_regulado | ti_propria:
--         null (nao da para saber, ou descartado) | {valor, trecho, url},
--     bom_alvo: null | {valor: sim|nao, motivo, confianca: alta|media|baixa, trecho, url},
--     sinais_legado: [{valor, trecho, url}] (ate 10),  paises: [{valor: ISO-2, trecho, url}] (ate 30, sem repetir),
--     idioma_site: null | ISO 639-1,
--     descartados: [campos que o modelo afirmou e a evidencia NAO achou na pagina],
--     ajustes: [codigos de coerencia impostos pela edge, ex. concorrente_nao_e_cliente] }
-- valor: setor da lista ob_cx_setores(); vende produto_proprio|servico|ambos; publico empresas|consumidor|ambos; os
-- outros sim|nao. "nao da para saber" e null, nunca um "nao" (RF-11 e a definicao da dona).
--
-- Nada vivo muda: ob_cx_sites esta vazia (o CHECK novo nao tem linha para recusar), a edge ainda nao existe e o apply
-- so e chamado por ela. Sem DROP nem TRUNCATE (o CHECK de causa dos presumidos, com DROP CONSTRAINT, vai sozinho na 042c).
-- Contratos CX-100.. em conexoes/README.md.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) O validador da decisao (m7): devolve o PRIMEIRO problema como codigo, ou NULL
-- -----------------------------------------------------------------------------
-- O codigo nunca carrega o valor (so o nome da chave/campo, cortado): a mensagem de erro do apply vai para log.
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
  if p_decisao -> 'versao' is distinct from '1'::jsonb then
    return 'versao_invalida';
  end if;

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
         or char_length(btrim(v_e ->> 'motivo')) not between 1 and 300 then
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
  return null;
end;
$$;

comment on function public.ob_cx_site_decisao_erro(jsonb) is
  'Validador da decisao da home (RF-09, review m7 da 2.0): o PRIMEIRO problema como codigo (nunca o valor), ou NULL. '
  'Chaves fechadas, valores por campo, trecho 8-300 e url http(s) em toda evidencia (campos e itens das listas), paises '
  'ISO-2 sem repetir, idioma ISO 639-1, descartados/ajustes fechados, concorrente nunca potencial cliente nem bom alvo.';

create or replace function public.ob_cx_site_decisao_ok(p_decisao jsonb)
returns boolean
language sql
immutable
parallel safe
set search_path = ''
as $$
  select public.ob_cx_site_decisao_erro(p_decisao) is null
$$;

comment on function public.ob_cx_site_decisao_ok(jsonb) is
  'CHECK ob_cx_sites_decisao_conteudo_check: a decisao passa em ob_cx_site_decisao_erro (que diz o porque).';

-- -----------------------------------------------------------------------------
-- 2) O CHECK (add constraint, sem DROP). ob_cx_sites esta vazia.
-- -----------------------------------------------------------------------------
alter table public.ob_cx_sites
  add constraint ob_cx_sites_decisao_conteudo_check check (decisao is null or public.ob_cx_site_decisao_ok(decisao));

-- -----------------------------------------------------------------------------
-- 3) ob_cx_site_apply (v3) - o ESCRITOR UNICO: = 041d + o validador da decisao + o RF-14 no banco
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
                                     'aprofundar','motivo','lido_em'];
  c_ckeys   constant text[] := array['fonte','creditos','cost_usd','modelo','paginas','ok','motivo','status_http',
                                     'duracao_ms'];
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
  v_des    := p_resultado ->> 'desfecho';
  v_sit    := p_resultado ->> 'situacao';
  v_url    := nullif(btrim(p_resultado ->> 'url_lida'), '');
  v_dec    := case when jsonb_typeof(p_resultado -> 'decisao') = 'object' then p_resultado -> 'decisao' end;
  v_resumo := case when jsonb_typeof(p_resultado -> 'resumo') = 'object' then p_resultado -> 'resumo' end;
  v_mod    := nullif(btrim(p_resultado ->> 'modelo'), '');
  v_pref   := nullif(btrim(p_resultado ->> 'storage_prefix'), '');
  v_aprof  := coalesce((p_resultado ->> 'aprofundar')::boolean, false);
  v_mot    := p_resultado ->> 'motivo';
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
    foreach v_k in array array['creditos','cost_usd','paginas','status_http','duracao_ms'] loop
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
         or v_e ? 'cost_usd' or v_e ? 'modelo' then
        raise exception 'custo_invalido: chamada do crawl4ai leva creditos >= 0 (e nao cost_usd nem modelo)' using errcode = '22023';
      end if;
      v_exato := (v_e ->> 'creditos')::numeric * (c_par ->> 'credito_usd')::numeric;
    else
      if (v_e ->> 'cost_usd') is null or (v_e ->> 'cost_usd')::numeric not between 0 and 1000
         or char_length(btrim(coalesce(v_e ->> 'modelo', ''))) not between 1 and 100 or v_e ? 'creditos' then
        raise exception 'custo_invalido: chamada de IA leva cost_usd >= 0 e o modelo usado (e nao creditos)' using errcode = '22023';
      end if;
      v_exato := (v_e ->> 'cost_usd')::numeric;
    end if;
    foreach v_k in array array['paginas','status_http','duracao_ms'] loop
      if (v_e ->> v_k) is not null and (v_e ->> v_k)::numeric <> trunc((v_e ->> v_k)::numeric) then
        raise exception 'custo_invalido: % e inteiro', v_k using errcode = '22023';
      end if;
    end loop;
    if (v_e ->> 'paginas') is not null and (v_e ->> 'paginas')::numeric not between 0 and 100
       or (v_e ->> 'status_http') is not null and (v_e ->> 'status_http')::numeric not between 100 and 599
       or (v_e ->> 'duracao_ms') is not null and (v_e ->> 'duracao_ms')::numeric not between 0 and 2000000000 then
      raise exception 'custo_invalido: paginas 0-100, status_http 100-599, duracao_ms >= 0' using errcode = '22023';
    end if;
    v_cob := ceil(v_exato * 10000) / 10000;
    v_total := v_total + v_cob;
    v_ncalls := v_ncalls + 1;
    v_calls := v_calls || jsonb_build_array(jsonb_build_object(
      'fonte', v_fonte, 'creditos', v_e -> 'creditos', 'paginas', v_e -> 'paginas', 'exato', v_exato, 'cobrado', v_cob,
      'modelo', nullif(btrim(v_e ->> 'modelo'), ''), 'ok', v_e -> 'ok', 'motivo', v_e -> 'motivo',
      'status_http', v_e -> 'status_http', 'duracao_ms', v_e -> 'duracao_ms'));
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
    -- m7 (review da 2.0, 042b): o conteudo da decisao e o do RF-09, fechado - o codigo da regra, nunca o valor
    if v_dec is not null then
      v_txt := public.ob_cx_site_decisao_erro(v_dec);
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
    if v_sit is not null or v_dec is not null or v_aprof or v_url is not null then
      raise exception 'resultado_invalido: situacao, url_lida, decisao e aprofundar sao da etapa home' using errcode = '22023';
    end if;
  elsif v_sit is not null or v_dec is not null or v_resumo is not null or v_aprof then
    raise exception 'resultado_invalido: % nao leva situacao, decisao, resumo nem aprofundar', v_des using errcode = '22023';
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
                                         cost_usd_exato, modelo_usado, ok, motivo, status_http, duracao_ms, actor)
    select v_job.round_id, v_job.id, p_claim_id, v_job.company_slug, x.fonte, x.creditos, x.paginas, x.cobrado, x.exato,
           x.modelo, x.ok, x.motivo, x.status_http, x.duracao_ms, v_actor
      from jsonb_to_recordset(v_calls) as x(fonte text, creditos numeric, paginas smallint, exato numeric,
                                            cobrado numeric, modelo text, ok boolean, motivo text,
                                            status_http smallint, duracao_ms integer);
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
                                          modelo_home, modelo_resumo, motivo, lido_em, aprofundado_em, aprofundar)
      values (v_job.company_slug, v_web, v_url, v_sit, v_dec, null, v_pref,
              case when v_dec is not null then v_mod end, null, v_mot, now(), null, v_aprof)
      on conflict (company_slug) do update
         set url_cadastro = excluded.url_cadastro, url_lida = excluded.url_lida, situacao = excluded.situacao,
             decisao = excluded.decisao, resumo = null, storage_prefix = excluded.storage_prefix,
             modelo_home = excluded.modelo_home, modelo_resumo = null, motivo = excluded.motivo,
             lido_em = excluded.lido_em, aprofundado_em = null, aprofundar = excluded.aprofundar;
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
  'O ESCRITOR UNICO da leitura do site (v3, 042b): cache (com aprofundar), custo de cada chamada (sempre - lease perdido '
  'inclusive, e o presumido daquele claim e liquidado), spent_usd, o deep (aprofundar) e UM evento site_*. A decisao da '
  'home passa no validador ob_cx_site_decisao_erro (RF-09) e aprofundar segue o RF-14. O deep leva lido_em: leitura '
  'trocada = cancelado/leitura_trocada. Idempotente por (job, claim). dry_run DEFAULT true.';

-- -----------------------------------------------------------------------------
-- 4) ob_cx_site_cancel - a acao `cancel` da edge: fecha a fila do site de UMA rodada
-- -----------------------------------------------------------------------------
-- pendente e em_voo -> cancelado/rodada_cancelada (os tres campos do lease limpos). A reserva de um em_voo vira
-- PRESUMIDO (causa 'cancelado', 042c) - com lease valido a edge pode estar no meio dele, com lease vencido ela pode ter
-- gastado antes de morrer: nunca volta ao saldo o que pode ter sido pago (CX-97). O apply atrasado daquele claim cai em
-- claim_perdido, grava o custo real e liquida o presumido. Trava os jobs (FOR UPDATE, por id) e so depois toca a rodada
-- (a FK do evento): a mesma ordem do apply, sem ciclo. NAO tira a rodada de ativa - isso e o enriquecimento_cancelado
-- (ob-cx-enrich cancel); a resposta diz se ela continua ativa.
create or replace function public.ob_cx_site_cancel(
  p_round_id uuid,
  p_actor    text    default 'ob-cx-site',
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_actor  text := btrim(coalesce(p_actor, ''));
  v_round  public.ob_cx_rounds%rowtype;
  v_job    public.ob_cx_site_jobs%rowtype;
  v_pend   int := 0;
  v_voo    int := 0;
  v_presum numeric := 0;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' or char_length(v_actor) > 60 then
    raise exception 'autor_obrigatorio: diga quem cancela (ate 60 caracteres)' using errcode = '22023';
  end if;
  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', coalesce(p_round_id::text, 'NULL') using errcode = '22023';
  end if;

  for v_job in execute
      'select j.* from public.ob_cx_site_jobs j where j.round_id = $1 and j.status in (''pendente'',''em_voo'') order by j.id'
      || case when p_dry_run then '' else ' for update of j' end
    using p_round_id
  loop
    if v_job.status = 'pendente' then
      v_pend := v_pend + 1;
    else
      v_voo := v_voo + 1;
      v_presum := v_presum + coalesce(v_job.reservado_usd, 0);
    end if;
    if not p_dry_run then
      if v_job.status = 'em_voo' then
        insert into public.ob_cx_site_presumidos (claim_id, job_id, round_id, usd, causa)
        values (v_job.claim_id, v_job.id, v_job.round_id, v_job.reservado_usd, 'cancelado')
        on conflict (claim_id) do nothing;
      end if;
      update public.ob_cx_site_jobs
         set status = 'cancelado', motivo = 'rodada_cancelada', claim_id = null, lease_ate = null,
             reservado_usd = null, proxima_em = null
       where id = v_job.id;
    end if;
  end loop;

  if not p_dry_run and v_pend + v_voo > 0 then
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'site_cancelado', v_actor,
            jsonb_build_object('pendentes', v_pend, 'em_voo', v_voo, 'presumido_usd', v_presum));
  end if;

  return jsonb_build_object(
    'dry_run', p_dry_run,
    'round_id', p_round_id,
    'cancelados', v_pend + v_voo,
    'pendentes', v_pend,
    'em_voo', v_voo,
    'presumido_usd', v_presum,
    'rodada_ativa', public.ob_cx_site_rodada_ativa(p_round_id));
end;
$$;

comment on function public.ob_cx_site_cancel(uuid, text, boolean) is
  'Fecha a fila do site de UMA rodada (acao cancel da ob-cx-site): pendente/em_voo -> cancelado/rodada_cancelada; a '
  'reserva do em_voo vira presumido (causa cancelado) ate o apply atrasado liquidar. Trava job -> rodada. Um evento '
  'site_cancelado. Nao tira a rodada de ativa (enriquecimento_cancelado). dry_run DEFAULT true.';

-- -----------------------------------------------------------------------------
-- 5) Blindagem (a guarda 006 e o caso 36 da 040 cobrem pelo prefixo)
-- -----------------------------------------------------------------------------
-- os validadores sao ajudantes (o CHECK e o apply rodam como o dono): fechados para todos os papeis
revoke all on function public.ob_cx_site_decisao_erro(jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_decisao_ok(jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_site_cancel(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean) to service_role;
grant execute on function public.ob_cx_site_cancel(uuid, text, boolean) to service_role;
