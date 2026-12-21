-- =============================================================================
-- alertas_14_openrouter_registro · SUÍTE (tarefa 13.0 de prd-alertas-acionaveis, etapa A: 13.2 registro + 13.5 sonda)
--
-- Um `do $suite$` só, que termina SEMPRE em raise exception 'PLACAR …' → a transação volta inteira, zero resíduo
-- (inclusive o net.http_post do kick: a fila do pg_net só é lida depois do commit). Sem a palavra de apagar linha (o
-- execute_sql do MCP recusa): a retenção é testada chamando ob_ia_limpar(). Antes de publicar, roda depois do texto
-- das duas migrações na MESMA transação; depois, sozinha.
-- Fixtures: edge 'zzt14-…' (nenhuma edge real tem esse nome), modelo 'zzt14/modelo-…'.
-- Desde a review (MI1): as asserções 15-21f cobrem o freio de alertas_14b_openrouter_freio.sql; 27b a tabela da vaga.
-- Rodada do arquivo pelo envelope que publica md5(texto) num raise warning (MI5): ver a ficha.
-- =============================================================================
do $suite$
declare
  v_id     bigint;
  v_j      jsonb;
  v_n      int;
  v_err    text;
  v_falhas text[] := '{}';
  v_total  int := 0;
  c_esperado constant int := 36;
