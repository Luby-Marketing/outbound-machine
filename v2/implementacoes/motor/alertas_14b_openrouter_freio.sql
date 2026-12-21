-- alertas_14b_openrouter_freio.sql — tarefa 13.0 de prd-alertas-acionaveis, ajuste MI1 da review da etapa A
-- (13_task_review.md). Muda so ob_ia_freio, criada nesta mesma tarefa (alertas_14_openrouter_registro.sql); o motor
-- (ob_tick, detector, motivo) nao e tocado.
--
-- Antes: o freio valia por edge E modelo, e ao vencer a janela de 15 min todos os passos daquele modelo chamavam o
-- OpenRouter na mesma rodada (uma rajada de N chamadas de 402 a cada 15 min).
-- Agora:
--   * sem_credito, limite_da_chave, orcamento, chave_recusada e secret_ausente sao da CONTA: freiam a edge inteira, para
--     qualquer modelo, e qualquer sucesso da edge depois da falha solta; modelo_indisponivel segue por modelo (e so um
--     sucesso do mesmo modelo solta);
--   * vencida a janela sem sucesso, passa UMA chamada de prova por vez: quem reivindica a vaga em ob_ia_freio_sonda
--     (edge, escopo '*' ou o modelo) chama; os outros seguem adiados ate a prova voltar (ok solta; falha da conta rearma
--     15 min) ou a vaga vencer (2 min: prova que nunca voltou nao trava para sempre). Horizonte de 24 h.
-- A funcao passa de stable a volatile (grava a vaga). Patch ancora-aborta: so troca se o corpo vivo for o de
-- alertas_14_openrouter_registro.sql (md5(prosrc) 0e2e14b663d6e10b395d914fcdae2fe1).
-- Rollback: alertas_14b_openrouter_freio_rollback.sql.

do $guarda$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_ia_freio(text,text,interval)'::regprocedure)
     is distinct from '0e2e14b663d6e10b395d914fcdae2fe1' then
    raise exception 'alertas_14b: ob_ia_freio vivo nao e o de alertas_14_openrouter_registro.sql - abortado';
  end if;
end
$guarda$;

create table public.ob_ia_freio_sonda (
  edge   text not null check (edge ~ '^[a-z0-9][a-z0-9-]{0,59}$'),
  escopo text not null check (escopo = '*' or escopo ~ '^[A-Za-z0-9._:/@~+-]{0,120}$'),
  ate    timestamptz not null,
  primary key (edge, escopo)
);

comment on table public.ob_ia_freio_sonda is
  'Tarefa 13.0 (review MI1): a vaga da chamada de prova do freio do OpenRouter, por edge e escopo (''*'' = conta, ou o '
  'modelo). So codigos e instantes. Escrita so por ob_ia_freio.';

alter table public.ob_ia_freio_sonda enable row level security;
revoke all on table public.ob_ia_freio_sonda from public, anon, authenticated, service_role;
grant select, insert, update on table public.ob_ia_freio_sonda to service_role;

create or replace function public.ob_ia_freio(p_edge text, p_modelo text, p_janela interval default interval '15 minutes')
returns jsonb
language plpgsql
volatile
security invoker
set search_path = public, pg_temp
as $f$
declare
  v_ts     timestamptz;
  v_codigo text;
  v_escopo text;
  v_ganhou boolean;
  v_ate    timestamptz;
begin
  -- a falha da conta mais recente que vale para este pedido: da conta (qualquer modelo) ou deste modelo
  select c.ts, c.codigo into v_ts, v_codigo
    from public.ob_ia_chamadas c
   where c.edge = p_edge
     and c.ts > now() - interval '24 hours'
     and public.ob_ia_codigo_conta(c.codigo)
     and (c.codigo <> 'modelo_indisponivel' or c.modelo is not distinct from p_modelo)
   order by c.ts desc
   limit 1;
  if v_ts is null then
    return jsonb_build_object('frear', false);
  end if;

  -- um sucesso depois dela solta (da conta: qualquer modelo da edge; do modelo: so o mesmo modelo)
  if exists (select 1 from public.ob_ia_chamadas o
              where o.edge = p_edge and o.codigo = 'ok' and o.ts > v_ts
                and (v_codigo <> 'modelo_indisponivel' or o.modelo is not distinct from p_modelo)) then
    return jsonb_build_object('frear', false);
  end if;

  if v_ts > now() - p_janela then
    return jsonb_build_object('frear', true, 'codigo', v_codigo, 'desde', v_ts, 'ate', v_ts + p_janela);
  end if;

  -- janela vencida: uma chamada de prova por vez
  v_escopo := case when v_codigo = 'modelo_indisponivel' then coalesce(p_modelo, '') else '*' end;
  insert into public.ob_ia_freio_sonda as s (edge, escopo, ate)
       values (p_edge, v_escopo, now() + interval '2 minutes')
  on conflict (edge, escopo) do update set ate = excluded.ate where s.ate < now()
  returning true into v_ganhou;
  if coalesce(v_ganhou, false) then
    return jsonb_build_object('frear', false, 'sonda', true, 'codigo', v_codigo, 'desde', v_ts);
  end if;
  select s.ate into v_ate from public.ob_ia_freio_sonda s where s.edge = p_edge and s.escopo = v_escopo;
  return jsonb_build_object('frear', true, 'codigo', v_codigo, 'desde', v_ts, 'ate', v_ate, 'aguardando_sonda', true);
end
$f$;

revoke all on function public.ob_ia_freio(text, text, interval) from public, anon, authenticated;
grant execute on function public.ob_ia_freio(text, text, interval) to service_role;
