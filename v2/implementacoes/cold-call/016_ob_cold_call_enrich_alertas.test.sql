-- =============================================================================
-- Suite do alerta do enriquecimento (tarefa 4.0, subtarefa 4.10) - migracao 014
--   ob_cold_call_enrich_alerts(), o ramo 19 de ob_engine_alerts() e ob_cold_call_enrich_start (017)
-- Colar o arquivo inteiro numa unica chamada de execute_sql. Tudo e' desfeito no fim
-- (excecao proposital 'CA_ROLLBACK'); a ultima linha prova que nao sobrou nada.
-- Os casos sao linhas de teste ('zz-ca-...') nas tabelas da feature e em cron.job_run_details.
--
-- *** REGISTRO HISTORICO desde 16/11/2026 - NAO esperar 20/20 se rodar hoje ***
-- Esta suite descreve a 014/017. Rodada hoje, ela FALHA por desenho em quatro casos, e nao por defeito:
--   * casos 2, 10 e 19: esperam a chave cold_call_enrich:pendente_48h (qualquer pending de 48 h a 7 dias),
--     que a 022 (tarefa 8.0, D42) trocou por cold_call_enrich:pedido_sem_retorno (pedido inteiro sem
--     retorno ha mais de 2 h) e a 024 completou com cold_call_enrich:fecho_omitidos_parado;
--   * caso 11: compara o corpo de ob_engine_alerts() sem o ramo 19 com o md5 da engajamento/033
--     (684c0890...); o motor mudou esse corpo em 06/11 (prd-alertas-acionaveis), e o mesmo recorte hoje
--     da' ce037b36... - sem relacao com o cold call.
-- O ramo 1, o 1b e o checagem_falhou de hoje sao provados pela 023_ob_cold_call_pedido_sem_retorno.test.sql.
-- Os outros casos (ramos 2 e 3, ob_cold_call_enrich_start, log_run, permissoes) continuam descrevendo o
-- comportamento vivo: os ramos 2 e 3 sao byte a byte os da 017 (md5 do trecho 6d312256... na 023).
-- Nao foi reescrita de proposito: os casos de hoje estao na 023, e esta suite tem DELETE, que o
-- execute_sql do MCP recusa - uma versao reescrita nao poderia ser rodada daqui, e uma suite verde que
-- nunca rodou seria pior que uma marcada como historica.
-- =============================================================================
create temp table if not exists _ca_base as
select (select count(*) from ob_cold_call_phone_enrich) n_ctl, (select count(*) from ob_cold_call_enrich_runs) n_runs,
       (select count(*) from cron.job_run_details) n_cron, (select count(*) from ob_alert_state) n_estado;
create temp table if not exists _ca_rep (n int, teste text, resultado text);
truncate _ca_rep;

create or replace function pg_temp.ca(p_n int, p_teste text, p_obtido text, p_esperado text)
returns jsonb language sql as $f$
  select jsonb_build_array(jsonb_build_object('n', p_n, 'teste', p_teste, 'resultado',
    case when p_obtido is not distinct from p_esperado then 'OK - ' || coalesce(p_obtido, 'null')
         else 'FALHOU - esperado ' || coalesce(p_esperado, 'null') || ', veio ' || coalesce(p_obtido, 'null') end));
$f$;

do $t$
declare
  res jsonb := '[]'::jsonb;
  v_job bigint;
  v_id  bigint;
  chaves text;
