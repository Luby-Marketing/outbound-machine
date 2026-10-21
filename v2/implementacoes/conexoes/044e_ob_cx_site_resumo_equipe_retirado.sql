-- =============================================================================
-- 044e_ob_cx_site_resumo_equipe_retirado.sql  -  migration ob_cx_site_v4e_resumo_equipe (o tratamento do review da
-- tarefa 4.0 de prd-site-empresa-e-ofertas; 04_task_review.md, secao "Tratamento")
--
-- So DADO, uma vez. A 044d alargou a pagina de equipe (m2: governanca, conselho, corpo clinico...) e o validador do resumo
-- recusa uma URL dela - inclusive no CHECK ob_cx_sites_resumo_conteudo_check, que o Postgres confere em TODO update da
-- linha. O resumo da Sisprime (21/10, edge v8) cita /governanca entre as paginas lidas: a linha ficou fora do contrato, e
-- qualquer update que mantem o resumo (o ob_cx_site_reler, por exemplo) e recusado com 23514 - medido: o reler da
-- Sisprime voltou o erro e nao gravou nada. (O comentario da 044d dizia que o reler resolveria: nao resolve.)
--
-- O que se faz: o resumo que nao passa no validador atual SAI da linha (resumo, storage_prefix, modelo_resumo e
-- aprofundado_em = null). A leitura da HOME fica (a decisao continua valida 90 dias); o Markdown daquela leitura deixa de
-- ter registro e sai na purga (o kick sem trabalho chama a edge so para purgar - M2, 044d). O aprofundamento volta pelo
-- caminho de sempre (a releitura, ou o deeps_faltando de uma rodada que reaproveite a home).
-- Filtro pelo proprio validador: so as linhas fora do contrato (medido antes: 1 - a Sisprime). Nenhuma outra tabela.
-- Licao (README, Dividas): apertar um validador que um CHECK chama exige limpar as linhas que ele passa a recusar.
-- =============================================================================
update public.ob_cx_sites
   set resumo = null, storage_prefix = null, modelo_resumo = null, aprofundado_em = null
 where resumo is not null
   and public.ob_cx_site_resumo_erro(resumo) is not null;
