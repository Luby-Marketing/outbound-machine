-- =============================================================================
-- alertas_14c_openrouter_alertas.reproducao.sql  |  tarefa 13.0, 13.6: os incidentes de 21/10 e 23/11/2026 com os ramos
-- novos. SO LEITURA na prática: um do-bloco que grava a fixture em ob_ia_chamadas e termina SEMPRE em raise exception
-- (nada fica; o cron 38 não vê nada).
--
-- A fixture sai do registro real: cada li_outbox_steps 'failed' cujo llm_raw_output guardou o erro 402 do OpenRouter
-- (são exatamente os 12 do incidente: 8 em 21/10 com anthropic/claude-sonnet-4.6 e 4 em 23/11 com openai/gpt-4o-mini, todos
-- limit_source openrouter_credits) vira uma linha de ob_ia_chamadas como a gen-li-copy v49 gravaria hoje: edge gen-li-copy,
-- o modelo, HTTP 402, código sem_credito. Só instante e modelo; nenhum dado de pessoa.
-- O instante é updated_at do passo = a ÚLTIMA tentativa registrada (a sexta). As anteriores (a cada ~3 min desde o
-- created_at do passo) não ficaram gravadas; com a v49 cada uma vira uma linha, e o aviso abriria ~20 min antes.
--
-- Para cada dia: o que ob_openrouter_alerts(p_agora) devolve 1 s antes da 1a falha, 1 s depois, na rodada do cron 38
-- (*/15) logo depois, e 24 h depois da última falha (sem chamada ok no meio, a chave sai da janela e fecha ⚪).
-- 21/12/2026: ver a seção da B1 na 13_task.md.
-- =============================================================================
do $repro$
declare
  d        record;
  v_out    text := '';
  v_n      int;
  v_ciclo  timestamptz;
  v_lin    text;
begin
  insert into public.ob_ia_chamadas (ts, edge, modelo, http, codigo, natureza, limit_source)
  select s.updated_at, 'gen-li-copy', s.llm_model, 402, 'sem_credito', 'configuracao',
         s.llm_raw_output -> 'error' -> 'metadata' ->> 'limit_source'
    from li_outbox_steps s
   where s.status = 'failed'
     and s.llm_raw_output -> 'error' ->> 'code' = '402'
     and s.updated_at >= '2026-10-01' and s.updated_at < '2026-12-01';
  get diagnostics v_n = row_count;
  v_out := format('fixture: %s falha(s) 402 do registro real', v_n);

  for d in
    select c.ts::date as dia, min(c.ts) as primeira, max(c.ts) as ultima, count(*) as n,
           string_agg(distinct c.modelo, ', ') as modelos, string_agg(distinct c.limit_source, ', ') as fontes
      from public.ob_ia_chamadas c
     where c.edge = 'gen-li-copy' and c.ts < '2026-12-01'
     group by 1
     order by 1
  loop
    v_ciclo := date_trunc('hour', d.primeira) + ceil(extract(minute from d.primeira + interval '1 second') / 15) * interval '15 minutes';
    v_out := v_out || E'\n\n' || format('%s: %s falha(s) de %s a %s UTC · modelo %s · limit_source %s', to_char(d.dia, 'DD/MM'),
               d.n, to_char(d.primeira, 'HH24:MI:SS'), to_char(d.ultima, 'HH24:MI:SS'), d.modelos, d.fontes);
    for v_lin in
      select format('  %s (%s UTC): %s', x.rotulo, to_char(x.agora, 'DD/MM HH24:MI:SS'),
                    coalesce((select string_agg(a.alert_key || ' ' || a.severity || ' · ' || a.title || ' · '
                                                || split_part(a.detail, E'\n', 1), ' | ')
                                from public.ob_openrouter_alerts(x.agora) a
                               where a.alert_key like 'openrouter_config:%'), 'nada'))
        from (values (1, '1 s antes da 1a falha', d.primeira - interval '1 second'),
                     (2, '1 s depois da 1a falha', d.primeira + interval '1 second'),
                     (3, 'rodada do cron 38 seguinte', v_ciclo),
                     (4, 'última falha + 23h59', d.ultima + interval '23 hours 59 minutes'),
                     (5, 'última falha + 24h', d.ultima + interval '24 hours')) x(ordem, rotulo, agora)
       order by x.ordem
    loop
      v_out := v_out || E'\n' || v_lin;
    end loop;
  end loop;

  raise warning 'REPRODUCAO alertas_14c: %', v_out;
  raise exception 'REPRODUCAO alertas_14c (desfeita): %', v_out;
end;
$repro$;
