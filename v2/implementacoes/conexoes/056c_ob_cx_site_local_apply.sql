-- =============================================================================
-- 056c_ob_cx_site_local_apply.sql  -  migration ob_cx_site_v9c_apply_local
-- Tarefa 9.0 de prd-site-empresa-e-ofertas - o escritor unico e a vista do custo aceitam as fontes do leitor local (056),
-- e a conferencia do segredo da edge fina.
--   1. ob_cx_site_apply (v9): a lista de fontes com local_* e claude_code_site_*; local_* sem creditos, dinheiro, modelo
--      nem tokens (custo 0); claude_code_* com o modelo, US$ 0 (recusa outro valor) e o equivalente em API
--      (equivalente_api_usd, 0-1000, so nelas); a coluna nova gravada em ob_cx_site_calls. O resto do apply NAO muda (o
--      desfecho, as tentativas, o RF-11/14, o cache): no leitor local nenhuma devolucao custa dinheiro, entao o limite que
--      vale e o das liberacoes (5, com recuo) - a regra "a cota conta tentativa" e da 11.0 (README, Dividas).
--   2. ob_cx_cost_daily: a coluna nova equivalente_api_usd NO FIM (a soma da coluna, so do ramo do site; 0 nos outros) -
--      as fontes locais aparecem com custo_usd 0 e o equivalente a parte, nunca somado ao dinheiro.
--   3. ob_cx_site_local_confere(p_segredo) (nova): a edge fina ob-cx-site-local pergunta ao banco se o header
--      x-cx-site-local e o segredo CX_SITE_LOCAL_SECRET do Vault - o segredo nao fica no ambiente da edge nem passa por
--      ela; secret_ausente (configuracao) x secret_lookup_failed (passageiro). So o service_role executa.
-- Guarda de md5 do apply vivo; prova reversa no 09_task.md. Nenhum objeto removido.
-- =============================================================================

do $guarda$
declare v text;
begin
  select string_agg(p.proname || ':' || md5(p.prosrc), ',' order by p.proname) into v
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname in ('ob_cx_site_apply');
  if v is distinct from 'ob_cx_site_apply:2ae5fdf1fdbf3abf65ac3056eb15c391' then
    raise exception 'guarda_056c: o corpo vivo nao e o que esta migration conhece (%)', v;
  end if;
end $guarda$;

do $guarda2$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'ob_cx_site_calls' and column_name = 'equivalente_api_usd') then
    raise exception 'guarda_056c: aplicar a 056 antes (a coluna equivalente_api_usd)';
  end if;
  if md5(pg_get_viewdef('public.ob_cx_cost_daily'::regclass)) <> '1b1bd4d6e89e5d41e047527a96b5753b' then
    raise exception 'guarda_056c: ob_cx_cost_daily nao e a da 041';
  end if;
  if to_regprocedure('public.ob_cx_site_local_confere(text)') is not null then
    raise exception 'guarda_056c: ob_cx_site_local_confere ja existe';
  end if;
end $guarda2$;

