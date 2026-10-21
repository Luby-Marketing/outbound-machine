-- 039b_ob_offers_luby_v2_esquema.sql  -  migration ob_offers_luby_v2b_esquema (tarefa 1.0 de prd-site-empresa-e-ofertas)
--
-- O catalogo de ofertas no FORMATO 2 (RF-01..RF-03 do prd-site-empresa-e-ofertas):
--   * ob_cx_setores(): a lista fechada de setores, a mesma do esquema da decisao do site (3.0).
--   * Colunas novas em ob_offers_luby: setores, porte_minimo (POR MERCADO, ex. {"BR":200,"US":10} - decisao da dona,
--     20/10), cargos_decidem, cargos_influenciam, sinais_v2 ([{texto, onde, peso}]), mercados (codigo ISO de 2 letras).
--     As seis vem juntas ou nenhuma (formato 1 = historico; para_quem e sinais text[] ficam como estao).
--   * ob_offers_luby_events: a trilha de cada gravacao (upsert e disable). Colunas `actor`/`created_at` (a techspec
--     dizia `by`/`at`, que sao palavras-chave do SQL; o mesmo par de nomes de ob_cx_events).
--   * Tres funcoes de validacao IMUTAVEIS usadas pelos CHECKs (e pelo upsert v2, 039c): uma regra so - porte por
--     mercado, sinais com onde/peso, e a contraindicacao escrita como AUSENCIA (RF-03).
--
-- Nada vivo muda aqui: so colunas NULL novas, CHECKs que a unica linha atual (formato 1) satisfaz, uma tabela nova
-- e funcoes novas. Quem passa a escrever o formato 2 e o upsert v2 (039c).

-- -----------------------------------------------------------------------------
-- 1) A lista fechada de setores
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_setores()
returns text[]
language sql
immutable
parallel safe
set search_path = ''
as $$
  select array['servicos_financeiros', 'seguros', 'saude', 'automotivo', 'agronegocio', 'energia_utilities',
               'governo', 'logistica', 'telecomunicacoes', 'varejo', 'industria', 'educacao', 'software_produto',
               'servicos_de_ti', 'consultoria', 'outro']::text[]
$$;

comment on function public.ob_cx_setores() is
  'Lista fechada de setores (formato 2 da oferta e decisao do site). Mudar a lista = migration nova; '
  'o CHECK ob_offers_luby_setores_check e a validacao do upsert v2 leem daqui.';

-- -----------------------------------------------------------------------------
-- 2) Validadores imutaveis (CHECK e upsert usam os mesmos)
-- -----------------------------------------------------------------------------
-- Porte minimo POR MERCADO: objeto {mercado: funcionarios}. Chave so de mercado da oferta; valor numero inteiro
-- de 0 a 10.000.000. Mercado sem chave = sem minimo. CASE garante a ordem: nao converte texto em numero.
-- coalesce(... = any ..., false): com um NULL dentro de p_mercados o "= any" daria NULL, e o CASE seguiria adiante.
create or replace function public.ob_offers_luby_porte_ok(p_porte jsonb, p_mercados text[])
returns boolean
language sql
immutable
parallel safe
set search_path = ''
as $$
  select case
    when p_porte is null or jsonb_typeof(p_porte) <> 'object' then false
    else not exists (
      select 1
        from jsonb_each(p_porte) e
       where case
               when not coalesce(e.key = any (p_mercados), false) then true
               when jsonb_typeof(e.value) <> 'number' then true
               else (e.value)::numeric <> trunc((e.value)::numeric)
                    or (e.value)::numeric < 0
                    or (e.value)::numeric > 10000000
             end)
  end
$$;

-- Sinais do formato 2: lista nao vazia de objetos com EXATAMENTE texto (nao vazio), onde (perfil|empresa|site) e
-- peso (forte|medio).
create or replace function public.ob_offers_luby_sinais_ok(p_sinais jsonb)
returns boolean
language sql
immutable
parallel safe
set search_path = ''
as $$
  select case
    when p_sinais is null or jsonb_typeof(p_sinais) <> 'array' then false
    when jsonb_array_length(p_sinais) = 0 then false
    else not exists (
      select 1
        from jsonb_array_elements(p_sinais) s
       where case
               when jsonb_typeof(s) <> 'object' then true
               else not coalesce(
                      s ?& array['texto', 'onde', 'peso']
                      and (select count(*) from jsonb_object_keys(s)) = 3
                      and jsonb_typeof(s -> 'texto') = 'string'
                      and btrim(s ->> 'texto') <> ''
                      and (s ->> 'onde') in ('perfil', 'empresa', 'site')
                      and (s ->> 'peso') in ('forte', 'medio'),
                      false)
             end)
  end
