-- =============================================================================
-- 010_ob_eng_reserve_react.sql — Tarefa 6.0 / M-1 do review: TETO DURO por conta
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
-- Aplicado em 2026-09-10 — migrations `ob_eng_reserve_react_v1` (colunas + RPC) e
-- `ob_eng_health_reserved_today` (a view acompanhando).
--
-- Arquivo proprio, e nao um apendice do 009, porque isto ALTERA UMA TABELA DE
-- PRODUCAO (`li_senders`, as 13 contas reais do motor). Mudanca de schema em tabela
-- viva nao deve ficar enterrada no meio de um arquivo de RPC.
--
-- O tick (009, FASE 6) chama a ob_eng_reserve_react. Sem este arquivo, ele nao roda.
-- =============================================================================

-- O PROBLEMA. Ate a v2 o teto era CONTADO, nao reservado: o tick lia
--   react_left = daily_react_cap - count(ledger de hoje)
-- e o ledger so e escrito pela EDGE, depois da chamada ao provedor. Entre disparar e
-- registrar existe uma janela em que a conta parece ter mais folga do que tem. O
-- pg_try_advisory_xact_lock fechou o caso de dois ticks SOBREPOSTOS, mas nao este:
-- dois ticks SEQUENCIAIS (10 min de intervalo) com o pg_net atrasado leem o mesmo
-- numero. O desvio era limitado por tick pelo burst_per_tick e ILIMITADO por dia.
--
-- O CONSERTO. Reservar no ATO do disparo, no molde do ob_li_reserve_read: um UPDATE
-- unico cuja guarda esta no WHERE, entao o lock de linha do Postgres serializa as
-- reservas concorrentes daquela conta. Nada de "conferir e depois gravar".
--
-- POR QUE greatest(ledger, reserva) E NAO SO A RESERVA. Porque a reserva sozinha
-- perderia reacao gravada por fora do tick (a 3.0 gravou algumas a mao no teste
-- real, e a 7.0 pode vir a gravar). E o ledger sozinho e o problema original. O
-- maior dos dois e o unico numero que nunca subestima o que a conta ja fez hoje.
--
-- O QUE A RESERVA NAO FAZ: ela nao volta. Disparo que falha no provedor consumiu
-- cota do dia. E deliberado — errar para o lado de reagir MENOS e a regra da casa
-- ("na duvida, baixe o cap"), e sem rota de remocao (contrato #15) a alternativa
-- seria devolver cota para uma chamada cujo resultado no LinkedIn ninguem confirmou.
-- O contador zera sozinho na virada do dia, no fuso DA CONTA.
alter table public.li_senders
  add column if not exists react_reserved_on    date,
  add column if not exists react_reserved_count integer not null default 0;

comment on column public.li_senders.react_reserved_on is
'Dia (no fuso do mercado DA CONTA) a que se refere react_reserved_count. Vira sozinho: se for diferente de hoje, a contagem vale 0. Escrito so por ob_eng_reserve_react.';
comment on column public.li_senders.react_reserved_count is
'Reacoes ja RESERVADAS hoje nesta conta (teto duro do daily_react_cap). Nao e o mesmo que reacoes feitas: uma reserva de um disparo que falhou continua consumida, de proposito. O historico do que aconteceu e o ob_eng_actions.';

-- -----------------------------------------------------------------------------
-- ob_eng_reserve_react — a reserva atomica
-- -----------------------------------------------------------------------------
-- Contrato de retorno igual ao do ob_li_reserve_read, para quem ja conhece um
-- conhecer o outro: 'ok' | 'cap' | 'inactive' | 'not_found'.
create or replace function public.ob_eng_reserve_react(p_account_id text)
returns text
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_tz     text;
  v_today  date;
  v_ledger int;
  v_ok     boolean;
  v_active boolean;
begin
  select coalesce(mc.business_tz, 'America/New_York')
    into v_tz
    from public.li_senders s
    left join public.li_market_config mc on mc.market = lower(s.market)
   where s.unipile_account_id = p_account_id;
  if v_tz is null then return 'not_found'; end if;

  v_today := (now() at time zone v_tz)::date;

  -- O ledger de hoje. Fica FORA do update de proposito: e uma leitura indexada
  -- (idx_ob_eng_actions_account_day) e serve so para nao subestimar o que ja foi
  -- feito por fora do tick. A serializacao de verdade e o lock de linha do UPDATE.
  select count(*)::int into v_ledger
    from public.ob_eng_actions y
   where y.unipile_account_id = p_account_id
     and y.status in ('reacted', 'undone')
     and y.reacted_at is not null
     and (y.reacted_at at time zone v_tz)::date = v_today;

  -- UM update, com a guarda no WHERE. Duas transacoes concorrentes na mesma conta
  -- se enfileiram no lock da linha e a segunda reavalia a condicao ja com o valor
  -- que a primeira gravou — que e exatamente o que "conferir e depois gravar" nao
  -- garante. Mesma forma do ob_li_reserve_read.
  update public.li_senders s
     set react_reserved_on    = v_today,
         react_reserved_count = greatest(
             v_ledger,
             case when s.react_reserved_on = v_today then s.react_reserved_count else 0 end
           ) + 1
   where s.unipile_account_id = p_account_id
     and s.active
     and greatest(
           v_ledger,
           case when s.react_reserved_on = v_today then s.react_reserved_count else 0 end
         ) < coalesce(s.daily_react_cap, 0)
  returning true into v_ok;

  if coalesce(v_ok, false) then return 'ok'; end if;

  select s.active into v_active from public.li_senders s where s.unipile_account_id = p_account_id;
  if v_active is null   then return 'not_found'; end if;
  if not v_active       then return 'inactive';  end if;
  return 'cap';
end;
$fn$;

comment on function public.ob_eng_reserve_react(text) is
'Teto DURO de reacoes do dia por conta (RF-07). Reserva 1 unidade de li_senders.daily_react_cap no ato do disparo e devolve ok|cap|inactive|not_found, no molde do ob_li_reserve_read. A contagem e greatest(ledger de hoje, reservas de hoje) para nao subestimar reacao gravada por fora do tick; o contador zera na virada do dia no fuso DA CONTA. Reserva de disparo que falhou NAO volta - conservador de proposito, porque sem rota de remocao (contrato #15) errar para menos e a direcao segura.';

revoke all on function public.ob_eng_reserve_react(text) from public, anon, authenticated;
grant execute on function public.ob_eng_reserve_react(text) to service_role;

-- -----------------------------------------------------------------------------
-- A view acompanhou (migration ob_eng_health_reserved_today)
-- -----------------------------------------------------------------------------
-- Com o teto virando duro, o `left_today` da ob_eng_health passaria a MENTIR: ele
-- descontava so o ledger, e o ledger nao enxerga o que ja foi reservado e ainda nao
-- virou reacao. Um painel dizendo "faltam 20 hoje" enquanto o tick ja recusa por cap
-- e exatamente o tipo de afirmacao falsa que o review da 6.0 mandou nao deixar de pe.
--
-- O que mudou dentro do accounts_usage:
--   used_today      continua sendo o LEDGER (o que aconteceu — a resposta do RF-14)
--   reserved_today  NOVO: a reserva do tick (o pacing interno). Quando reserved >
--                   used, ha disparo em voo ou disparo que falhou.
--   left_today      passa a descontar o MAIOR dos dois — o numero que o tick usa.
--
-- O texto completo da view esta na migration; nao esta duplicado aqui de proposito,
-- para nao criar uma terceira copia dela (a 002 ja tem a original).
