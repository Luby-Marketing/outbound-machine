-- Cold call (tarefa 4.0, subtarefa 4.10): consultas de acompanhamento do enriquecimento de telefone.
-- Nao e' migracao: so leitura, para colar em execute_sql. Nenhuma devolve telefone, e-mail ou nome.

-- 1) PAINEL DO ENRIQUECIMENTO - uma linha.
--    creditos_estimados_ciclo e' por baixo e aproximado: credits_est soma 1 por casamento + 8 so quando
--    o numero escolhido e' celular, acumula entre tentativas da mesma pessoa, e o filtro do ciclo usa a
--    data da ULTIMA tentativa. O numero oficial e' o do Apollo (uso de creditos no painel dele).
--    pendentes_48h > 0 por dois dias seguidos = o webhook nao esta chegando (ver 3 e os logs da
--    edge ob-cold-call-phone-webhook). O ciclo de creditos do Apollo vira no dia 10.
with ciclo as (
  select case when extract(day from now() at time zone 'America/Sao_Paulo') >= 10
              then date_trunc('month', now() at time zone 'America/Sao_Paulo') + interval '9 days'
              else date_trunc('month', now() at time zone 'America/Sao_Paulo') - interval '1 month' + interval '9 days'
         end at time zone 'America/Sao_Paulo' as inicio
)
select
  count(*)                                                              as pessoas_tentadas,
  count(*) filter (where status = 'pending')                            as pendentes,
  count(*) filter (where status = 'pending' and attempted_at < now() - interval '48 hours') as pendentes_48h,
  count(*) filter (where status = 'found')                              as com_telefone,
  count(*) filter (where status = 'found' and credits_est = 0)          as com_telefone_sem_custo,
  count(*) filter (where status = 'not_found')                          as apollo_sem_telefone,
  count(*) filter (where status = 'no_match')                           as apollo_nao_achou,
  count(*) filter (where status = 'error')                              as com_erro,
  count(*) filter (where status = 'error' and error_reason = 'apollo_em_voo') as em_voo_sem_resposta,
  count(*) filter (where phone_dnc)                                     as numero_na_lista_nao_ligar,
  round(100.0 * count(*) filter (where status = 'found')
        / nullif(count(*) filter (where status in ('found', 'not_found', 'no_match')), 0), 1) as taxa_sucesso_pct,
  coalesce(sum(credits_est) filter (where attempted_at >= (select inicio from ciclo)), 0) as creditos_estimados_ciclo,
  (select inicio from ciclo)::date                                      as ciclo_desde
from ob_cold_call_phone_enrich;

-- 2) ERROS POR MOTIVO (error_reason e' codigo, nunca dado pessoal)
select error_reason, count(*) as pessoas, max(attempted_at) as ultimo
  from ob_cold_call_phone_enrich
 where status = 'error'
 group by 1 order by 2 desc;

-- 3) EXECUCOES - o registro da propria edge (ob_cold_call_enrich_runs), o cron e as respostas HTTP.
--    'em_andamento' ha mais de 10 minutos = a edge morreu no meio (o alerta conta como erro).
select id, at, dry_run, http_status, parou_por, candidatos, religados, enviados, casados, pendentes,
       creditos_max, erros, motivo
  from ob_cold_call_enrich_runs order by id desc limit 10;

--    net._http_response guarda poucas horas: para historico mais longo, ver os logs da edge.
select d.start_time, d.status as cron_status, left(d.return_message, 80) as cron_msg
  from cron.job_run_details d join cron.job j on j.jobid = d.jobid
 where j.jobname = 'ob_cold_call_enrich_daily'
 order by d.start_time desc limit 10;

select r.id, r.created, r.status_code,
       (r.content::jsonb) - 'fora' - 'erros' as resumo,
       jsonb_array_length(coalesce((r.content::jsonb)->'erros', '[]'::jsonb)) as n_erros
  from net._http_response r
 where r.content like '%"enviados_apollo"%'
 order by r.id desc limit 10;

-- 4) A FILA VISTA PELO OPERADOR - situacao do telefone por faixa (o que o resumo da skill mostra)
select faixa,
       count(*) as pessoas,
       count(*) filter (where phone_status = 'ok') as com_telefone,
       count(*) filter (where phone_status = 'pendente') as aguardando,
       count(*) filter (where phone_status = 'nao_encontrado') as nao_encontrado,
       count(*) filter (where phone_status = 'nao_tentado') as nao_tentado
  from ob_cold_call_queue
 group by faixa
 order by case faixa when 'ligar_urgente' then 1 when 'ligar' then 2 when 'aquecer' then 3 else 4 end;