$$;

-- RF-03: contraindicacao e algo QUE SE VE, nunca a ausencia de algo. Devolve o PRIMEIRO item escrito como ausencia
-- (ou NULL). O texto e normalizado antes do regex - minusculas (lower) e acento tirado por translate, que nao depende
-- do locale -, entao "Não tem", "nao tem" e "NÃO TÊM" sao o mesmo caso. A fronteira de palavra e explicita
-- ([^a-z0-9] ou borda): "semana", "semestre", "sempre" e "assembleia" NAO casam com "sem".
-- Portugues: sem, nenhum(a), falta de, ausencia de, carece(m) de, nao tem/possui(em)/usa(m)/ha/existe(m)/conta(m) com.
-- Ingles: without, lack of, lacks, does/do not have, doesn't/don't have (qualquer apostrofo).
create or replace function public.ob_offers_luby_ausencia(p_textos text[])
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select u.x
    from unnest(p_textos) with ordinality as u(x, o)
   where translate(lower(u.x), 'áàâãäéèêëíìîïóòôõöúùûüçñ', 'aaaaaeeeeiiiiooooouuuucn')
         ~ ('(^|[^a-z0-9])('
            || 'sem|nenhuma?|falta\s+de|ausencia\s+de|carecem?\s+de'
            || '|nao\s+(tem|possui|possuem|usa|usam|ha|existe|existem|contam?\s+com)'
            || '|without|lack\s+of|lacks|(does|do)\s+not\s+have|(doesn|don).?t\s+have'
            || ')([^a-z0-9]|$)')
   order by u.o
   limit 1
$$;

comment on function public.ob_offers_luby_porte_ok(jsonb, text[]) is
  'CHECK do porte minimo por mercado (formato 2): objeto {mercado: funcionarios}, chave em mercados, inteiro 0..10M.';
comment on function public.ob_offers_luby_sinais_ok(jsonb) is
  'CHECK dos sinais do formato 2: [{texto, onde: perfil|empresa|site, peso: forte|medio}], nao vazio, sem chave extra.';
comment on function public.ob_offers_luby_ausencia(text[]) is
  'RF-03: devolve a primeira contraindicacao escrita como AUSENCIA (sem, nenhum, falta de, ausencia de, carece de, '
  'nao tem/possui/usa/ha/existe/conta com; without, lack of, does not have), ou NULL. CHECK do formato 2 e upsert v2.';

-- -----------------------------------------------------------------------------
-- 3) Colunas do formato 2 e os CHECKs
-- -----------------------------------------------------------------------------
alter table public.ob_offers_luby
  add column setores            text[],
  add column porte_minimo       jsonb,
  add column cargos_decidem     text[],
  add column cargos_influenciam text[],
  add column sinais_v2          jsonb,
  add column mercados           text[];

alter table public.ob_offers_luby
  add constraint ob_offers_luby_formato2_completo_check check (
    num_nulls(setores, porte_minimo, cargos_decidem, cargos_influenciam, sinais_v2, mercados) in (0, 6)),
  add constraint ob_offers_luby_algum_formato_check check (
    setores is not null or (para_quem is not null and sinais is not null)),
  add constraint ob_offers_luby_setores_check check (
    setores is null
    or (cardinality(setores) >= 1 and array_position(setores, null) is null and setores <@ public.ob_cx_setores())),
  add constraint ob_offers_luby_mercados_check check (
    mercados is null
    or (cardinality(mercados) >= 1 and array_to_string(mercados, ',', '?') ~ '^[A-Z]{2}(,[A-Z]{2})*$')),
  add constraint ob_offers_luby_porte_check check (
    porte_minimo is null or public.ob_offers_luby_porte_ok(porte_minimo, mercados)),
  add constraint ob_offers_luby_cargos_check check (
    (cargos_decidem is null or (cardinality(cargos_decidem) >= 1 and array_position(cargos_decidem, null) is null))
    and (cargos_influenciam is null or array_position(cargos_influenciam, null) is null)),
  add constraint ob_offers_luby_sinais_v2_check check (
    sinais_v2 is null or public.ob_offers_luby_sinais_ok(sinais_v2)),
  -- So no formato 2: a linha antiga (formato 1, historico) tem contraindicacoes escritas como ausencia.
  add constraint ob_offers_luby_contra_ausencia_check check (
    setores is null or public.ob_offers_luby_ausencia(contraindicacoes) is null);