-- 1. o apply (corpo vivo com as trocas de _056_trocas.json)
CREATE OR REPLACE FUNCTION public.ob_cx_site_apply(p_job_id uuid, p_claim_id uuid, p_resultado jsonb, p_custo jsonb DEFAULT '[]'::jsonb, p_actor text DEFAULT 'ob-cx-site'::text, p_dry_run boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '5s'
AS $function$
declare
  c_par     constant jsonb := public.ob_cx_site_parametros();
  c_chaves  constant text[] := array['desfecho','situacao','url_lida','decisao','modelo','resumo','storage_prefix',
                                     'aprofundar','motivo','lido_em','redirecionado'];
  c_ckeys   constant text[] := array['fonte','creditos','cost_usd','modelo','paginas','ok','motivo','status_http',
                                     'duracao_ms','tokens_entrada','tokens_saida','tokens_raciocinio','equivalente_api_usd'];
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
                               'tokens_raciocinio','equivalente_api_usd'] loop
      if coalesce(jsonb_typeof(v_e -> v_k), 'null') not in ('number','null') then
        raise exception 'custo_invalido: % e numero', v_k using errcode = '22023';
      end if;
    end loop;
    v_fonte := v_e ->> 'fonte';
    -- 9.0: as fontes do leitor local (local_* = o crawl4ai no computador; claude_code_site_* = o claude -p da pessoa)
    if v_fonte is null or v_fonte not in ('crawl4ai_scrape','crawl4ai_batch','crawl4ai_robots',
                                         'openrouter_site_home','openrouter_site_deep',
                                         'local_scrape','local_batch','local_robots',
                                         'claude_code_site_home','claude_code_site_deep') then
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
         or v_e ? 'cost_usd' or v_e ? 'modelo' or v_e ? 'tokens_entrada' or v_e ? 'tokens_saida' or v_e ? 'tokens_raciocinio'
         or v_e ? 'equivalente_api_usd' then
        raise exception 'custo_invalido: chamada do crawl4ai leva creditos >= 0 (e nao cost_usd, modelo nem tokens)' using errcode = '22023';
      end if;
      v_exato := (v_e ->> 'creditos')::numeric * (c_par ->> 'credito_usd')::numeric;
    elsif v_fonte like 'local\_%' then
      -- 9.0: a leitura no computador de quem roda a analise - sem credito, sem dinheiro, sem modelo e sem tokens
      if v_e ? 'creditos' or v_e ? 'cost_usd' or v_e ? 'modelo' or v_e ? 'tokens_entrada' or v_e ? 'tokens_saida'
         or v_e ? 'tokens_raciocinio' or v_e ? 'equivalente_api_usd' then
        raise exception 'custo_invalido: a leitura local nao leva creditos, cost_usd, modelo, tokens nem equivalente_api_usd' using errcode = '22023';
      end if;
      v_exato := 0;
    else
      if (v_e ->> 'cost_usd') is null or (v_e ->> 'cost_usd')::numeric not between 0 and 1000
         or char_length(btrim(coalesce(v_e ->> 'modelo', ''))) not between 1 and 100 or v_e ? 'creditos' then
        raise exception 'custo_invalido: chamada de IA leva cost_usd >= 0 e o modelo usado (e nao creditos)' using errcode = '22023';
      end if;
      -- 9.0: o claude -p da pessoa custa US$ 0 (a assinatura); o equivalente em API mede a cota, so nele, e nunca entra no gasto
      if v_fonte like 'claude\_code\_%' and (v_e ->> 'cost_usd')::numeric <> 0 then
        raise exception 'custo_invalido: a IA do leitor local custa US$ 0 (o equivalente em API vai em equivalente_api_usd)' using errcode = '22023';
      end if;
      if v_e ? 'equivalente_api_usd' and (v_fonte not like 'claude\_code\_%'
         or (v_e ->> 'equivalente_api_usd') is null or (v_e ->> 'equivalente_api_usd')::numeric not between 0 and 1000) then
        raise exception 'custo_invalido: equivalente_api_usd (0 a 1000) so na IA do leitor local (claude_code_*)' using errcode = '22023';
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
      'tokens_saida', v_e -> 'tokens_saida', 'tokens_raciocinio', v_e -> 'tokens_raciocinio',
      'equivalente_api_usd', v_e -> 'equivalente_api_usd'));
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
    -- RF-14 no banco (042b): aprofundar so com bom alvo = sim, ou nao com confianca baixa - e nunca concorrente.
    -- 5.0 (decisao 13 da dona, a rede de protecao): tambem o "nao" de quem e potencial cliente (e nao e concorrente)
    if v_aprof and (v_dec #>> '{concorrente,valor}' = 'sim'
                    or not coalesce(v_dec #>> '{bom_alvo,valor}' = 'sim'
                                    or (v_dec #>> '{bom_alvo,valor}' = 'nao' and v_dec #>> '{bom_alvo,confianca}' = 'baixa')
                                    or (v_dec #>> '{bom_alvo,valor}' = 'nao' and v_dec #>> '{potencial_cliente,valor}' = 'sim'),
                                    false)) then
      raise exception 'resultado_invalido: aprofundar so com bom alvo = sim, ou nao com confianca baixa ou de potencial cliente, e nunca concorrente (RF-14)'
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
    -- 044c (m7 do review da 2.0): o conteudo do resumo e o do RF-16, fechado - o codigo da regra, nunca o valor
    v_txt := public.ob_cx_site_resumo_erro(v_resumo);
    if v_txt is not null then
      raise exception 'resultado_invalido: resumo fora do contrato do RF-16 (%)', v_txt using errcode = '22023';
    end if;
    -- 044c: o Markdown da leitura mora em <company_slug>/<lido_em>/ - o prefixo de outra leitura nao e aceito
    if v_pref is not null and v_pref is distinct from public.ob_cx_site_prefixo(v_job.company_slug, v_lido) then
      raise exception 'resultado_invalido: storage_prefix e o da leitura (ob_cx_site_prefixo: <company_slug>/<lido_em>/)'
        using errcode = '22023';
    end if;
  elsif v_sit is not null or v_dec is not null or v_resumo is not null or v_aprof or v_redir is not null then
    raise exception 'resultado_invalido: % nao leva situacao, decisao, resumo, aprofundar nem redirecionado', v_des using errcode = '22023';
  end if;
  if v_pref is not null and not (v_des = 'concluido' and v_job.etapa = 'deep') then
    raise exception 'resultado_invalido: storage_prefix so no aprofundamento concluido' using errcode = '22023';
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
                                         tokens_entrada, tokens_saida, tokens_raciocinio, equivalente_api_usd)
    select v_job.round_id, v_job.id, p_claim_id, v_job.company_slug, x.fonte, x.creditos, x.paginas, x.cobrado, x.exato,
           x.modelo, x.ok, x.motivo, x.status_http, x.duracao_ms, v_actor,
           x.tokens_entrada, x.tokens_saida, x.tokens_raciocinio, x.equivalente_api_usd
      from jsonb_to_recordset(v_calls) as x(fonte text, creditos numeric, paginas smallint, exato numeric,
                                            cobrado numeric, modelo text, ok boolean, motivo text,
                                            status_http smallint, duracao_ms integer, tokens_entrada integer,
                                            tokens_saida integer, tokens_raciocinio integer, equivalente_api_usd numeric);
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
    -- 5.0 (achado da integracao, 22/10): `sem_tempo` SEM custo e o prazo do PROPRIO poll (o job chegou tarde demais para
    -- caber), nao o provedor - nao conta devolucao e volta SEM recuo: o kick do fim do poll ve o trabalho e o poll
    -- seguinte o pega com o tempo inteiro. Com recuo, a cadeia parava (o has_work dormia 5 min e so o cron de hora em
    -- hora acordava) e cada poll gastava uma devolucao de cada deep - na 5a, falhou/provedor_indisponivel, o diagnostico
    -- errado. A edge (v11) para a faixa depois dele (nada de laco no mesmo poll). Com custo, e tentativa paga (como antes).
    -- Review M3 da 5.0 (045d, apply v8): so o 1o `sem_tempo` TARDIO seguido do job nao conta. O que nao caberia nem com o
    -- poll inteiro a edge (v12) manda `sem_tempo_no_inicio`: conta e recua, e na 5a fecha falhou/nao_cabe_no_poll. E o
    -- 2o tardio seguido (o job ja tinha voltado `sem_tempo` - o poll seguinte o pega primeiro, pela ordem da claim, e ele
    -- de novo nao coube) tambem conta e recua: a rede para qualquer caminho que a edge nao saiba classificar.
    if v_total > 0 then
      v_tent := v_tent + 1;
    elsif v_mot = 'sem_tempo' and v_job.motivo is distinct from 'sem_tempo' then
      null;
    else
      v_lib := v_lib + 1;
    end if;
    if v_tent >= (c_par ->> 'tentativas_max')::int then
      v_status := 'falhou';
      v_mjob := 'tentativas_esgotadas';
      v_evento := 'site_falhou';
    elsif v_lib >= (c_par ->> 'liberacoes_max')::int then
      v_status := 'falhou';
      v_mjob := case when v_total = 0 and v_mot in ('sem_tempo', 'sem_tempo_no_inicio') then 'nao_cabe_no_poll'
                     else 'provedor_indisponivel' end;
      v_evento := 'site_falhou';
    else
      v_status := 'pendente';
      v_prox := case when v_total = 0 and v_mot = 'sem_tempo' and v_job.motivo is distinct from 'sem_tempo' then null
                     else now() + make_interval(secs => (c_par ->> 'recuo_s')::int) end;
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
        -- 044c: o deep desta rodada que ja terminou (feito, falhou ou cancelado - era da leitura ANTERIOR) volta a
        -- pendente, como um pedido novo; pendente ou em voo fica como esta
        insert into public.ob_cx_site_jobs (round_id, company_slug, etapa)
        values (v_job.round_id, v_job.company_slug, 'deep')
        on conflict (round_id, company_slug, etapa) do update
           set status = 'pendente', motivo = null, proxima_em = null, tentativas = 0, liberacoes = 0
         where public.ob_cx_site_jobs.status in ('feito', 'falhou', 'cancelado');
        get diagnostics v_deepn = row_count;
      end if;
    elsif v_des = 'concluido' and v_status = 'feito' then
      update public.ob_cx_sites
         set resumo = v_resumo, modelo_resumo = v_mod, aprofundado_em = now(), storage_prefix = v_pref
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
                                    and etapa = 'deep' and status in ('pendente', 'em_voo')) then 0 else 1 end;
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
$function$
;

