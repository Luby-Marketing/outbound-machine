-- alertas_14_openrouter_rollback.sql — desfaz alertas_14_openrouter_registro.sql, alertas_14_openrouter_saldo.sql e
-- alertas_14_openrouter_saldo_cron.sql (tarefa 13.0, etapa A) e alertas_14b_openrouter_freio.sql (ajuste MI1 da review).
-- Para desfazer SO o 14b (o freio por conta + prova unica), use alertas_14b_openrouter_freio_rollback.sql (sem DROP,
-- roda pelo MCP, ensaiado em 21/12). Este arquivo desfaz tudo: NAO foi ensaiado (o MCP recusa DROP) - roda pelo SQL
-- Editor; efeito: as tabelas ob_ia_chamadas/ob_ia_saldo/ob_ia_freio_sonda somem com o historico (30/90 dias de codigos,
-- nenhum dado de lead) e o cron 150 para.
--
-- ORDEM: primeiro as edges voltam (gen-li-copy v47 e gen-email-copy v24, os anteriores a tarefa - fase2/edge-functions/*/*.rollback.ts), senao
-- elas chamam ob_ia_chamada_registrar/ob_ia_freio que deixaram de existir. As duas tratam o erro do rpc (registram no log
-- e seguem: o freio falha ABERTO, a chamada ao OpenRouter acontece), entao a ordem inversa nao para o envio - so perde o
-- registro e o freio. A edge ob-ia-saldo pode ser apagada no painel (ou ficar: sem o cron ninguem a chama).
--
-- O apply_migration do MCP recusa DROP ("declined"); este arquivo roda pelo SQL Editor (ou psql) da Karime. Sem ele, o
-- equivalente pelo MCP e: cron.unschedule + "alter function ... rename to ..._aposentada" + "alter table ... rename".
-- Nada aqui toca campanha, matricula, lead, remetente, supressao, ob_tick ou crons de tick.

do $$
begin
  if exists (select 1 from cron.job where jobname = 'ob_ia_saldo') then
    perform cron.unschedule('ob_ia_saldo');
  end if;
end
$$;

drop function if exists public.ob_ia_saldo_kick();
drop function if exists public.ob_ia_saldo_gravar(jsonb);
drop table if exists public.ob_ia_saldo;

drop table if exists public.ob_ia_freio_sonda;
drop table if exists public.ob_ia_freio_sonda_aposentada;
drop function if exists public.ob_ia_limpar();
drop function if exists public.ob_ia_freio(text, text, interval);
drop function if exists public.ob_ia_chamada_registrar(jsonb);
drop table if exists public.ob_ia_chamadas;
drop function if exists public.ob_ia_codigo_conta(text);
drop function if exists public.ob_ia_natureza(text);