comment on column public.ob_offers_luby.setores is 'Formato 2: setores da lista fechada ob_cx_setores().';
comment on column public.ob_offers_luby.porte_minimo is
  'Formato 2: funcionarios POR MERCADO, ex. {"BR":200,"US":10}. Mercado sem chave = sem minimo. O mercado da empresa '
  'e o pais da sede; sem sede, os paises do site; sem nenhum, vale o menor minimo da oferta (a nota aplica, 6.0).';
comment on column public.ob_offers_luby.cargos_decidem is 'Formato 2: cargos que decidem a compra (>= 1).';
comment on column public.ob_offers_luby.cargos_influenciam is 'Formato 2: cargos que influenciam (pode ser vazio).';
comment on column public.ob_offers_luby.sinais_v2 is
  'Formato 2: [{texto, onde: perfil|empresa|site, peso: forte|medio}]. Sinal soma; a falta nao tira (RF-02). '
  'No offer_snapshot sai com o nome "sinais".';
comment on column public.ob_offers_luby.mercados is 'Formato 2: paises que a oferta atende, codigo ISO de 2 letras (BR, US).';
comment on column public.ob_offers_luby.para_quem is 'Formato 1 (historico): texto livre. O formato 2 nao escreve aqui.';
comment on column public.ob_offers_luby.sinais is 'Formato 1 (historico): sinais em texto. O formato 2 usa sinais_v2.';

-- -----------------------------------------------------------------------------
-- 4) A trilha: ob_offers_luby_events
-- -----------------------------------------------------------------------------
create table public.ob_offers_luby_events (
  id             bigint generated always as identity primary key,
  offer_id       text        not null references public.ob_offers_luby (id),
  version        integer     not null check (version >= 1),
  acao           text        not null check (acao in ('criada', 'editada', 'reativada', 'desativada')),
  campos_mudados text[]      not null default '{}',
  actor          text        not null check (char_length(btrim(actor)) > 0),
  created_at     timestamptz not null default now()
);

create index ob_offers_luby_events_offer_idx on public.ob_offers_luby_events (offer_id, created_at);

comment on table public.ob_offers_luby_events is
  'Trilha do catalogo de ofertas: uma linha por gravacao que mudou algo (upsert criada/editada/reativada, disable '
  'desativada). Reeditar sem mudanca nao grava. Escrita so pelas RPCs SECURITY DEFINER.';

-- -----------------------------------------------------------------------------
-- 5) RLS e privilegios (padrao da 004: o default privileges deu ALL a anon/authenticated)
-- -----------------------------------------------------------------------------
alter table public.ob_offers_luby_events enable row level security;

revoke all on public.ob_offers_luby_events from anon;
revoke insert, update, delete, truncate, references, trigger, maintain
  on public.ob_offers_luby_events from authenticated;
grant select on public.ob_offers_luby_events to authenticated;

create policy team_read on public.ob_offers_luby_events
  for select to authenticated using ((select public.is_luby_team()));

-- Os validadores entram na guarda da 006 (prefixos ob_cx_ e ob_offers_luby): fechados para anon/authenticated.
-- O service_role precisa executa-los porque o CHECK roda com o papel de quem escreve.
revoke all on function public.ob_cx_setores() from public, anon, authenticated;
revoke all on function public.ob_offers_luby_porte_ok(jsonb, text[]) from public, anon, authenticated;
revoke all on function public.ob_offers_luby_sinais_ok(jsonb) from public, anon, authenticated;
revoke all on function public.ob_offers_luby_ausencia(text[]) from public, anon, authenticated;
grant execute on function public.ob_cx_setores() to service_role;
grant execute on function public.ob_offers_luby_porte_ok(jsonb, text[]) to service_role;
grant execute on function public.ob_offers_luby_sinais_ok(jsonb) to service_role;
grant execute on function public.ob_offers_luby_ausencia(text[]) to service_role;
