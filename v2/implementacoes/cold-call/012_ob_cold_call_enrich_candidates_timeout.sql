-- Cold call (tarefa 4.0): tempo limite proprio para ob_cold_call_enrich_candidates.
-- A edge ob-cold-call-enrich chama esta RPC pela API (PostgREST), que roda com o limite de 8 s do
-- papel authenticator. A RPC le a fila ob_cold_call_queue, cujo tempo varia de ~1 s a ~13 s
-- (medido em 14/10/2026; a variacao e' da view da tarefa 1.0, fora desta tarefa). Pela API, a
-- simulacao falhou com "statement timeout" em 5 de 5 tentativas.
-- O PostgREST aplica o statement_timeout declarado na propria funcao (db-hoisted-tx-settings),
-- entao o limite maior vale so para esta RPC; nada muda para o resto da API.
-- Rollback: alter function public.ob_cold_call_enrich_candidates(integer, integer) reset statement_timeout;

alter function public.ob_cold_call_enrich_candidates(integer, integer) set statement_timeout = '60s';
