-- =============================================================================
-- 024b_ob_cx_prompt_score_regra_oferta.sql  -  APLICADO PELA DONA NO SQL EDITOR (15/10/2026)
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 5.0 (prd-campanha-conexoes) - o REVIEW (M1)
--
-- O prompt da nota (ob_cx_score_v1) ganha a regra que a barreira v5 passou a cobrar: o vocabulario da OFERTA (cargos,
-- tecnologias, empresas) nao vale como fato da pessoa - "o perfil nao mostra sistema legado" sim, "sem COBOL" nao.
-- Sem isso o modelo pode escrever o que a barreira agora reprova (tentativa paga, volta a fila).
-- ⚠️ 15/10: o apply_migration deste UPDATE voltou "declined" (o INSERT do juiz, na mesma migration, passou sozinho
-- como 024a). Aplicado pela dona no SQL Editor em 15/10, por isso NAO esta em schema_migrations. Conferido: a regra
-- aparece 1 vez no prompt, md5(prompt) de ob_cx_score_v1 = ba3cb9389dabe193277e1ee2736e5843, e o md5 dos outros
-- prompts igual ao de antes (f87f2b7e...). Rodar de novo nao faz nada (guarda pelo position).
-- =============================================================================

update public.prompts
   set prompt = replace(prompt,
     '   - não cite o nome da pessoa nem de nenhuma empresa que não esteja em PESSOA;',
     '   - não cite o nome da pessoa nem de nenhuma empresa que não esteja em PESSOA;
   - não atribua à pessoa cargos, tecnologias ou empresas que só aparecem na OFERTA: para dizer que falta um sinal, diga "o perfil não mostra sistema legado", sem nomear tecnologia que não está em PESSOA;')
 where id = 'ob_cx_score_v1'
   and position('só aparecem na OFERTA' in prompt) = 0;
