-- 039a_ob_offers_luby_v2_relaxa.sql  -  migration ob_offers_luby_v2a_relaxa (tarefa 1.0 de prd-site-empresa-e-ofertas)
--
-- O que muda (so afrouxa; nada passa a ser recusado que antes era aceito):
--   * ob_offers_luby.para_quem e ob_offers_luby.sinais (text[]) deixam de ser NOT NULL: sao o formato 1 da oferta e
--     ficam como historico. Os CHECKs deles (texto nao vazio, >= 1 sinal) continuam: com NULL o CHECK passa, com valor
--     ele ainda vale.
--   * O CHECK do offer_snapshot passa a aceitar o formato 1 (as 6 rodadas antigas, todas abortadas: sem a chave
--     "formato") OU o formato 2 ({"formato":2, ...} com setores, porte por mercado, cargos, sinais com onde/peso,
--     contraindicacoes e mercados). Mesmo nome de constraint: a suite 004 (caso 07) confere por ele.
--
-- Aplicada sozinha porque e a unica parte com DROP (o conector do MCP ja recusou DROP antes).

alter table public.ob_offers_luby
  alter column para_quem drop not null,
  alter column sinais drop not null;

alter table public.ob_cx_rounds
  drop constraint ob_cx_rounds_offer_snapshot_check,
  add constraint ob_cx_rounds_offer_snapshot_check check (
    jsonb_typeof(offer_snapshot) = 'object'
    and (offer_snapshot ->> 'id') = offer_id
    and (
      (not (offer_snapshot ? 'formato')
       and offer_snapshot ?& array['id','name','resolve','para_quem','sinais','contraindicacoes','version'])
      or
      (offer_snapshot -> 'formato' = '2'::jsonb
       and offer_snapshot ?& array['id','name','resolve','setores','porte_minimo','cargos_decidem',
                                   'cargos_influenciam','sinais','contraindicacoes','mercados','version']
       and jsonb_typeof(offer_snapshot -> 'setores') = 'array'
       and jsonb_array_length(offer_snapshot -> 'setores') >= 1
       and jsonb_typeof(offer_snapshot -> 'porte_minimo') = 'object'
       and jsonb_typeof(offer_snapshot -> 'cargos_decidem') = 'array'
       and jsonb_array_length(offer_snapshot -> 'cargos_decidem') >= 1
       and jsonb_typeof(offer_snapshot -> 'cargos_influenciam') = 'array'
       and jsonb_typeof(offer_snapshot -> 'sinais') = 'array'
       and jsonb_array_length(offer_snapshot -> 'sinais') >= 1
       and jsonb_typeof(offer_snapshot -> 'contraindicacoes') = 'array'
       and jsonb_array_length(offer_snapshot -> 'contraindicacoes') >= 1
       and jsonb_typeof(offer_snapshot -> 'mercados') = 'array'
       and jsonb_array_length(offer_snapshot -> 'mercados') >= 1)
    )
  );
