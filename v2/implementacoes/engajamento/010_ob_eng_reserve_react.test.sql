-- =============================================================================
-- 010_ob_eng_reserve_react.test.sql — testes do TETO DURO (M-1 do review da 6.0)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO (o placar). Ver o cabecalho da suite da
-- 6.0: e o unico jeito de o execute_sql mostrar o resultado, e o `raise` aborta a
-- transacao, entao nada do que este bloco escreve fica gravado.
--
-- >>> POR QUE ESTA SUITE E SEPARADA DA 009. Porque o que ela testa e a diferenca
-- entre CONTAR e RESERVAR, e isso so aparece quando o ledger esta ATRASADO em
-- relacao ao que ja foi disparado — o estado que a suite da 6.0 nunca monta, porque
-- la o ledger e sempre a entrada. Aqui o cenario e o contrario: reserva sem ledger.
--
-- >>> O CENARIO E 100% SINTETICO: mercado e contas proprios em li_market_config e
-- li_senders, apagados no fim. Nenhuma conta real e tocada — o que importa aqui
-- ainda mais que na 009, porque esta suite MEXE em react_reserved_count, que e
-- exatamente o que pacearia uma conta de verdade.
-- =============================================================================
do $suite$
declare
  c_total  constant int  := 12;
  c_cap1   constant text := '_eng6r_cap1';   -- daily_react_cap = 1
  c_cap3   constant text := '_eng6r_cap3';   -- daily_react_cap = 3
  c_off    constant text := '_eng6r_off';    -- li_senders.active = false
  v_lead   uuid := gen_random_uuid();
  v_r      uuid; v_t uuid;
  v_txt    text; v_j jsonb;
  v_n int; v_n2 int; v_res int; v_dia date;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _eng6r_res(name text, ok boolean, detail text) on commit drop;
  delete from _eng6r_res;

  select count(*) into v_n from public.ob_eng_routines where status = 'active';
  if v_n <> 0 then
    raise exception 'AMBIENTE IMPROPRIO: % rotina(s) ATIVAS. Esta suite mede contadores globais.', v_n;
  end if;

  -- ── Setup ────────────────────────────────────────────────────────────────
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values ('_eng6ropen', 'America/New_York', 0, 24, false, true);

  insert into public.li_senders (unipile_account_id, display_name, market, active, daily_react_cap, burst_per_tick)
  values (c_cap1, 'ENG6R Cap1', '_eng6ropen', true,  1, 3),
         (c_cap3, 'ENG6R Cap3', '_eng6ropen', true,  3, 3),
         (c_off,  'ENG6R Off',  '_eng6ropen', false, 5, 3);
  update public.li_senders
     set read_tokens = 20, read_tokens_max = 20, read_refill_per_hour = 60, read_tokens_refilled_at = now()
   where unipile_account_id in (c_cap1, c_cap3, c_off);

  insert into public.ob_leads (id, first_name, last_name, email, company, linkedin_url, created_at)
  values (v_lead, 'ENG6R', 'Lead', '_eng6r@teste.invalid', 'ENG6R Corp',
          'https://www.linkedin.com/in/_eng6r', now() - interval '10 hours');

  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_eng6r_rotina', 'paused', '_eng6ropen', 7, now() - interval '2 hours', 5, 5) returning id into v_r;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_r, c_cap1), (v_r, c_cap3);
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, next_poll_at)
    values (v_r, v_lead, c_cap3, now() + interval '10 hours') returning id into v_t;
  insert into public.ob_eng_post_candidates (routine_id, target_id, lead_id, post_id, post_url, posted_at, screen_safe)
  values (v_r, v_t, v_lead, 'urn:li:activity:eng6r_01', 'https://x.invalid/r1', now() - interval '1 hour', true),
         (v_r, v_t, v_lead, 'urn:li:activity:eng6r_02', 'https://x.invalid/r2', now() - interval '2 hours', true),
         (v_r, v_t, v_lead, 'urn:li:activity:eng6r_03', 'https://x.invalid/r3', now() - interval '3 hours', true),
         (v_r, v_t, v_lead, 'urn:li:activity:eng6r_04', 'https://x.invalid/r4', now() - interval '4 hours', true);

  -- ── 1) A reserva, sozinha ────────────────────────────────────────────────
  -- ESTA e a asercao que separa "contar" de "reservar": SEM nenhuma linha no
  -- ledger, a segunda reserva de uma conta com cap 1 tem de ser recusada. Com o
  -- teto contado (v2) as duas passariam, porque o ledger estaria vazio nas duas.
  select public.ob_eng_reserve_react(c_cap1) into v_txt;
  insert into _eng6r_res values ('01 primeira reserva (cap 1) devolve ok', v_txt = 'ok', v_txt);
  select public.ob_eng_reserve_react(c_cap1) into v_txt;
  insert into _eng6r_res values ('02 segunda reserva SEM ledger e recusada por cap', v_txt = 'cap', v_txt);

  select react_reserved_count into v_res from public.li_senders where unipile_account_id = c_cap1;
  insert into _eng6r_res values ('03 o contador de reserva ficou em 1', v_res = 1, v_res::text);
  select count(*) into v_n from public.ob_eng_actions where unipile_account_id = c_cap1;
  insert into _eng6r_res values ('04 e o ledger continua vazio (a reserva nao inventa historico)',
    v_n = 0, v_n::text);

  -- conta inativa e conta inexistente tem retorno proprio, como no ob_li_reserve_read
  select public.ob_eng_reserve_react(c_off) into v_txt;
  insert into _eng6r_res values ('05 conta inativa devolve inactive', v_txt = 'inactive', v_txt);
  select public.ob_eng_reserve_react('_eng6r_nao_existe') into v_txt;
  insert into _eng6r_res values ('06 conta inexistente devolve not_found', v_txt = 'not_found', v_txt);

  -- ── 2) O ledger tambem conta (greatest) ──────────────────────────────────
  -- Uma reacao gravada POR FORA do tick (a 3.0 fez isso no teste real) tem de
  -- consumir cota, senao a reserva sozinha subestimaria o que a conta ja fez.
  perform public.ob_eng_record_action(v_r, v_t, v_lead, c_cap3,
      'urn:li:activity:eng6r_ext', 'reacted', 'linkedin_like');
  select public.ob_eng_reserve_react(c_cap3) into v_txt;
  select react_reserved_count into v_res from public.li_senders where unipile_account_id = c_cap3;
  insert into _eng6r_res values ('07 reacao gravada por fora do tick consome cota (greatest)',
    v_txt = 'ok' and v_res = 2, coalesce(v_txt,'null') || '/' || v_res::text);

  -- ── 3) A virada do dia zera sozinha ──────────────────────────────────────
  update public.li_senders set react_reserved_on = current_date - 1, react_reserved_count = 99
   where unipile_account_id = c_cap1;
  select public.ob_eng_reserve_react(c_cap1) into v_txt;
  select react_reserved_count into v_res from public.li_senders where unipile_account_id = c_cap1;
  insert into _eng6r_res values ('08 reserva de ONTEM nao conta hoje (contador zera na virada)',
    v_txt = 'ok' and v_res = 1, coalesce(v_txt,'null') || '/' || v_res::text);

  -- ── 4) O tick usa a reserva ──────────────────────────────────────────────
  -- O alvo tem 4 candidatos e a rotina permite 5/dia, mas a conta tem cap 3 e ja
  -- gastou 2 (a reacao de fora + a reserva da asercao 07). Sobra 1.
  update public.ob_eng_routines set status = 'active' where id = v_r;
  update public.ob_eng_targets set reactions_done = 0, locked_at = null where id = v_t;

  v_j := public.ob_eng_tick(true, 100, true);
  insert into _eng6r_res values ('09 dry-run enxerga a folga real (1 de 3)',
    (v_j->>'react_fired')::int = 1, v_j->>'react_fired');

  select react_reserved_count into v_res from public.li_senders where unipile_account_id = c_cap3;
  insert into _eng6r_res values ('10 dry-run NAO reserva', v_res = 2, v_res::text);

  perform public.ob_eng_tick(false, 100, true);
  select react_reserved_count into v_res from public.li_senders where unipile_account_id = c_cap3;
  insert into _eng6r_res values ('11 o tick real RESERVA de verdade (2 -> 3)', v_res = 3, v_res::text);

  -- e agora, com o cap cheio na reserva e o ledger ainda com 1 so, o proximo tick
  -- tem de recusar. E o cenario exato do defeito: ledger atrasado, cota esgotada.
  update public.ob_eng_targets set locked_at = null where id = v_t;
  v_j := public.ob_eng_tick(true, 100, true);
  select count(*) into v_n from public.ob_eng_actions
   where unipile_account_id = c_cap3 and status in ('reacted','undone');
  insert into _eng6r_res values ('12 com a reserva cheia e o ledger atrasado, o tick recusa',
    (v_j->>'react_fired')::int = 0 and (v_j->>'skipped_cap')::int >= 1 and v_n = 1,
    format('fired=%s skipped_cap=%s ledger=%s',
           v_j->>'react_fired', v_j->>'skipped_cap', v_n));

  -- ── Limpeza ──────────────────────────────────────────────────────────────
  delete from public.ob_eng_events          where routine_id = v_r;
  delete from public.ob_eng_actions         where routine_id = v_r;
  delete from public.ob_eng_post_candidates where routine_id = v_r;
  delete from public.ob_eng_targets         where routine_id = v_r;
  delete from public.ob_eng_accounts        where routine_id = v_r;
  delete from public.ob_eng_routines        where id         = v_r;
  delete from public.ob_leads               where id = v_lead;
  delete from public.li_senders             where unipile_account_id in (c_cap1, c_cap3, c_off);
  delete from public.li_market_config       where market = '_eng6ropen';

  -- ── Placar, com guarda de contagem (contrato #48) ────────────────────────
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _eng6r_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;
  select count(*) into v_n  from public.li_senders where unipile_account_id like '\_eng6r\_%';
  select count(*) into v_n2 from public.li_market_config where market like '\_eng6r%';
  if v_n <> 0 or v_n2 <> 0 then raise exception 'RESIDUO: senders=% mercados=%', v_n, v_n2; end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n') into v_msgs from _eng6r_res where not ok;
  raise exception E'PLACAR TETO DURO (ob_eng_reserve_react): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
