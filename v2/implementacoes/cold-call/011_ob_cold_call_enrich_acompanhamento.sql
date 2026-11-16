-- Cold call (tarefa 4.0, subtarefa 4.10): consultas de acompanhamento do enriquecimento de telefone.
-- Nao e' migracao: so leitura, para colar em execute_sql. Nenhuma devolve telefone, e-mail ou nome.

-- 1) PAINEL DO ENRIQUECIMENTO - uma linha.
--    creditos_estimados_ciclo e' por baixo e aproximado: credits_est soma 1 por casamento + 8 so quando
--    o numero escolhido e' celular, acumula entre tentativas da mesma pessoa, e o filtro do ciclo usa a
--    data da ULTIMA tentativa. O numero oficial e' o do Apollo (uso de creditos no painel dele).
--    Desde a 022/024 (D42): pedidos_sem_retorno > 0 = um pedido ao Apollo inteiro sem retorno ha mais de
--    2 h (o alerta cold_call_enrich:pedido_sem_retorno; o webhook pode ter parado - ver 3 e os logs da
--    edge ob-cold-call-phone-webhook). omitidos_sem_fecho > 0 = pendente ha mais de 3 h num pedido que
--    voltou (o alerta fecho_omitidos_parado; o cron ob_cold_call_enrich_omitidos nao fechou).
--    apollo_omitiu = quem o Apollo deixou de fora de um pedido que voltou, fechado pelo cron: fica FORA de
--    apollo_sem_telefone e da taxa de sucesso (nao e' "o Apollo procurou e nao achou"); taxa_omissao_pct
--    e' sobre as pessoas que foram ao webhook (com apollo_request_id). O ciclo de creditos do Apollo vira
--    no dia 10.
with ciclo as (
  select case when extract(day from now() at time zone 'America/Sao_Paulo') >= 10
              then date_trunc('month', now() at time zone 'America/Sao_Paulo') + interval '9 days'
              else date_trunc('month', now() at time zone 'America/Sao_Paulo') - interval '1 month' + interval '9 days'
         end at time zone 'America/Sao_Paulo' as inicio
)
select
  count(*)                                                              as pessoas_tentadas,
  count(*) filter (where status = 'pending')                            as pendentes,
  (select count(*) from (select 1
                            from ob_cold_call_phone_enrich g
                           group by coalesce('req:' || g.apollo_request_id, 'pk:' || g.pk)
                          having bool_and(g.status = 'pending')
                             and max(g.attempted_at) < now() - interval '2 hours'
                             and min(g.attempted_at) > now() - interval '7 days') x) as pedidos_sem_retorno,
  count(*) filter (where status = 'pending' and apollo_request_id is not null
                     and attempted_at < now() - interval '3 hours'
                     and exists (select 1 from ob_cold_call_phone_enrich o
                                  where o.apollo_request_id = ob_cold_call_phone_enrich.apollo_request_id
                                    and o.pk <> ob_cold_call_phone_enrich.pk
                                    and o.status in ('found', 'not_found'))) as omitidos_sem_fecho,
  count(*) filter (where status = 'found')                              as com_telefone,
  count(*) filter (where status = 'found' and credits_est = 0)          as com_telefone_sem_custo,
  count(*) filter (where status = 'not_found' and error_reason is distinct from 'apollo_omitiu') as apollo_sem_telefone,
  count(*) filter (where status = 'not_found' and error_reason = 'apollo_omitiu')               as apollo_omitiu,
  count(*) filter (where error_reason = 'apollo_omitiu' and resolved_at > now() - interval '24 hours') as apollo_omitiu_24h,
  count(*) filter (where status = 'no_match')                           as apollo_nao_achou,
  count(*) filter (where status = 'error')                              as com_erro,
  count(*) filter (where status = 'error' and error_reason = 'apollo_em_voo') as em_voo_sem_resposta,
  count(*) filter (where phone_dnc)                                     as numero_na_lista_nao_ligar,
  round(100.0 * count(*) filter (where status = 'found')
        / nullif(count(*) filter (where status in ('found', 'no_match')
                                     or (status = 'not_found' and error_reason is distinct from 'apollo_omitiu')), 0), 1) as taxa_sucesso_pct,
  round(100.0 * count(*) filter (where error_reason = 'apollo_omitiu')
        / nullif(count(*) filter (where apollo_request_id is not null and status <> 'pending'), 0), 1) as taxa_omissao_pct,
  coalesce(sum(credits_est) filter (where attempted_at >= (select inicio from ciclo)), 0) as creditos_estimados_ciclo,
  (select inicio from ciclo)::date                                      as ciclo_desde
from ob_cold_call_phone_enrich;

-- 2) ERROS E FECHOS POR MOTIVO (error_reason e' codigo, nunca dado pessoal). Desde a 022 inclui o
--    not_found/apollo_omitiu (o fecho dos omitidos); ultimo_fecho e' quando o cron o fechou.
select status, error_reason, count(*) as pessoas, max(attempted_at) as ultimo, max(resolved_at) as ultimo_fecho
  from ob_cold_call_phone_enrich
 where status = 'error' or error_reason = 'apollo_omitiu'
 group by 1, 2 order by 3 desc;

-- 2b) O FECHO DOS OMITIDOS (cron ob_cold_call_enrich_omitidos, 022): as ultimas rodadas.
select d.start_time, d.status as cron_status, left(d.return_message, 80) as cron_msg
  from cron.job_run_details d join cron.job j on j.jobid = d.jobid
 where j.jobname = 'ob_cold_call_enrich_omitidos'
 order by d.start_time desc limit 10;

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

-- 5) TEMPO DO RETORNO DO APOLLO (webhook), base dos limites da 022 (1 h no fecho, 2 h no alerta).
--    So o que o retorno resolveu: exclui apollo_omitiu (resolved_at = hora do fecho, nao do retorno) e
--    qualquer linha com motivo. Medido em 16/11: mediana 9,4 s, p90 89 s, maximo 284 s.
select count(*) as linhas,
       percentile_cont(array[0.5, 0.9, 0.99]) within group (order by extract(epoch from resolved_at - attempted_at)) as p50_p90_p99_s,
       max(extract(epoch from resolved_at - attempted_at)) as maximo_s
  from ob_cold_call_phone_enrich
 where apollo_request_id is not null
   and status in ('found', 'not_found')
   and error_reason is null
   and resolved_at is not null;
