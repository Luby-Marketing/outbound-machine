-- =============================================================================
-- 056_ob_cx_site_local_calls.sql  -  migration ob_cx_site_v9a_calls_local
-- Tarefa 9.0 de prd-site-empresa-e-ofertas (o leitor local da home) - as FONTES DE CUSTO do leitor local em
-- ob_cx_site_calls (revisao de 26/10, decisoes A e B da dona):
--   local_scrape | local_batch | local_robots  - o crawl4ai no computador de quem roda a analise: sem creditos, sem
--                                                modelo, US$ 0 (os pares de crawl4ai_scrape | _batch | _robots);
--   claude_code_site_home | claude_code_site_deep - o claude -p da pessoa (Sonnet): o modelo real, os tokens, US$ 0 e o
--                                                EQUIVALENTE EM API (coluna nova equivalente_api_usd: o total_cost_usd que
--                                                o claude -p informa - mede a cota, NAO e cobrado, nunca entra no gasto).
-- As fontes da nuvem (crawl4ai_*, openrouter_site_*) ficam, para o historico (433 linhas em 26/10).
-- Aplicada SOZINHA porque troca CHECKs (drop + add na mesma alteracao, como a 041c e a 039a). As linhas vivas sao todas
-- da nuvem: os CHECKs novos aceitam cada uma (a regra delas nao muda) - conferido antes pela guarda (md5 dos 3 CHECKs da
-- 042e) e, depois, pelo proprio ADD CONSTRAINT (valida a tabela inteira). Nenhum objeto removido.
-- =============================================================================

do $guarda$
declare v text;
begin
  select string_agg(conname || ':' || md5(pg_get_constraintdef(oid)), ',' order by conname) into v
    from pg_constraint
   where conrelid = 'public.ob_cx_site_calls'::regclass
     and conname in ('ob_cx_site_calls_fonte_check', 'ob_cx_site_calls_fonte_campos_check', 'ob_cx_site_calls_tokens_check');
  if v is distinct from 'ob_cx_site_calls_fonte_campos_check:cc103a28fed49189abb3988eea7db9b6,ob_cx_site_calls_fonte_check:5efce14a95f772a01d0986b5c9d1c579,ob_cx_site_calls_tokens_check:60320462722297c031f8303659a2cdf1' then
    raise exception 'guarda_056: os CHECKs de ob_cx_site_calls nao sao os da 042e (%)', v;
  end if;
  if exists (select 1 from information_schema.columns
              where table_schema = 'public' and table_name = 'ob_cx_site_calls' and column_name = 'equivalente_api_usd') then
    raise exception 'guarda_056: a coluna equivalente_api_usd ja existe';
  end if;
end $guarda$;

alter table public.ob_cx_site_calls
  add column equivalente_api_usd numeric,
  drop constraint ob_cx_site_calls_fonte_check,
  add constraint ob_cx_site_calls_fonte_check check (fonte = any (array[
    'crawl4ai_scrape', 'crawl4ai_batch', 'crawl4ai_robots', 'openrouter_site_home', 'openrouter_site_deep',
    'local_scrape', 'local_batch', 'local_robots', 'claude_code_site_home', 'claude_code_site_deep'])),
  drop constraint ob_cx_site_calls_fonte_campos_check,
  add constraint ob_cx_site_calls_fonte_campos_check check (case
    when fonte like 'crawl4ai\_%' then creditos is not null and creditos >= 0 and modelo_usado is null
    when fonte like 'local\_%' then creditos is null and modelo_usado is null
    else creditos is null and char_length(btrim(coalesce(modelo_usado, ''))) between 1 and 100
  end),
  drop constraint ob_cx_site_calls_tokens_check,
  add constraint ob_cx_site_calls_tokens_check check (
    num_nulls(tokens_entrada, tokens_saida, tokens_raciocinio) = 3
    or ((fonte like 'openrouter\_%' or fonte like 'claude\_code\_%')
        and coalesce(tokens_entrada, 0) >= 0 and coalesce(tokens_saida, 0) >= 0 and coalesce(tokens_raciocinio, 0) >= 0)),
  add constraint ob_cx_site_calls_local_check check (
    (fonte not like 'local\_%' and fonte not like 'claude\_code\_%') or (cost_usd = 0 and cost_usd_exato = 0)),
  add constraint ob_cx_site_calls_equivalente_check check (
    equivalente_api_usd is null
    or (fonte like 'claude\_code\_%' and equivalente_api_usd >= 0 and equivalente_api_usd <= 1000));

comment on column public.ob_cx_site_calls.equivalente_api_usd is
  'So na IA do leitor local (claude_code_site_*): o equivalente em API que o claude -p informa (total_cost_usd). Mede a cota '
  'da assinatura da pessoa; NAO e cobrado e nunca entra em cost_usd nem no gasto da rodada (9.0).';