-- 2. a vista do custo
create or replace view public.ob_cx_cost_daily
with (security_invoker = true) as
 SELECT ((COALESCE(r.harvested_at, r.created_at) AT TIME ZONE 'America/Sao_Paulo'::text))::date AS dia,
    r.round_id,
    ('apify_'::text || r.kind) AS fonte,
    (count(*))::integer AS chamadas,
    (COALESCE(sum(r.items_received), (0)::bigint))::integer AS itens,
    (COALESCE(sum(r.cost_usd), (0)::numeric))::numeric(12,4) AS custo_usd,
    (COALESCE(sum(r.max_charge_usd) FILTER (WHERE ((r.cost_usd IS NULL) AND ((r.status = ANY (ARRAY['iniciado'::text, 'rodando'::text, 'sucedido'::text])) OR (r.error_code = 'inicio_incerto'::text)))), (0)::numeric))::numeric(12,4) AS reservado_usd,
    (count(*) FILTER (WHERE (r.status = ANY (ARRAY['falhou'::text, 'cancelado'::text]))))::integer AS falhas,
    (0)::numeric(12,4) AS equivalente_api_usd
   FROM ob_cx_enrich_runs r
  GROUP BY (((COALESCE(r.harvested_at, r.created_at) AT TIME ZONE 'America/Sao_Paulo'::text))::date), r.round_id, ('apify_'::text || r.kind)
