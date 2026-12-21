-- alertas_14b_openrouter_freio_rollback.sql — desfaz alertas_14b_openrouter_freio.sql (review MI1 da tarefa 13.0).
-- Volta ob_ia_freio ao corpo de alertas_14_openrouter_registro.sql (stable, por edge e modelo, sem chamada de prova;
-- md5(prosrc) 0e2e14b663d6e10b395d914fcdae2fe1) e aposenta a tabela da vaga por RENAME (o apply_migration do MCP recusa
-- DROP; a tabela aposentada nao e lida por ninguem). Roda pelo MCP. Ensaiado em 21/12 numa transacao desfeita (ver a
-- ficha). As edges continuam funcionando com o corpo antigo: o freio so muda de escopo.

do $guarda$
begin
  if to_regclass('public.ob_ia_freio_sonda') is null then
    raise exception 'alertas_14b rollback: ob_ia_freio_sonda nao existe - nada a desfazer';
  end if;
end
$guarda$;

create or replace function public.ob_ia_freio(p_edge text, p_modelo text, p_janela interval default interval '15 minutes')
returns jsonb
language sql
stable
security invoker
set search_path = public, pg_temp
as $f$
  with ult as (
    select c.ts, c.codigo
      from public.ob_ia_chamadas c
     where c.edge = p_edge
       and c.modelo is not distinct from p_modelo
       and c.ts > now() - p_janela
       and public.ob_ia_codigo_conta(c.codigo)
     order by c.ts desc
     limit 1
  )
  select coalesce((
    select case
             when exists (select 1 from public.ob_ia_chamadas o
                           where o.edge = p_edge and o.modelo is not distinct from p_modelo
                             and o.codigo = 'ok' and o.ts > u.ts)
               then jsonb_build_object('frear', false)
             else jsonb_build_object('frear', true, 'codigo', u.codigo, 'desde', u.ts, 'ate', u.ts + p_janela)
           end
      from ult u), jsonb_build_object('frear', false))
$f$;

revoke all on function public.ob_ia_freio(text, text, interval) from public, anon, authenticated;
grant execute on function public.ob_ia_freio(text, text, interval) to service_role;

alter table public.ob_ia_freio_sonda rename to ob_ia_freio_sonda_aposentada;
