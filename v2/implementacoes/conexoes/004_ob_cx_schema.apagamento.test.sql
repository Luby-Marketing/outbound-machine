-- =============================================================================
-- 004_ob_cx_schema.apagamento.test.sql - Tarefa 1.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- A prova por COMPORTAMENTO das acoes de FK que a 004_ob_cx_schema.test.sql prova pelo
-- catalogo (asercoes 27-29):
--   (1) apagar a rodada apaga itens, eventos e runs, sem 23503, e o cache de perfil e
--       empresa SOBREVIVE com enrich_run_id nulo;
--   (2) apagar um lead NAO apaga a linha da rodada: lead_id vira NULL e o resto fica.
--
-- >>> RODA PELO SQL EDITOR DO PAINEL, nao pelo execute_sql do MCP: o MCP recusa qualquer
-- bloco que contenha o comando de apagar (memoria execute-sql-mcp-recusa-delete).
-- >>> Fixture sintetica; TERMINA EM `raise exception` (o placar), que desfaz tudo -
-- inclusive os apagamentos. Nada de producao e tocado.
-- Conferencia: o placar aparece no resultado do Editor e em query_logs (%PLACAR 004a%).
-- =============================================================================
do $suite$
declare
  c_total constant int := 2;
  v_ok    int := 0;
  v_acc   text := 't-cx-suite-004a-' || replace(gen_random_uuid()::text, '-', '');
  v_offer text := 't-cx-004a-' || left(replace(gen_random_uuid()::text, '-', ''), 12);
  v_snap  jsonb;
  v_r     uuid := gen_random_uuid();
  v_r2    uuid := gen_random_uuid();
  v_run   uuid;
  v_lead  uuid;
  v_item  uuid;
  v_n     int;
  v_row   record;
begin
  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (v_acc, '[TESTE] cx 004a', 'br', true);
  insert into public.ob_offers_luby (id, name, resolve, para_quem, sinais, contraindicacoes)
  values (v_offer, 'Oferta 004a', 'r', 'p', array['s'], array['c']);
  v_snap := jsonb_build_object('id', v_offer, 'name', 'Oferta 004a', 'resolve', 'r', 'para_quem', 'p',
                               'sinais', jsonb_build_array('s'), 'contraindicacoes', jsonb_build_array('c'), 'version', 1);

  -- (1) a rodada e tudo que pende dela
  insert into public.ob_cx_rounds (id, unipile_account_id, offer_id, offer_snapshot, language, batch_label, created_by)
  values (v_r, v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04a-r', 'suite-004a');
  insert into public.ob_cx_round_items (round_id, public_identifier) values (v_r, 'p-04a-1'), (v_r, 'p-04a-2');
  insert into public.ob_cx_events (round_id, phase, event_type, actor) values (v_r, 'criada', 'rodada_criada', 'suite');
  insert into public.ob_cx_enrich_runs (round_id, kind, actor, requested_items, max_charge_usd)
  values (v_r, 'profile', 'harvestapi~linkedin-profile-scraper', 2, 1) returning id into v_run;
  insert into public.ob_cx_profiles (public_identifier, title, enrich_run_id) values ('p-04a-1', 'CTO', v_run);
  insert into public.ob_cx_companies (company_slug, linkedin_url, enrich_run_id)
  values ('t-04a-acme', 'https://www.linkedin.com/company/t-04a-acme', v_run);

  delete from public.ob_cx_rounds where id = v_r;

  select (select count(*) from public.ob_cx_round_items where round_id = v_r)
       + (select count(*) from public.ob_cx_events where round_id = v_r)
       + (select count(*) from public.ob_cx_enrich_runs where round_id = v_r) into v_n;
  if v_n <> 0 then
    raise exception 'FALHOU 1: sobraram % filhos da rodada apagada', v_n;
  end if;
  if (select enrich_run_id from public.ob_cx_profiles where public_identifier = 'p-04a-1') is not null
     or not exists (select 1 from public.ob_cx_profiles where public_identifier = 'p-04a-1')
     or (select enrich_run_id from public.ob_cx_companies where company_slug = 't-04a-acme') is not null then
    raise exception 'FALHOU 1: o cache de perfil/empresa tinha de sobreviver com enrich_run_id nulo';
  end if;
  v_ok := v_ok + 1;

  -- (2) o lead apagado nao leva a linha historica da rodada
  insert into public.ob_cx_rounds (id, unipile_account_id, offer_id, offer_snapshot, language, batch_label, created_by)
  values (v_r2, v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04a-r2', 'suite-004a');
  insert into public.ob_leads (first_name, linkedin_url) values ('Teste', 'https://www.linkedin.com/in/p-04a-3')
  returning id into v_lead;
  insert into public.ob_cx_round_items (round_id, public_identifier, lead_id, status, score, justificativa, copy)
  values (v_r2, 'p-04a-3', v_lead, 'carregado', 81, 'Frase de teste.', '{"t1":"oi"}')
  returning id into v_item;

  delete from public.ob_leads where id = v_lead;

  select * into v_row from public.ob_cx_round_items where id = v_item;
  if v_row.id is null or v_row.lead_id is not null or v_row.status <> 'carregado' or v_row.score <> 81
     or v_row.copy <> '{"t1":"oi"}'::jsonb then
    raise exception 'FALHOU 2: a linha da rodada tinha de ficar, com lead_id nulo: %', row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 004a: % de %', v_ok, c_total;
  end if;
  raise warning 'PLACAR 004a (apagamento ob_cx_*): %/% OK', v_ok, c_total;
  raise exception 'PLACAR 004a (apagamento ob_cx_*): %/% OK. SUITE ENCERRADA COM ROLLBACK.', v_ok, c_total;
end
$suite$;