UNION ALL
 SELECT ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date AS dia,
    a.round_id,
    ('openrouter_'::text || a.purpose) AS fonte,
    (count(*))::integer AS chamadas,
    0 AS itens,
    (sum(a.cost_usd))::numeric(12,4) AS custo_usd,
    (0)::numeric(12,4) AS reservado_usd,
    0 AS falhas,
    (0)::numeric(12,4) AS equivalente_api_usd
   FROM ob_cx_ai_calls a
  GROUP BY (((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date), a.round_id, ('openrouter_'::text || a.purpose)
UNION ALL
 SELECT ((c.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date AS dia,
    c.round_id,
    c.fonte,
    (count(*))::integer AS chamadas,
    (COALESCE(sum(c.paginas), (0)::bigint))::integer AS itens,
    (sum(c.cost_usd))::numeric(12,4) AS custo_usd,
    (0)::numeric(12,4) AS reservado_usd,
    (count(*) FILTER (WHERE (NOT c.ok)))::integer AS falhas,
    (COALESCE(sum(c.equivalente_api_usd), (0)::numeric))::numeric(12,4) AS equivalente_api_usd
   FROM ob_cx_site_calls c
  GROUP BY (((c.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date), c.round_id, c.fonte;

comment on view public.ob_cx_cost_daily is
  'Custo por dia (America/Sao_Paulo), rodada e fonte (apify_profile, apify_company, openrouter_<finalidade>, '
  'crawl4ai_scrape|batch|robots, openrouter_site_home|deep e, desde a 9.0, as do leitor local local_scrape|batch|robots e '
  'claude_code_site_home|deep com custo 0): chamadas, itens (paginas no site), custo REAL, teto ainda preso em run aberto da '
  'Apify e equivalente_api_usd (a cota do claude -p - nao e dinheiro). security_invoker.';

-- 3. a conferencia do segredo da edge fina
create function public.ob_cx_site_local_confere(p_segredo text)
returns boolean
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_s text;
begin
  begin
    select decrypted_secret into v_s from vault.decrypted_secrets where name = 'CX_SITE_LOCAL_SECRET' limit 1;
  exception when others then
    raise exception 'secret_lookup_failed: a leitura do Vault falhou (%) - transitorio', sqlstate using errcode = '22023';
  end;
  if coalesce(v_s, '') = '' then
    raise exception 'secret_ausente: CX_SITE_LOCAL_SECRET nao esta no Vault - cadastrar (configuracao)' using errcode = '22023';
  end if;
  return p_segredo is not null and char_length(p_segredo) between 32 and 200
     and extensions.digest(p_segredo, 'sha256') = extensions.digest(v_s, 'sha256');
end
$$;

comment on function public.ob_cx_site_local_confere(text) is
  'A edge fina ob-cx-site-local confere o header x-cx-site-local contra o CX_SITE_LOCAL_SECRET do Vault (9.0). Falha '
  'fechada: secret_ausente (configuracao) x secret_lookup_failed (transitorio). So o service_role executa.';

revoke all on function public.ob_cx_site_local_confere(text) from public, anon, authenticated;
grant execute on function public.ob_cx_site_local_confere(text) to service_role;

-- a conferencia do que ficou (o md5 dos corpos novos, calculado do arquivo antes de aplicar)
do $confere$
declare v text;
begin
  select string_agg(p.proname || ':' || md5(p.prosrc), ',' order by p.proname) into v
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname in ('ob_cx_site_apply');
  if v is distinct from 'ob_cx_site_apply:64311daef783955e251e78bbc5b2a407' then
    raise exception 'confere_056c: o corpo gravado nao e o deste arquivo (%)', v;
  end if;
end $confere$;
