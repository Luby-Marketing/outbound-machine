-- =============================================================================
-- 032_ob_cx_sync_cron.sql  -  tarefa 7.0, review M1. Escrita como proposta e APLICADA com o "sim" da dona (15/10/2026)
--
-- O QUE FAZ: a cada 30 min, para cada rodada com campanha (campanha_pausada/ativada), rodar
-- ob_cx_sync_supressao(..., false): quem pediu para parar DEPOIS da construcao (opt-out gravado num lead antigo da
-- mesma pessoa, ou ob_suppression) tem o lead PROPRIO da feature marcado do_not_contact, e o ob_tick para a matricula
-- no tick seguinte (linha 161). Fecha a janela entre a 1a e a 2a mensagem (4 dias uteis na campanha de teste).
--
-- POR QUE FOI PERGUNTADO ANTES: escreve do_not_contact em lead de gente real sem um "sim" por vez - decisao da dona,
-- tomada em 15/10/2026 ("instalar o cron agora"). A skill (8.0) continua conferindo ob_cx_recheck antes de ativar.
--
-- O QUE TOCA: so leads cujo id esta em ob_cx_round_items.lead_id (os que a feature criou), ob_suppression (linha nova
-- por URL, so opt-out explicito), ob_cx_round_items e ob_cx_events. Nada do motor e alterado; empresa bloqueada NAO
-- e escrita (fica com o /bloqueio).
--
-- MINUTOS: 25 e 55 - impares (ob_tick_* roda */2), fora de ...1 (warmup_tick: 1,11,...,51), ...3 (ob_drain_email),
-- ...7 (ob_cx_enrich_poll 17/27/47/57 e ob_li_comment_watch 37), ...9 (ob_eng_tick) e de */10, */15. So dividem minuto
-- com os jobs de todo minuto. Nao usa pg_net: e SQL direto.
-- =============================================================================

create or replace function public.ob_cx_sync_kick()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  r     record;
  v_res jsonb;
  v_out jsonb := '[]';
begin
  for r in select id from public.ob_cx_rounds
            where campaign_id is not null and phase in ('campanha_pausada', 'ativada') order by id loop
    begin
      v_res := public.ob_cx_sync_supressao(r.id, 'cron ob_cx_sync_supressao', false);
      if (v_res->>'marcados')::int > 0 or (v_res->>'pendentes_de_bloqueio')::int > 0 then
        v_out := v_out || jsonb_build_object('round_id', r.id, 'marcados', v_res->'marcados',
                                             'pendentes_de_bloqueio', v_res->'pendentes_de_bloqueio');
      end if;
    exception when others then
      -- uma rodada com problema nao trava as outras; o erro fica no log com o codigo (nunca silencioso)
      raise warning 'ob_cx_sync_kick: rodada % falhou: % (%)', r.id, sqlerrm, sqlstate;
    end;
  end loop;
  return jsonb_build_object('rodadas_com_acao', v_out);
end;
$$;

revoke all on function public.ob_cx_sync_kick() from public, anon, authenticated;

select cron.schedule('ob_cx_sync_supressao', '25,55 * * * *', $cron$select public.ob_cx_sync_kick()$cron$);
