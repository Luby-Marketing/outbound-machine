-- =============================================================================
-- 048e_ob_cx_prompt_score_escolha.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 6.0 (prd-site-empresa-e-ofertas), subtarefa 6.6 - A ESCOLHA (nao e ajuste)
--
-- Nenhum texto novo: so o PONTEIRO volta para a versao medida que fechou as quatro metas pre-registradas. As quatro medidas da
-- amostra (as mesmas 37 pessoas triadas, oferta modernizacao-de-legado v3; detalhe em INTEGRACAO-site-6-0.md):
--   medida  nota / juiz          sem nota      M-a (D no setor/porte >= 70)  M-b (sem decisao < 50)  M-d
--   1       v2 / juiz v1         28 de 37      0 de 3 (os 3 sem nota)        5 de 14 (9 sem nota)    ok
--   2       v3 / juiz v2 (048b)   1 de 37      3 de 3                        14 de 14                ok
--   3       v4 / juiz v2 (048c)   3 de 37      2 de 3 (1 sem nota)           14 de 14                ok
--   4       v5 / juiz v2 (048d)   2 de 37      2 de 3 (1 sem nota)           14 de 14                ok
-- A v4 e a v5 leram a industria do cadastro de um jeito so (o bloco "COMO LER A INDUSTRIA"), mas o mesmo decisor no setor e
-- no porte (o de seguros, a pessoa mais aderente da amostra) saiu SEM NOTA nas duas - seis recusas seguidas da barreira -,
-- quando na v3 saiu com 88 na 1a tentativa. A v3 fica como a vigente (as metas pre-registradas sao o criterio); a leitura
-- instavel da industria na v3 (1 de 4 "Software Development" lida fora dos setores) vira ressalva, e a saida sugerida e
-- deterministica (o setor do cadastro calculado no SQL, como o mercado), nao mais texto no prompt. Voltar para a v5 = uma
-- migration de ponteiro, sem texto novo. As v4/v5 ficam no banco como registro.
-- =============================================================================

create or replace function public.ob_cx_prompts_vigentes()
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select '{"score": "ob_cx_score_v3", "score_juiz": "ob_cx_score_juiz_v2", "voz": "ob_cx_voice_v1", "copy": "ob_cx_copy_v2", "copy_juiz": "ob_cx_copy_juiz_v2"}'::jsonb
$$;