begin
  create temp table _t14 (n text, ok boolean, msg text) on commit drop;
  create or replace function pg_temp._ok(p_n text, p_ok boolean, p_msg text) returns void language sql as
    $f$ insert into _t14 values (p_n, coalesce(p_ok, false), p_msg) $f$;

  -- 1-3: a regra de natureza
  perform pg_temp._ok('01', public.ob_ia_natureza('ok') = 'ok'
                        and (select bool_and(public.ob_ia_natureza(c) = 'configuracao') from unnest(array['sem_credito',
                              'limite_da_chave', 'orcamento', 'chave_recusada', 'modelo_indisponivel', 'pedido_recusado',
                              'secret_ausente']) c)
                        and (select bool_and(public.ob_ia_natureza(c) = 'transitorio') from unnest(array['orcamento_em_voo',
                              'limite_de_requisicoes', 'provedor_fora', 'tempo_esgotado', 'falha_de_rede',
                              'resposta_sem_campo']) c),
                      'natureza de cada um dos 14 códigos');
  perform pg_temp._ok('02', public.ob_ia_natureza('LLM sem campo util') is null and public.ob_ia_natureza(null) is null,
                      'código desconhecido ou nulo: sem natureza');
  perform pg_temp._ok('03', (select array_agg(c order by c) from unnest(array['ok', 'sem_credito', 'limite_da_chave',
                               'orcamento', 'chave_recusada', 'modelo_indisponivel', 'pedido_recusado', 'secret_ausente',
                               'orcamento_em_voo', 'limite_de_requisicoes', 'provedor_fora', 'tempo_esgotado',
                               'falha_de_rede', 'resposta_sem_campo']) c where public.ob_ia_codigo_conta(c))
                            = array['chave_recusada', 'limite_da_chave', 'modelo_indisponivel', 'orcamento',
                                    'secret_ausente', 'sem_credito'],
                      'falha da conta (K13.2): as 6 configurações; pedido_recusado fora (pode ser da pessoa)');

  -- 4-6: o registro grava só o que a lista permite
  v_id := public.ob_ia_chamada_registrar(jsonb_build_object('edge', 'zzt14-a', 'acao', 'li-offer-ai-v3',
            'modelo', 'zzt14/modelo-a', 'http', 402, 'codigo', 'sem_credito', 'limit_source', 'openrouter_credits',
            'max_tokens', 1024, 'ref_id', gen_random_uuid()));
  perform pg_temp._ok('04', (select natureza = 'configuracao' and http = 402 and max_tokens = 1024 and tokens_out is null
                               from public.ob_ia_chamadas where id = v_id),
                      'registro de 402 sem crédito: natureza derivada do código');
  perform pg_temp._ok('05', (select array_agg(column_name::text order by ordinal_position) from information_schema.columns
                              where table_schema = 'public' and table_name = 'ob_ia_chamadas')
                            = array['id', 'ts', 'edge', 'acao', 'modelo', 'http', 'codigo', 'natureza', 'limit_source',
                                    'retry_after_s', 'tokens_in', 'tokens_out', 'max_tokens', 'custo', 'ref_id'],
                      'ob_ia_chamadas não tem coluna de texto livre (LGPD)');
  v_id := public.ob_ia_chamada_registrar(jsonb_build_object('edge', 'zzt14-a', 'modelo', 'zzt14/modelo-a', 'http', 200,
            'codigo', 'ok', 'natureza', 'ok', 'tokens_in', 1500, 'tokens_out', 180, 'custo', 0.00034));
  perform pg_temp._ok('06', (select custo = 0.00034 and tokens_out = 180 from public.ob_ia_chamadas where id = v_id),
                      'registro de sucesso com tokens e custo');

  -- 7-14: o que o registro recusa
  begin perform public.ob_ia_chamada_registrar(jsonb_build_object('edge', 'zzt14-a', 'codigo', 'ok', 'texto', 'x'));
        v_err := null; exception when others then v_err := sqlstate || ' ' || sqlerrm; end;
  perform pg_temp._ok('07', v_err like '22023 %chave nao permitida (texto)%', 'chave fora da lista recusada');
  begin perform public.ob_ia_chamada_registrar(jsonb_build_object('edge', 'zzt14-a', 'codigo', 'LLM sem campo util'));
        v_err := null; exception when others then v_err := sqlstate || ' ' || sqlerrm; end;
  perform pg_temp._ok('08', v_err like '22023 %codigo desconhecido%', 'código desconhecido recusado');
  begin perform public.ob_ia_chamada_registrar(jsonb_build_object('edge', 'zzt14-a', 'codigo', 'sem_credito',
                                                                  'natureza', 'transitorio'));
        v_err := null; exception when others then v_err := sqlstate || ' ' || sqlerrm; end;
  perform pg_temp._ok('09', v_err like '22023 %natureza transitorio nao e a do codigo sem_credito%',
                      'natureza que não bate com o código recusada');
  begin perform public.ob_ia_chamada_registrar(jsonb_build_object('edge', 'Gen Li Copy', 'codigo', 'ok'));
        v_err := null; exception when others then v_err := sqlstate || ' ' || sqlerrm; end;
  perform pg_temp._ok('10', v_err like '22023 %check%', 'nome de edge fora do formato recusado');
  begin perform public.ob_ia_chamada_registrar(jsonb_build_object('edge', 'zzt14-a', 'codigo', 'ok', 'http', 700));
        v_err := null; exception when others then v_err := sqlstate || ' ' || sqlerrm; end;
  perform pg_temp._ok('11', v_err like '22023 %', 'http fora de 0..599 recusado');
  begin perform public.ob_ia_chamada_registrar(jsonb_build_object('edge', 'zzt14-a', 'codigo', 'ok', 'tokens_out', -1));
        v_err := null; exception when others then v_err := sqlstate || ' ' || sqlerrm; end;
  perform pg_temp._ok('12', v_err like '22023 %', 'tokens negativos recusados');
  begin perform public.ob_ia_chamada_registrar(jsonb_build_object('edge', 'zzt14-a', 'codigo', 'ok', 'tokens_in', 'muitos'));
        v_err := null; exception when others then v_err := sqlstate || ' ' || sqlerrm; end;
  perform pg_temp._ok('13', v_err like '22023 %', 'número ilegível recusado como 22023 (não 22P02 cru)');
  begin perform public.ob_ia_chamada_registrar('[1]'::jsonb);
        v_err := null; exception when others then v_err := sqlstate || ' ' || sqlerrm; end;
  perform pg_temp._ok('14', v_err like '22023 %objeto%', 'p que não é objeto recusado');

  -- 15-21 (+ 21b-21f): o freio - desde alertas_14b_openrouter_freio.sql (review MI1): falha da CONTA freia a edge
  -- para qualquer modelo; modelo_indisponivel so o modelo; vencida a janela, UMA chamada de prova por vez
  perform pg_temp._ok('15', public.ob_ia_freio('zzt14-b', 'zzt14/modelo-b') = '{"frear": false}'::jsonb,
                      'sem registro: não freia');
  insert into public.ob_ia_chamadas (ts, edge, modelo, http, codigo, natureza)
    values (now() - interval '5 minutes', 'zzt14-b', 'zzt14/modelo-b', 402, 'sem_credito', 'configuracao');
  v_j := public.ob_ia_freio('zzt14-b', 'zzt14/modelo-b');
  perform pg_temp._ok('16', (v_j->>'frear')::boolean and v_j->>'codigo' = 'sem_credito'
                            and (v_j->>'ate')::timestamptz = now() + interval '10 minutes',
                      'sem crédito há 5 min: freia até 15 min depois da falha');
  perform pg_temp._ok('17', (public.ob_ia_freio('zzt14-b', 'zzt14/outro')->>'frear')::boolean
                            and public.ob_ia_freio('zzt14-c', 'zzt14/modelo-b') = '{"frear": false}'::jsonb,
                      'falha da conta freia a edge para qualquer modelo, não as outras edges');
  insert into public.ob_ia_chamadas (ts, edge, modelo, http, codigo, natureza)
    values (now() - interval '2 minutes', 'zzt14-b', 'zzt14/outro', 200, 'ok', 'ok');
  perform pg_temp._ok('18', public.ob_ia_freio('zzt14-b', 'zzt14/modelo-b') = '{"frear": false}'::jsonb,
                      'um sucesso da edge depois da falha da conta (de qualquer modelo) solta o freio');
  insert into public.ob_ia_chamadas (ts, edge, modelo, http, codigo, natureza)
    values (now() - interval '20 minutes', 'zzt14-d', 'zzt14/modelo-d', 401, 'chave_recusada', 'configuracao');
  v_j := public.ob_ia_freio('zzt14-d', 'zzt14/modelo-d');
  perform pg_temp._ok('19', (v_j->>'frear')::boolean is false and (v_j->>'sonda')::boolean
                            and (public.ob_ia_freio('zzt14-d', 'zzt14/modelo-x')->>'aguardando_sonda')::boolean
                            and (public.ob_ia_freio('zzt14-d', 'zzt14/modelo-d', interval '30 minutes')->>'frear')::boolean,
                      'janela vencida: a 1ª chamada é a prova, a 2ª espera; com janela de 30 segue freando');
  insert into public.ob_ia_chamadas (ts, edge, modelo, http, codigo, natureza)
    values (now() - interval '1 minute', 'zzt14-e', 'zzt14/modelo-e', 400, 'pedido_recusado', 'configuracao'),
           (now() - interval '1 minute', 'zzt14-e', 'zzt14/modelo-e', 429, 'limite_de_requisicoes', 'transitorio'),
           (now() - interval '1 minute', 'zzt14-e', 'zzt14/modelo-e', 402, 'orcamento_em_voo', 'transitorio');
  perform pg_temp._ok('20', public.ob_ia_freio('zzt14-e', 'zzt14/modelo-e') = '{"frear": false}'::jsonb,
                      'pedido recusado, 429 e 402 em voo não freiam');
  insert into public.ob_ia_chamadas (ts, edge, modelo, http, codigo, natureza)
    values (now() - interval '3 minutes', 'zzt14-e', null, 500, 'secret_ausente', 'configuracao');
  perform pg_temp._ok('21', (public.ob_ia_freio('zzt14-e', null)->>'frear')::boolean
                            and (public.ob_ia_freio('zzt14-e', 'zzt14/modelo-e')->>'frear')::boolean,
                      'segredo ausente (modelo nulo) freia a edge toda');
  insert into public.ob_ia_chamadas (ts, edge, modelo, http, codigo, natureza)
    values (now() - interval '3 minutes', 'zzt14-g', 'zzt14/modelo-g', 404, 'modelo_indisponivel', 'configuracao');
  perform pg_temp._ok('21b', (public.ob_ia_freio('zzt14-g', 'zzt14/modelo-g')->>'frear')::boolean
                             and public.ob_ia_freio('zzt14-g', 'zzt14/outro') = '{"frear": false}'::jsonb,
                      'modelo indisponível freia só aquele modelo');
  insert into public.ob_ia_chamadas (ts, edge, modelo, http, codigo, natureza)
    values (now() - interval '1 minute', 'zzt14-g', 'zzt14/outro', 200, 'ok', 'ok');
  perform pg_temp._ok('21c', (public.ob_ia_freio('zzt14-g', 'zzt14/modelo-g')->>'frear')::boolean,
                      'sucesso de outro modelo não solta o freio de modelo indisponível');
  update public.ob_ia_freio_sonda set ate = now() - interval '1 second' where edge = 'zzt14-d';
  perform pg_temp._ok('21d', (public.ob_ia_freio('zzt14-d', 'zzt14/modelo-d')->>'sonda')::boolean,
                      'prova que não voltou em 2 min: a vaga vence e outra chamada vira a prova');
  insert into public.ob_ia_chamadas (ts, edge, modelo, http, codigo, natureza)
    values (now() - interval '30 hours', 'zzt14-h', 'zzt14/modelo-h', 402, 'sem_credito', 'configuracao');
  perform pg_temp._ok('21e', public.ob_ia_freio('zzt14-h', 'zzt14/modelo-h') = '{"frear": false}'::jsonb,
                      'falha de mais de 24 h não freia nem pede prova');
  perform pg_temp._ok('21f', (select provolatile = 'v' and md5(prosrc) <> '0e2e14b663d6e10b395d914fcdae2fe1'
                                from pg_proc where oid = 'public.ob_ia_freio(text,text,interval)'::regprocedure)
                             and (select count(*) from public.ob_ia_freio_sonda where edge like 'zzt14-%') = 1,
                      'ob_ia_freio é o de alertas_14b (volatile) e só a edge da prova ganhou vaga');

  -- 22-25: a sonda de saldo
  v_id := public.ob_ia_saldo_gravar(jsonb_build_object('fonte', 'credits', 'chave', 'inferencia', 'http', 200,
            'codigo', 'ok', 'total_credits', 100.5, 'total_usage', 25.75));
  perform pg_temp._ok('22', (select saldo = 74.75 from public.ob_ia_saldo where id = v_id), 'saldo = credits − usage');
  begin perform public.ob_ia_saldo_gravar(jsonb_build_object('fonte', 'credits', 'http', 200, 'codigo', 'ok'));
        v_err := null; exception when others then v_err := sqlstate || ' ' || sqlerrm; end;
  perform pg_temp._ok('23', v_err like '22023 %', 'ok sem número recusado');
  begin perform public.ob_ia_saldo_gravar(jsonb_build_object('fonte', 'key', 'codigo', 'ok', 'usage', 1, 'label', 'x'));
        v_err := null; exception when others then v_err := sqlstate || ' ' || sqlerrm; end;
  perform pg_temp._ok('24', v_err like '22023 %chave nao permitida (label)%', 'label da chave não entra');
  v_j := public.ob_ia_saldo_kick();
  perform pg_temp._ok('25', (v_j->>'chamado')::boolean and (v_j->>'request_id') is not null and v_j ? 'limpeza',
                      'kick: lê o segredo, limpa e enfileira a chamada (desfeita com a transação)');

  -- 26: a retenção
  insert into public.ob_ia_chamadas (ts, edge, codigo, natureza)
    values (now() - interval '31 days', 'zzt14-f', 'ok', 'ok'), (now() - interval '29 days', 'zzt14-f', 'ok', 'ok');
  insert into public.ob_ia_saldo (ts, fonte, codigo) values (now() - interval '91 days', 'kick', 'secret_ausente');
  v_j := public.ob_ia_limpar();
  perform pg_temp._ok('26', (select count(*) from public.ob_ia_chamadas where edge = 'zzt14-f') = 1
                            and not exists (select 1 from public.ob_ia_saldo where ts < now() - interval '90 days')
                            and (v_j->>'chamadas_apagadas')::int >= 1 and (v_j->>'saldo_apagadas')::int >= 1,
                      'retenção: 30 dias nas chamadas, 90 no saldo');

  -- 27-29: permissões
  perform pg_temp._ok('27', not exists (select 1 from information_schema.role_table_grants g
                                         where g.table_schema = 'public' and g.table_name in ('ob_ia_chamadas', 'ob_ia_saldo')
                                           and g.grantee in ('anon', 'authenticated', 'PUBLIC'))
                        and (select array_agg(distinct g.privilege_type::text order by g.privilege_type::text)
                               from information_schema.role_table_grants g
                              where g.table_schema = 'public' and g.table_name in ('ob_ia_chamadas', 'ob_ia_saldo')
                                and g.grantee = 'service_role') = array['INSERT', 'SELECT'],
                      'tabelas: nada para anon/authenticated; service_role só lê e insere');
  perform pg_temp._ok('27b', not exists (select 1 from information_schema.role_table_grants g
                                          where g.table_schema = 'public' and g.table_name = 'ob_ia_freio_sonda'
                                            and g.grantee in ('anon', 'authenticated', 'PUBLIC'))
                         and (select array_agg(g.privilege_type::text order by g.privilege_type::text)
                                from information_schema.role_table_grants g
                               where g.table_schema = 'public' and g.table_name = 'ob_ia_freio_sonda'
                                 and g.grantee = 'service_role') = array['INSERT', 'SELECT', 'UPDATE'],
                      'vaga da prova: nada para anon/authenticated; service_role lê, insere e atualiza (o freio é invoker)');
  perform pg_temp._ok('28', (select bool_and(not has_function_privilege(r, f, 'execute'))
                               from unnest(array['anon', 'authenticated']) r,
                                    unnest(array['public.ob_ia_natureza(text)', 'public.ob_ia_codigo_conta(text)',
                                                 'public.ob_ia_chamada_registrar(jsonb)',
                                                 'public.ob_ia_freio(text,text,interval)', 'public.ob_ia_limpar()',
                                                 'public.ob_ia_saldo_gravar(jsonb)', 'public.ob_ia_saldo_kick()']) f),
                      'funções: nenhuma executável por anon/authenticated');
  perform pg_temp._ok('29', has_function_privilege('service_role', 'public.ob_ia_chamada_registrar(jsonb)', 'execute')
                        and has_function_privilege('service_role', 'public.ob_ia_freio(text,text,interval)', 'execute')
                        and has_function_privilege('service_role', 'public.ob_ia_saldo_gravar(jsonb)', 'execute')
                        and not has_function_privilege('service_role', 'public.ob_ia_limpar()', 'execute')
                        and not has_function_privilege('service_role', 'public.ob_ia_saldo_kick()', 'execute'),
                      'service_role: registra, consulta o freio e grava a sonda; não limpa nem dispara o kick');

  perform pg_temp._ok('30', (select count(*) from _t14 where n <> '30') = c_esperado - 1, 'contagem de asserções');

  select count(*), coalesce(array_agg(n || ' ' || msg order by n) filter (where not ok), '{}')
    into v_total, v_falhas from _t14;
  raise warning 'PLACAR alertas_14: %/% ok (esperado %)', v_total - cardinality(v_falhas), v_total, c_esperado;
  raise exception 'PLACAR alertas_14: %/% ok (esperado %)%', v_total - cardinality(v_falhas), v_total, c_esperado,
    case when cardinality(v_falhas) > 0 then E' · FALHAS:\n' || array_to_string(v_falhas, E'\n') else '' end;
end;
$suite$;
