-- =============================================================================
-- 052b_ob_cx_apply_prompts_lote.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 6.0 (prd-site-empresa-e-ofertas) - tratamento do review (m2a)
--
-- m2a do review da 6.0: as quatro medidas da 6.6 so se atribuiam ao prompt certo PELO RELOGIO (a janela de chamadas entre as
-- migrations do ponteiro): nem ob_cx_ai_calls nem os eventos do lote guardavam o prompt, e a resposta HTTP some do pg_net em
-- 6 h. Trocar o ponteiro no meio de uma rodada misturaria versoes sem rastro. Agora:
--   * a edge v9 manda, em CADA resultado do lote, "prompts": {uso: prompt_id} (score/score_juiz ou copy/copy_juiz) - o
--     jsonb_to_recordset dos applies ja ignorava chave a mais, entao a edge v8 segue funcionando com isto aplicado;
--   * ob_cx_prompts_do_lote(p_results): os objetos "prompts" DISTINTOS do lote (so chave [a-z_] e id ob_cx_*; o resto cai);
--   * ob_cx_score_apply e ob_cx_copy_apply gravam "prompts" no data do evento do lote (pontuacao_lote / copy_lote).
-- PATCH ANCORA-ABORTA: cada apply so muda se o corpo vivo tiver o md5 esperado (o de antes: score 09f39c82... = 018/023a, copy
-- db125923... = 025d) e a ancora aparecer UMA vez; o corpo novo tem de dar o md5 calculado antes (score 04e12f66..., copy
-- 8235c4c6...). Qualquer divergencia aborta a migration inteira. A troca e UMA linha de cada evento:
--   antes:  'chamadas_pagas', v_pagas, 'custo_usd', v_gasto, 'motivos', v_motivos));
--   depois: 'chamadas_pagas', v_pagas, 'custo_usd', v_gasto, 'motivos', v_motivos,
--                                'prompts', public.ob_cx_prompts_do_lote(p_results)));
-- Nada fora do prefixo ob_cx_. As duas RPCs mantem assinatura, dono, ACL, SECURITY DEFINER e configs (create or replace a
-- partir do pg_get_functiondef).
-- =============================================================================

create or replace function public.ob_cx_prompts_do_lote(p_results jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select coalesce(jsonb_agg(distinct x.p), '[]'::jsonb)
    from (select (select jsonb_object_agg(t.k, t.v) from jsonb_each_text(e.r -> 'prompts') as t(k, v)
                   where t.k ~ '^[a-z_]{1,20}$' and t.v ~ '^ob_cx_[a-z0-9_]{1,60}$') as p
            from jsonb_array_elements(case when jsonb_typeof(p_results) = 'array' then p_results else '[]'::jsonb end) as e(r)
           where jsonb_typeof(e.r -> 'prompts') = 'object') x
   where x.p is not null
$$;
revoke all on function public.ob_cx_prompts_do_lote(jsonb) from public, anon, authenticated, service_role;

do $patch$
declare
  c_ancora constant text := $a$'chamadas_pagas', v_pagas, 'custo_usd', v_gasto, 'motivos', v_motivos));$a$;
  c_novo   constant text := $n$'chamadas_pagas', v_pagas, 'custo_usd', v_gasto, 'motivos', v_motivos,
                               'prompts', public.ob_cx_prompts_do_lote(p_results)));$n$;
  r record;
  v_src text;
begin
  for r in select * from (values
             ('public.ob_cx_score_apply(uuid,uuid,jsonb,text,boolean)'::regprocedure, '09f39c822aebb261ef73519216a2206f', '04e12f66ce812d2d758bcff8a986e8fd'),
             ('public.ob_cx_copy_apply(uuid,uuid,jsonb,text,boolean)'::regprocedure,  'db125923093d8d3e17c8ef0e097af689', '8235c4c6e2d21f21afa102a7ad21f958'))
             as t(fn, antes, depois)
  loop
    select prosrc into v_src from pg_proc where oid = r.fn;
    if md5(v_src) <> r.antes then
      raise exception 'corpo_inesperado: % tem md5 % (esperado %) - nada aplicado', r.fn, md5(v_src), r.antes;
    end if;
    if (length(v_src) - length(replace(v_src, c_ancora, ''))) / length(c_ancora) <> 1 then
      raise exception 'ancora_ambigua: % - nada aplicado', r.fn;
    end if;
    execute replace(pg_get_functiondef(r.fn), c_ancora, c_novo);
    select prosrc into v_src from pg_proc where oid = r.fn;
    if md5(v_src) <> r.depois then
      raise exception 'corpo_novo_inesperado: % deu md5 % (esperado %) - nada aplicado', r.fn, md5(v_src), r.depois;
    end if;
  end loop;
end
$patch$;