begin
  begin
    -- ponto de partida limpo para as tres condicoes (dentro da subtransacao)
    update ob_cold_call_phone_enrich set attempted_at = now() where status = 'pending';
    delete from ob_cold_call_enrich_runs;
    select jobid into v_job from cron.job where jobname = 'ob_cold_call_enrich_daily';

    chaves := (select coalesce(string_agg(alert_key, ',' order by alert_key), '') from ob_cold_call_enrich_alerts());
    res := res || pg_temp.ca(1, 'sem nenhuma condicao: nenhuma linha', chaves, '');

    -- 1) pendente ha mais de 48 h  [HISTORICO: regra da 017; desde a 022 a chave e' pedido_sem_retorno - ver a 023]
    insert into ob_cold_call_phone_enrich (pk, apollo_person_id, status, attempted_at)
    values ('zz-ca-1', 'zz-ca-ap-1', 'pending', now() - interval '49 hours'),
           ('zz-ca-2', 'zz-ca-ap-2', 'pending', now() - interval '47 hours'),
           ('zz-ca-3', 'zz-ca-ap-3', 'pending', now() - interval '8 days');
    res := res || pg_temp.ca(2, 'pendente 49 h abre pendente_48h (o de 47 h e o de 8 dias nao contam: janela da 017)',
      (select alert_key || '|' || severity || '|' || notify || '|' || (detail like '1 pessoa(s)%')
         from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:pendente_48h'),
      'cold_call_enrich:pendente_48h|warn|true|true');

    -- 2) duas execucoes reais seguidas com erro
    insert into ob_cold_call_enrich_runs (at, dry_run, http_status, parou_por, motivo)
    values (now() - interval '2 days', false, 500, 'erro_configuracao', 'apollo_key_ausente'),
           (now() - interval '1 day',  false, 200, 'limite', null);
    res := res || pg_temp.ca(3, 'erro seguido de sucesso: nao abre erro_2_execucoes',
      (select count(*)::text from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:erro_2_execucoes'), '0');
    insert into ob_cold_call_enrich_runs (at, dry_run, http_status, parou_por, motivo)
    values (now() - interval '1 hour', false, 503, 'erro_transitorio', 'candidatos_falhou');
    res := res || pg_temp.ca(4, 'uma so com erro: nao abre', (select count(*)::text from ob_cold_call_enrich_alerts()
      where alert_key = 'cold_call_enrich:erro_2_execucoes'), '0');
    insert into ob_cold_call_enrich_runs (at, dry_run, http_status, parou_por, motivo)
    values (now() - interval '10 minutes', true, 200, 'limite', null),
           (now() - interval '5 minutes', false, 500, 'erro_gravacao', 'tentativa');
    res := res || pg_temp.ca(5, 'duas reais seguidas com erro abre (a simulacao no meio nao conta); motivo no detalhe',
      (select alert_key || '|' || severity || '|' || (detail like '%ultimo motivo: tentativa%')
         from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:erro_2_execucoes'),
      'cold_call_enrich:erro_2_execucoes|error|true');

    -- 3) cron rodou 2+ vezes sem execucao registrada depois
    insert into cron.job_run_details (jobid, runid, job_pid, database, username, command, status, return_message, start_time, end_time)
    values (v_job, -9001, 0, 'postgres', 'postgres', 'zz-ca', 'succeeded', 'zz-ca', now() - interval '3 hours', now() - interval '3 hours'),
           (v_job, -9002, 0, 'postgres', 'postgres', 'zz-ca', 'succeeded', 'zz-ca', now() - interval '2 hours', now() - interval '2 hours');
    res := res || pg_temp.ca(6, 'cron rodou 2x antes da ultima execucao registrada: nao abre',
      (select count(*)::text from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:sem_execucao'), '0');
    delete from ob_cold_call_enrich_runs where not dry_run and at > now() - interval '4 hours';
    res := res || pg_temp.ca(7, 'cron rodou 2x depois da ultima execucao real: abre sem_execucao',
      (select alert_key || '|' || severity || '|' || (detail like '%rodou 2 vez(es)%')
         from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:sem_execucao'),
      'cold_call_enrich:sem_execucao|error|true');
    insert into cron.job_run_details (jobid, runid, job_pid, database, username, command, status, return_message, start_time, end_time)
    values (v_job, -9003, 0, 'postgres', 'postgres', 'zz-ca', 'succeeded', 'zz-ca', now() - interval '10 minutes', now() - interval '10 minutes');
    res := res || pg_temp.ca(8, 'execucao de cron com menos de 30 min nao conta (a edge ainda pode estar rodando)',
      (select detail like '%rodou 2 vez(es)%' from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:sem_execucao')::text,
      'true');
    perform cron.alter_job(v_job, active := false);
    res := res || pg_temp.ca(9, 'cron desligado (decisao de alguem): nao abre sem_execucao',
      (select count(*)::text from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:sem_execucao'), '0');
    perform cron.alter_job(v_job, active := true);

    -- 017: execucao que abriu e nunca fechou (a edge morreu) conta como erro depois de 10 minutos
    insert into ob_cold_call_enrich_runs (at, dry_run, http_status, parou_por)
    values (now() - interval '1 hour', false, 0, 'em_andamento'),
           (now() - interval '20 minutes', false, 500, 'erro_configuracao');
    res := res || pg_temp.ca(14, 'execucao real aberta ha mais de 10 min + uma com erro: abre erro_2_execucoes',
      (select count(*)::text from ob_cold_call_enrich_alerts() where alert_key = 'cold_call_enrich:erro_2_execucoes'), '1');
    delete from ob_cold_call_enrich_runs where at > now() - interval '2 hours' and not dry_run;

    -- ramo 19 de ob_engine_alerts(): as linhas da feature aparecem no alerta do motor
    -- [HISTORICO: o caso 10 espera pendente_48h (022) e o 11 o corpo do motor de antes de 06/11]
    -- neste ponto: pendente de 49 h e cron sem execucao (as duas reais que sobraram nao sao ambas erro)
    res := res || pg_temp.ca(10, 'ob_engine_alerts() traz as condicoes abertas da feature',
      (select string_agg(alert_key, ',' order by alert_key) from ob_engine_alerts() where alert_key like 'cold_call_enrich:%'),
      'cold_call_enrich:pendente_48h,cold_call_enrich:sem_execucao');
    res := res || pg_temp.ca(11, 'o corpo novo sem o ramo 19 e'' o corpo de antes (md5 da 033)',
      (select md5(left(p.prosrc, position(chr(10) || '  union all' || chr(10) || '  -- =========================================================================' || chr(10) || '  -- 19) COLD CALL' in p.prosrc) - 1) || ';' || chr(10))
         from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure),
      '684c0890f6a635647255adead89ef2ef');
    res := res || pg_temp.ca(12, 'seguranca: anon/authenticated sem execute nas duas funcoes novas',
      (select string_agg(concat_ws(':', f, has_function_privilege('anon', f, 'execute'),
                                   has_function_privilege('authenticated', f, 'execute'),
                                   has_function_privilege('service_role', f, 'execute')), ',' order by f)
         from unnest(array['public.ob_cold_call_enrich_alerts()', 'public.ob_cold_call_enrich_log_run(jsonb)']) f),
      'public.ob_cold_call_enrich_alerts():f:f:t,public.ob_cold_call_enrich_log_run(jsonb):f:f:t');
    -- 017: ob_cold_call_enrich_start - trava e creditos do dia
    delete from ob_cold_call_enrich_runs;
    insert into ob_cold_call_enrich_runs (at, dry_run, http_status, parou_por, creditos_max)
    values (now() - interval '1 minute', false, 200, 'limite', 300),
           (now() - interval '2 days', false, 200, 'limite', 450),
           (now() - interval '1 minute', true, 200, 'limite', 450);
    chaves := ob_cold_call_enrich_start(false)::text;
    res := res || pg_temp.ca(15, 'start real: abre em_andamento e soma so as reais fechadas de hoje (300)',
      ((chaves::jsonb)->>'ocupado') || '|' || ((chaves::jsonb)->>'creditos_hoje') || '|' ||
      (select parou_por from ob_cold_call_enrich_runs where id = ((chaves::jsonb)->>'id')::bigint),
      'false|300|em_andamento');
    res := res || pg_temp.ca(16, 'segunda execucao real com a primeira aberta: ocupado',
      (ob_cold_call_enrich_start(false)->>'ocupado'), 'true');
    res := res || pg_temp.ca(17, 'simulacao nao e'' travada pela execucao real aberta',
      (ob_cold_call_enrich_start(true)->>'ocupado'), 'false');
    v_id := ob_cold_call_enrich_log_run(jsonb_build_object('id', ((chaves::jsonb)->>'id')::bigint, 'dry_run', false,
              'http_status', 200, 'parou_por', 'limite', 'enviados', 50, 'creditos_max', 450));
    res := res || pg_temp.ca(18, 'log_run com id fecha a execucao aberta (sem criar outra) e libera a trava',
      (select concat_ws('|', parou_por, enviados, creditos_max) from ob_cold_call_enrich_runs where id = v_id) || '|' ||
      (select count(*)::text from ob_cold_call_enrich_runs where not dry_run) || '|' ||
      (ob_cold_call_enrich_start(false)->>'ocupado'), 'limite|50|450|3|false');

    -- a checagem que falha nao derruba o alerta do motor (tabela some dentro da subtransacao)
    alter table ob_cold_call_enrich_runs rename to zz_ca_runs_fora;
    -- a condicao que ja tinha aberto antes da falha (pendente 48 h) continua na saida, junto do aviso
    -- [HISTORICO: o caso 19 espera pendente_48h; a mesma prova com as chaves de hoje e' o caso 27 da 023]
    res := res || pg_temp.ca(19, 'checagem que falha devolve checagem_falhou e ob_engine_alerts() segue respondendo',
      (select string_agg(alert_key, ',' order by alert_key) from ob_cold_call_enrich_alerts()) || '|' ||
      (select (count(*) > 0)::text from ob_engine_alerts() where alert_key = 'cold_call_enrich:checagem_falhou'),
      'cold_call_enrich:checagem_falhou,cold_call_enrich:pendente_48h|true');
    alter table zz_ca_runs_fora rename to ob_cold_call_enrich_runs;

    -- a linha inserida pela funcao so e' visivel na instrucao seguinte
    v_id := ob_cold_call_enrich_log_run(jsonb_build_object('http_status', 503, 'enviados', -4, 'motivo', repeat('x', 500)));
    res := res || pg_temp.ca(13, 'log_run: campos tortos nao derrubam o registro; texto longo e'' cortado',
      (select concat_ws('|', r.dry_run, r.http_status, r.enviados, length(r.motivo))
         from ob_cold_call_enrich_runs r where r.id = v_id),
      't|503|0|200');

    raise exception 'CA_ROLLBACK';
  exception when others then
    if sqlerrm <> 'CA_ROLLBACK' then
      res := res || jsonb_build_array(jsonb_build_object('n', 999, 'teste', 'a suite abortou antes do fim',
                                                         'resultado', 'FALHOU - ' || sqlstate || ' ' || sqlerrm));
    end if;
  end;
  insert into _ca_rep select (x->>'n')::int, x->>'teste', x->>'resultado' from jsonb_array_elements(res) x;
end $t$;

insert into _ca_rep
select 90, 'rollback: nenhuma linha de teste sobrou e o cron segue ativo',
       case when b.n_ctl = (select count(*) from ob_cold_call_phone_enrich)
             and b.n_runs = (select count(*) from ob_cold_call_enrich_runs)
             and not exists (select 1 from cron.job_run_details where runid < 0 and command = 'zz-ca')
             and (select active from cron.job where jobname = 'ob_cold_call_enrich_daily')
            then 'OK - sem residuo' else 'FALHOU - sobrou alteracao' end
  from _ca_base b;

select n, teste, resultado from _ca_rep order by n;
