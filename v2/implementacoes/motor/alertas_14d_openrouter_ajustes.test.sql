-- =============================================================================
-- HISTÓRICA desde a 14e (21/12/2026): a sucessora é alertas_14e_openrouter_edges.test.sql (32/32). Depois da 14e
-- esta suíte cai POR CONSTRUÇÃO em 5 asserções, todas da decisão D1 (falha da conta fecha com ok de qualquer edge) ou
-- do md5 do motivo: 18, 29, 34, 56, 66. Rodada do arquivo uma vez, em 21/12/2026 21:37:10–21:37:24 UTC, com o texto
-- de antes deste aviso (md5 6b45a778b9e94ee942b74f683cc5bfef, 37.020 bytes): PLACAR alertas_14d: 69/74, falhas
-- exatamente 18, 29, 34, 56, 66 (query_logs). Saldo e sonda (seções que a 14e não tocou) seguem passando aqui.
-- Não rodar como prova de estado atual; serve de registro do que a 14d garantia.
-- =============================================================================
-- alertas_14d_openrouter_ajustes · SUÍTE (tarefa 13.0, ajustes da review da B1: M1, M2, MI3, MI4). Sucede a suíte da
-- 14c (alertas_14c_openrouter_alertas.test.sql, que depois da 14d falha por construção nas asserções de régua e textos).
--
-- Um `do $suite$` só, que termina SEMPRE em raise exception 'PLACAR …': nada fica. Sem a palavra de apagar linha.
-- Fixtures só em ob_ia_chamadas e ob_ia_saldo, no futuro: saldo 2032 (10 em 10 dias), configuração 2033 (8 em 8 dias,
-- mais que os 7 dias da espera), fim de semana jun/2033, sonda 2034, motivo 2040+ (inserido em ordem). Edges 'zzt14c-…'
-- (nenhuma real), salvo gen-li-copy no futuro. A 69 é a única no presente (now() - 1 min).
-- Quem espera (M2): o bloco do fim de semana troca ob_openrouter_esperando() por uma de fixture DENTRO da transação e
-- devolve o corpo de antes logo depois (pg_get_functiondef); nenhuma linha de outbox é tocada.
-- A 50 troca o nome de ob_ia_saldo até o fim da suíte: não rodar no minuto 34 nem de :00/:15/:30/:45 até +3 min.
-- Rodada do arquivo pelo envelope que publica md5(texto) num raise warning.
-- =============================================================================
do $suite$
declare
  v_falhas text[] := '{}';
  v_total  int := 0;
  v_t      timestamptz;
  v_o      timestamptz;
  v_r1     uuid := gen_random_uuid();
  v_r2     uuid := gen_random_uuid();
  v_det    text;
  v_src    text;
  v_def_esp text;
  v_md5_esp text;
  c_esperado constant int := 74;
  c_ancora constant text := $a20$
  union all
  -- =========================================================================
  -- 19) COLD CALL$a20$;
  c_novo   constant text := $n20$
  union all
  -- =========================================================================
  -- 20) OPENROUTER - saldo da conta, falha de configuracao da conta/chave/modelo e sonda de saldo parada - NOTIFICA
  --     condicoes em ob_openrouter_alerts() (tarefa 13.0 de prd-alertas-acionaveis, 13.6), que nunca lanca
  select o.alert_key, o.severity, o.title, o.detail, o.notify from public.ob_openrouter_alerts() o
  union all
  -- =========================================================================
  -- 19) COLD CALL$n20$;
begin
  create temp table _t14d (n text, ok boolean, msg text) on commit drop;
  create or replace function pg_temp._ok(p_n text, p_ok boolean, p_msg text) returns void language sql as
    $f$ insert into _t14d values (p_n, coalesce(p_ok, false), p_msg) $f$;
  create or replace function pg_temp._ch(p_ts timestamptz, p_edge text, p_modelo text, p_codigo text, p_http int,
                                         p_ref uuid default null, p_acao text default null) returns void language sql as
    $f$ insert into public.ob_ia_chamadas (ts, edge, modelo, acao, http, codigo, natureza, ref_id)
        values (p_ts, p_edge, p_modelo, p_acao, p_http, p_codigo, public.ob_ia_natureza(p_codigo), p_ref) $f$;
  create or replace function pg_temp._cr(p_ts timestamptz, p_cred numeric, p_uso numeric) returns void language sql as
    $f$ insert into public.ob_ia_saldo (ts, fonte, chave, http, codigo, total_credits, total_usage)
        values (p_ts, 'credits', 'inferencia', 200, 'ok', p_cred, p_uso) $f$;
  create or replace function pg_temp._sd(p_ts timestamptz, p_fonte text, p_codigo text, p_http int) returns void
    language sql as
    $f$ insert into public.ob_ia_saldo (ts, fonte, chave, http, codigo, usage)
        values (p_ts, p_fonte, case when p_fonte in ('credits', 'key') then 'inferencia' end, p_http, p_codigo,
                case when p_fonte = 'key' and p_codigo = 'ok' then 0 end) $f$;
  create or replace function pg_temp._sev(p_agora timestamptz, p_key text) returns text language sql as
    $f$ select string_agg(a.severity, ',') from public.ob_openrouter_alerts(p_agora) a where a.alert_key = p_key $f$;
  create or replace function pg_temp._det(p_agora timestamptz, p_key text) returns text language sql as
    $f$ select string_agg(a.severity || ' || ' || a.title || ' || ' || a.detail, ',')
          from public.ob_openrouter_alerts(p_agora) a where a.alert_key = p_key $f$;
  create or replace function pg_temp._cfg(p_agora timestamptz) returns text language sql as
    $f$ select coalesce(string_agg(a.alert_key, ',' order by a.alert_key), '')
          from public.ob_openrouter_alerts(p_agora) a where a.alert_key like 'openrouter_config:%' $f$;
  create or replace function pg_temp._mot(p_key text, p_open timestamptz) returns text language sql as
    $f$ select m.classe || ' | ' || m.motivo from public.ob_alert_motivo(p_key, 'engine', p_open) m $f$;

  -- ===== SALDO — cenário k em 2032-01-01 12:00 + 10k dias; leituras às T-73h, T-49h, T-25h, T-1h =====
  -- 01-02: 3 dias de leitura, US$ 10/dia, saldo 30 → 3 dias → 🟡; uma leitura de erro depois é ignorada
  v_t := '2032-01-01 12:00+00';
  perform pg_temp._cr(v_t - interval '73 hours', 160, 100);
  perform pg_temp._cr(v_t - interval '49 hours', 160, 110);
  perform pg_temp._cr(v_t - interval '25 hours', 160, 120);
  perform pg_temp._cr(v_t - interval '1 hour', 160, 130);
  perform pg_temp._sd(v_t - interval '30 minutes', 'credits', 'sem_permissao', 403);
  perform pg_temp._ok('01', pg_temp._sev(v_t, 'openrouter_saldo') = 'warn', 'saldo para 3 dias: 🟡 (leitura de erro depois ignorada)');
  v_det := pg_temp._det(v_t, 'openrouter_saldo');
  perform pg_temp._ok('02', v_det like '%US$ 30,00%' and v_det like '%US$ 10,00 por dia%' and v_det like '%cerca de 3,0 dia(s)%'
                        and v_det like '%openrouter.ai%Credits%' and v_det like '%organização%' and v_det like '%01/01 às 11:00%'
                        and v_det like '%com 3 dias ou mais de leituras%',
                      'texto do saldo: saldo, gasto/dia, dias, o que fazer, instante, régua do vermelho');
  -- 03: saldo 15 → 1,5 dia com exatamente 3 dias de leitura → 🔴
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '73 hours', 145, 100);
  perform pg_temp._cr(v_t - interval '49 hours', 145, 110);
  perform pg_temp._cr(v_t - interval '25 hours', 145, 120);
  perform pg_temp._cr(v_t - interval '1 hour', 145, 130);
  perform pg_temp._ok('03', pg_temp._sev(v_t, 'openrouter_saldo') = 'error', 'MI3: 1,5 dia com 3 dias exatos de leitura: 🔴');
  -- 04: MI3 — o mesmo ritmo com 2 dias de leitura: só 🟡, e o texto diz por quê
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '49 hours', 145, 110);
  perform pg_temp._cr(v_t - interval '25 hours', 145, 120);
  perform pg_temp._cr(v_t - interval '1 hour', 145, 130);
  v_det := pg_temp._det(v_t, 'openrouter_saldo');
  perform pg_temp._ok('04', v_det like 'warn || %' and v_det like '%Com menos de 3 dias de leituras, o ritmo ainda não abre vermelho%',
                      'MI3: 1,5 dia com só 2 dias de leitura: 🟡, com o porquê');
  -- 05: exatamente 7 dias → nada
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '73 hours', 200, 100);
  perform pg_temp._cr(v_t - interval '49 hours', 200, 110);
  perform pg_temp._cr(v_t - interval '25 hours', 200, 120);
  perform pg_temp._cr(v_t - interval '1 hour', 200, 130);
  perform pg_temp._ok('05', pg_temp._sev(v_t, 'openrouter_saldo') is null, 'saldo para exatamente 7 dias: nada');
  -- 06: exatamente 2 dias → 🟡
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '73 hours', 150, 100);
  perform pg_temp._cr(v_t - interval '49 hours', 150, 110);
  perform pg_temp._cr(v_t - interval '25 hours', 150, 120);
  perform pg_temp._cr(v_t - interval '1 hour', 150, 130);
  perform pg_temp._ok('06', pg_temp._sev(v_t, 'openrouter_saldo') = 'warn', 'saldo para exatamente 2 dias: 🟡');
  -- 07: 23 h de leitura: só o piso (saldo 10) → nada
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '24 hours', 160, 100);
  perform pg_temp._cr(v_t - interval '1 hour', 160, 150);
  perform pg_temp._ok('07', pg_temp._sev(v_t, 'openrouter_saldo') is null, '23 h de leitura: só o piso vale');
  -- 08-09: leitura só, saldo 4,99 → 🔴 pelo piso
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '1 hour', 10, 5.01);
  perform pg_temp._ok('08', pg_temp._sev(v_t, 'openrouter_saldo') = 'error', 'saldo 4,99 abaixo do piso: 🔴');
  v_det := pg_temp._det(v_t, 'openrouter_saldo');
  perform pg_temp._ok('09', v_det like '%Ainda não há 24 h de leituras%' and v_det like '%US$ 4,99%', 'texto do piso sem ritmo');
  -- 10: saldo exatamente 5 → nada
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '1 hour', 10, 5);
  perform pg_temp._ok('10', pg_temp._sev(v_t, 'openrouter_saldo') is null, 'saldo exatamente no piso: nada');
  -- 11: recarga no meio: 27 em 3 dias = 9/dia; saldo 42 → 🟡
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '73 hours', 100, 81);
  perform pg_temp._cr(v_t - interval '49 hours', 100, 90);
  perform pg_temp._cr(v_t - interval '25 hours', 100, 99);
  perform pg_temp._cr(v_t - interval '1 hour', 150, 108);
  v_det := pg_temp._det(v_t, 'openrouter_saldo');
  perform pg_temp._ok('11', v_det like 'warn || %' and v_det like '%US$ 9,00 por dia%' and v_det like '%US$ 42,00%',
                      'recarga não vira gasto negativo: 9/dia, saldo 42 → 🟡');
  -- 12: descida conta 0: 10 + 0 + 50 = 20/dia, saldo 35 → 1,75 dia → 🔴 (com a descida descontando, 2,1 → 🟡)
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '73 hours', 185, 100);
  perform pg_temp._cr(v_t - interval '49 hours', 185, 110);
  perform pg_temp._cr(v_t - interval '25 hours', 185, 100);
  perform pg_temp._cr(v_t - interval '1 hour', 185, 150);
  perform pg_temp._ok('12', pg_temp._sev(v_t, 'openrouter_saldo') = 'error', 'descida de total_usage conta 0');
  -- 13: leitura de 10 dias antes fora da janela (com ela: 101/dia → 🔴; sem: 3,3/dia, saldo 20 → 🟡)
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '10 days', 1030, 0);
  perform pg_temp._cr(v_t - interval '73 hours', 1030, 1000);
  perform pg_temp._cr(v_t - interval '49 hours', 1030, 1003);
  perform pg_temp._cr(v_t - interval '25 hours', 1030, 1006);
  perform pg_temp._cr(v_t - interval '1 hour', 1030, 1010);
  perform pg_temp._ok('13', pg_temp._sev(v_t, 'openrouter_saldo') = 'warn', 'janela de 7 dias até a última leitura');
  -- 14: 24 h exatas medem o ritmo (10/dia, saldo 20 → 2 dias → 🟡; sem o ritmo, saldo 20 ≥ piso → nada)
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '25 hours', 130, 100);
  perform pg_temp._cr(v_t - interval '1 hour', 130, 110);
  perform pg_temp._ok('14', pg_temp._sev(v_t, 'openrouter_saldo') = 'warn', '24 h exatas medem o ritmo');

  -- ===== CONFIGURAÇÃO — cenário k em 2033-01-01 12:00 + 8k dias =====
  -- 15-16: 1a falha sem_credito do gen-li-copy → 🔴 com a edge, o modelo, o HTTP e o que fazer
  v_t := '2033-01-01 12:00+00';
  perform pg_temp._ch(v_t - interval '1 minute', 'gen-li-copy', 'anthropic/claude-sonnet-4.6', 'sem_credito', 402);
  perform pg_temp._ok('15', pg_temp._sev(v_t, 'openrouter_config:sem_credito') = 'error', '1a falha sem crédito: 🔴 na hora');
  v_det := pg_temp._det(v_t, 'openrouter_config:sem_credito');
  perform pg_temp._ok('16', v_det like '%OpenRouter sem crédito%' and v_det like '%gen-li-copy%'
                        and v_det like '%anthropic/claude-sonnet-4.6%' and v_det like '%HTTP 402%'
                        and v_det like '%01/01 às 11:59%' and v_det like '%recarregar a conta em openrouter.ai, em Credits%'
                        and v_det like '%1 chamada(s)%' and v_det like '%Nenhuma mensagem marcada como esperando%'
                        and v_det like '%só fecha quando não houver mais mensagem esperando%',
                      'texto: edge, modelo, HTTP, 1a falha, quantas, quem espera, o que fazer, quando fecha');
  -- 17: ok da mesma edge com OUTRO modelo depois → fecha
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-b', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_t - interval '5 minutes', 'zzt14c-b', 'zzt/modelo-b', 'ok', 200);
  perform pg_temp._ok('17', pg_temp._cfg(v_t) = '', 'ok da mesma edge (outro modelo) depois: fecha');
  -- 18: ok de OUTRA edge → segue aberto
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-c', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_t - interval '5 minutes', 'zzt14c-c2', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('18', pg_temp._cfg(v_t) = 'openrouter_config:sem_credito', 'ok de outra edge não fecha');
  -- 19: falha, ok, falha de novo → a 1a resolvida, a 2a segue (o ok entre as duas não vale para a 2a)
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '30 minutes', 'zzt14c-d', 'zzt/modelo-a', 'limite_da_chave', 403);
  perform pg_temp._ch(v_t - interval '20 minutes', 'zzt14c-d', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-d', 'zzt/modelo-a', 'limite_da_chave', 403);
  perform pg_temp._ok('19', pg_temp._cfg(v_t) = 'openrouter_config:limite_da_chave'
                        and pg_temp._det(v_t, 'openrouter_config:limite_da_chave') like '%1 chamada(s)%',
                      'ok antes da falha não fecha; a falha anterior ao ok não conta');
  -- 20-21: falha de exatamente 24 h sem ninguém esperando não abre; a de 23h59 abre
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '24 hours', 'zzt14c-e1', 'zzt/modelo-a', 'orcamento', 403);
  perform pg_temp._ok('20', pg_temp._cfg(v_t) = '', 'falha de 24 h exatas, ninguém esperando: não abre');
  perform pg_temp._ch(v_t - interval '23 hours 59 minutes', 'zzt14c-e2', 'zzt/modelo-a', 'orcamento', 403);
  perform pg_temp._ok('21', pg_temp._cfg(v_t) = 'openrouter_config:orcamento', 'falha de 23h59: abre');
  -- 22-23: modelo_indisponivel é por modelo
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-f', 'zzt/modelo-a', 'modelo_indisponivel', 404);
  perform pg_temp._ch(v_t - interval '5 minutes', 'zzt14c-f', 'zzt/modelo-b', 'ok', 200);
  v_det := pg_temp._det(v_t, 'openrouter_config:modelo_indisponivel');
  perform pg_temp._ok('22', v_det like 'error || Modelo de IA indisponível%' and v_det like '%zzt/modelo-a%'
                        and v_det like '%trocar o modelo no prompt da campanha%',
                      'modelo indisponível: ok de outro modelo não fecha');
  perform pg_temp._ch(v_t - interval '1 minute', 'zzt14c-f', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('23', pg_temp._cfg(v_t) = '', 'modelo indisponível: ok do mesmo modelo fecha');
  -- 24-27: MI4 — pedido_recusado conta pessoas, abre com 2, 🟢 pelo prompt
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '30 minutes', 'zzt14c-g', 'zzt/modelo-a', 'pedido_recusado', 403, v_r1, 'zzt-p1');
  perform pg_temp._ch(v_t - interval '27 minutes', 'zzt14c-g', 'zzt/modelo-a', 'pedido_recusado', 403, v_r1, 'zzt-p1');
  perform pg_temp._ch(v_t - interval '24 minutes', 'zzt14c-g', 'zzt/modelo-a', 'pedido_recusado', 403, v_r1, 'zzt-p1');
  perform pg_temp._ok('24', pg_temp._cfg(v_t) = '', 'MI4: 1 pessoa (3 recusas) não abre');
  perform pg_temp._ch(v_t - interval '20 minutes', 'zzt14c-g', 'zzt/modelo-a', 'pedido_recusado', 403, v_r2, 'zzt-p1');
  v_det := pg_temp._det(v_t, 'openrouter_config:pedido_recusado');
  perform pg_temp._ok('25', v_det like 'warn || OpenRouter recusando o pedido de várias pessoas%' and v_det like '%2 pessoa(s)%'
                        and v_det like '%prompt zzt-p1%' and v_det like '%recusou o conteúdo do pedido%'
                        and v_det like '%o mais provável é o próprio prompt da campanha%'
                        and v_det not like '%sair da campanha%' and v_det not like '%chamada(s)%',
                      'MI4: 2 pessoas abre 🟡, conta pessoas, fala de recusa de conteúdo e do prompt, sem tirar a pessoa');
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-g', 'zzt/modelo-a', 'ok', 200, gen_random_uuid(), 'zzt-p2');
  perform pg_temp._ok('26', pg_temp._cfg(v_t) = 'openrouter_config:pedido_recusado', 'MI4: ok de outro prompt não fecha');
  perform pg_temp._ch(v_t - interval '5 minutes', 'zzt14c-g', 'zzt/modelo-a', 'ok', 200, gen_random_uuid(), 'zzt-p1');
  perform pg_temp._ok('27', pg_temp._cfg(v_t) = '', 'MI4: ok do mesmo prompt (outra pessoa) fecha');
  -- 28: K13.5 — passageira não abre
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-h', 'zzt/modelo-a', 'provedor_fora', 502);
  perform pg_temp._ch(v_t - interval '9 minutes', 'zzt14c-h', 'zzt/modelo-a', 'limite_de_requisicoes', 429);
  perform pg_temp._ch(v_t - interval '8 minutes', 'zzt14c-h', 'zzt/modelo-a', 'orcamento_em_voo', 402);
  perform pg_temp._ok('28', pg_temp._cfg(v_t) = '', 'K13.5: 502/429/402 passageiro não abrem aviso');
  -- 29: duas edges sem crédito, uma voltou
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-i1', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_t - interval '9 minutes', 'zzt14c-i2', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_t - interval '5 minutes', 'zzt14c-i1', 'zzt/modelo-a', 'ok', 200);
  v_det := pg_temp._det(v_t, 'openrouter_config:sem_credito');
  perform pg_temp._ok('29', v_det like '%zzt14c-i2%' and v_det not like '%zzt14c-i1%' and v_det like '%1 chamada(s)%',
                      'duas edges, uma voltou: o aviso segue só com a outra');
  -- 30: falha depois de p_agora não conta
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t + interval '1 minute', 'zzt14c-j', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ok('30', pg_temp._cfg(v_t) = '', 'falha posterior ao instante avaliado não conta');
  -- 31-32: secret_ausente e chave_recusada juntas
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-k', 'zzt/modelo-a', 'secret_ausente', null);
  perform pg_temp._ch(v_t - interval '9 minutes', 'zzt14c-k2', 'zzt/modelo-a', 'chave_recusada', 401);
  v_det := pg_temp._det(v_t, 'openrouter_config:secret_ausente');
  perform pg_temp._ok('31', v_det like '%Chave do OpenRouter ausente%' and v_det like '%OPENROUTER_API_KEY%'
                        and v_det like '%HTTP sem resposta%', 'chave ausente: título, onde cadastrar, sem HTTP');
  perform pg_temp._ok('32', pg_temp._cfg(v_t) = 'openrouter_config:chave_recusada,openrouter_config:secret_ausente'
                        and pg_temp._det(v_t, 'openrouter_config:chave_recusada') like '%trocar o valor de OPENROUTER_API_KEY%',
                      'uma chave por código');
  -- 33-34: apoio
  perform pg_temp._ok('33', public.ob_openrouter_codigo_do_motivo('gen_copy: openrouter sem_credito (402)') = 'sem_credito'
                        and public.ob_openrouter_codigo_do_motivo('gen_copy: adiado, openrouter chave_recusada (freio de 15 min)') = 'chave_recusada'
                        and public.ob_openrouter_codigo_do_motivo('LLM sem campo util') is null,
                      'código lido do motivo que as edges gravam');
  perform pg_temp._ok('34', public.ob_openrouter_alvo_prova('sem_credito', 'e', 'm', 'p') = 'e'
                        and public.ob_openrouter_alvo_prova('modelo_indisponivel', 'e', 'm', 'p') = 'e · m'
                        and public.ob_openrouter_alvo_prova('pedido_recusado', 'e', 'm', 'p') = 'e · p',
                      'alvo da prova: edge; edge + modelo; edge + prompt');

  -- ===== M2: FIM DE SEMANA — falha na sexta 03/06/2033 18:00, sem chamada até segunda =====
  v_def_esp := pg_get_functiondef('public.ob_openrouter_esperando()'::regprocedure);
  select md5(p.prosrc) into v_md5_esp from pg_proc p where p.oid = 'public.ob_openrouter_esperando()'::regprocedure;
  create or replace function public.ob_openrouter_esperando()
   returns table(codigo text, linkedin integer, email integer)
   language sql stable security definer set search_path to 'public'
  as $s$ select 'sem_credito'::text, 3, 1 $s$;
  perform pg_temp._ch('2033-06-03 18:00+00', 'zzt14c-w', 'zzt/modelo-a', 'sem_credito', 402);
  v_det := pg_temp._det('2033-06-04 19:00+00', 'openrouter_config:sem_credito');
  perform pg_temp._ok('35', v_det like 'error || %' and v_det like '%A última tentativa foi em 03/06 às 18:00%'
                        and v_det like '%Esperando por isso agora: 3 mensagem(ns) de LinkedIn e 1 e-mail(s).%',
                      'M2: sábado, 25 h depois, com gente esperando: segue 🔴 e diz por quê');
  perform pg_temp._ok('36', pg_temp._cfg('2033-06-05 20:00+00') = 'openrouter_config:sem_credito', 'M2: domingo: segue aberto');
  create or replace function public.ob_openrouter_esperando()
   returns table(codigo text, linkedin integer, email integer)
   language sql stable security definer set search_path to 'public'
  as $s$ select 'chave_recusada'::text, 2, 0 $s$;
  perform pg_temp._ok('37', pg_temp._cfg('2033-06-05 20:00+00') = '', 'M2: sem ninguém esperando com o código e sem falha recente: fecha');
  create or replace function public.ob_openrouter_esperando()
   returns table(codigo text, linkedin integer, email integer)
   language sql stable security definer set search_path to 'public'
  as $s$ select 'sem_credito'::text, 3, 1 $s$;
  perform pg_temp._ch('2033-06-06 09:00+00', 'zzt14c-w', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('38', pg_temp._cfg('2033-06-06 09:15+00') = '', 'M2: ok na segunda: a chave some mesmo com gente esperando');
  perform pg_temp._ok('39', pg_temp._mot('openrouter_config:sem_credito', '2033-06-03 18:15+00') like 'resolvido | O OpenRouter voltou%',
                      'M2: aberto na sexta, ok na segunda: 🟢');
  execute v_def_esp;
  perform pg_temp._ok('40', (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_esperando()'::regprocedure)
                            = v_md5_esp
                        and not exists (select 1 from public.ob_openrouter_esperando() e where public.ob_ia_natureza(e.codigo) is null),
                      'esperando de volta ao corpo real; no estado real só devolve códigos conhecidos');

  -- ===== SONDA — cenário k em 2034-01-01 12:00 + k dias =====
  v_t := '2034-01-01 12:00+00';
  perform pg_temp._cr(v_t - interval '26 minutes', 100, 50);
  perform pg_temp._sd(v_t - interval '26 minutes', 'key', 'ok', 200);
  perform pg_temp._ok('41', pg_temp._sev(v_t, 'openrouter_sonda_parada') is null, 'sonda em dia: nada');
  v_t := v_t + interval '1 day';
  perform pg_temp._cr(v_t - interval '3 hours', 100, 50);
  perform pg_temp._sd(v_t - interval '3 hours', 'key', 'ok', 200);
  v_det := pg_temp._det(v_t, 'openrouter_sonda_parada');
  perform pg_temp._ok('42', v_det like 'warn || Sonda de saldo do OpenRouter parada%' and v_det like '%está sem leitura boa há mais de 3 h%'
                        and v_det like '%ob_ia_saldo%' and v_det like '%LI_PUSH_SECRET%' and v_det like '%ob-ia-saldo%',
                      '3 h sem leitura boa: 🟡, com o que conferir');
  perform pg_temp._ok('43', pg_temp._sev(v_t - interval '1 second', 'openrouter_sonda_parada') is null, '2h59m59s: nada');
  v_t := v_t + interval '1 day';
  perform pg_temp._cr(v_t - interval '4 hours', 100, 50);
  perform pg_temp._sd(v_t - interval '3 hours 20 minutes', 'credits', 'sem_permissao', 403);
  perform pg_temp._sd(v_t - interval '3 hours 20 minutes', 'key', 'ok', 200);
  perform pg_temp._sd(v_t - interval '80 minutes', 'credits', 'sem_permissao', 403);
  perform pg_temp._sd(v_t - interval '80 minutes', 'key', 'ok', 200);
  perform pg_temp._sd(v_t - interval '20 minutes', 'credits', 'sem_permissao', 403);
  perform pg_temp._sd(v_t - interval '20 minutes', 'key', 'ok', 200);
  v_det := pg_temp._det(v_t, 'openrouter_sonda_parada');
  perform pg_temp._ok('44', v_det like '%não lê o saldo da conta há mais de 3 h%', 'saldo sem leitura há 4 h com a key ok: 🟡');
  perform pg_temp._ok('45', v_det like '%sem_permissao (HTTP 403)%' and v_det like '%OPENROUTER_MANAGEMENT_KEY%',
                      '403 no saldo: código no texto e a chave de gestão');
  v_t := v_t + interval '1 day';
  perform pg_temp._cr(v_t - interval '1 hour', 100, 50);
  perform pg_temp._sd(v_t - interval '1 hour', 'key', 'ok', 200);
  perform pg_temp._sd(v_t - interval '40 minutes', 'credits', 'chave_recusada', 401);
  perform pg_temp._sd(v_t - interval '40 minutes', 'key', 'chave_recusada', 401);
  perform pg_temp._sd(v_t - interval '10 minutes', 'credits', 'chave_recusada', 401);
  perform pg_temp._sd(v_t - interval '10 minutes', 'key', 'chave_recusada', 401);
  v_det := pg_temp._det(v_t, 'openrouter_sonda_parada');
  perform pg_temp._ok('46', v_det like '%As 3 últimas leituras%deram erro%', '3 últimas leituras com erro: 🟡');
  perform pg_temp._ok('47', v_det like '%chave_recusada (HTTP 401)%' and v_det like '%trocar OPENROUTER_API_KEY%', '401: trocar a chave');
  v_t := v_t + interval '1 day';
  perform pg_temp._cr(v_t - interval '1 hour', 100, 50);
  perform pg_temp._sd(v_t - interval '1 hour', 'key', 'ok', 200);
  perform pg_temp._sd(v_t - interval '10 minutes', 'credits', 'provedor_fora', 502);
  perform pg_temp._sd(v_t - interval '10 minutes', 'key', 'provedor_fora', 502);
  perform pg_temp._ok('48', pg_temp._sev(v_t, 'openrouter_sonda_parada') is null, 'uma rodada com erro só: nada');
  perform pg_temp._ok('49', pg_temp._det('2020-01-01 00:00+00', 'openrouter_sonda_parada') like '%nunca gravou%', 'nunca gravou');
  alter table public.ob_ia_saldo rename to ob_ia_saldo_zzt14d;
  v_det := (select string_agg(a.alert_key || ' ' || a.severity || ' ' || a.detail, ' ## ' order by a.alert_key)
              from public.ob_openrouter_alerts('2033-01-01 12:00+00') a);
  alter table public.ob_ia_saldo_zzt14d rename to ob_ia_saldo;
  perform pg_temp._ok('50', v_det like 'openrouter_checagem_falhou warn ob_openrouter_alerts: saldo: 42P01%sonda: 42P01%'
                        and v_det like '%## openrouter_config:sem_credito error%',
                      'seção com erro vira openrouter_checagem_falhou; a de configuração segue');

  -- ===== MOTIVO — cenário k em 2040-01-01 12:00 + 10k dias, inserido em ordem =====
  v_o := '2040-01-01 12:00+00';
  perform pg_temp._cr(v_o - interval '1 hour', 100, 98);
  perform pg_temp._cr(v_o + interval '1 hour', 150, 99);
  perform pg_temp._ok('51', pg_temp._mot('openrouter_saldo', v_o) like 'resolvido | Houve recarga%US$ 51,00%', 'saldo: recarga → 🟢');
  v_o := v_o + interval '10 days';
  perform pg_temp._cr(v_o - interval '1 hour', 100, 90);
  perform pg_temp._cr(v_o + interval '1 hour', 100, 91);
  perform pg_temp._ok('52', pg_temp._mot('openrouter_saldo', v_o) like 'encerrado | Encerrado sem recarga%US$ 9,00%', 'saldo: sem recarga → ⚪');
  v_o := v_o + interval '10 days';
  perform pg_temp._cr(v_o - interval '1 hour', 100, 90);
  perform pg_temp._ok('53', pg_temp._mot('openrouter_saldo', v_o) like 'encerrado | %não leu o saldo%', 'saldo: sem leitura → ⚪');
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m4', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m4', 'zzt/modelo-b', 'ok', 200);
  perform pg_temp._ok('54', pg_temp._mot('openrouter_config:sem_credito', v_o) like 'resolvido | O OpenRouter voltou%', 'config: ok depois → 🟢');
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '2 hours', 'zzt14c-m5a', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o - interval '1 hour', 'zzt14c-m5a', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m5b', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m5b', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('55', pg_temp._mot('openrouter_config:sem_credito', v_o) like 'resolvido | %', 'config: falha resolvida antes da abertura fica fora');
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m6a', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o - interval '4 minutes', 'zzt14c-m6b', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m6a', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('56', pg_temp._mot('openrouter_config:sem_credito', v_o) like 'encerrado | Encerrado sem prova completa: 1 de 2%', 'config: 1 de 2 → ⚪');
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m7', 'zzt/modelo-a', 'chave_recusada', 401);
  perform pg_temp._ok('57', pg_temp._mot('openrouter_config:chave_recusada', v_o)
                            like 'encerrado | Encerrado sem prova de solução: nenhuma chamada deu certo depois do aviso, e não há mais mensagem esperando%',
                      'config: nenhuma chamada deu certo → ⚪ dizendo que ninguém mais espera');
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m8', 'zzt/modelo-a', 'modelo_indisponivel', 404);
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m8', 'zzt/modelo-b', 'ok', 200);
  perform pg_temp._ok('58', pg_temp._mot('openrouter_config:modelo_indisponivel', v_o) like 'encerrado | %', 'modelo: ok de outro → ⚪');
  perform pg_temp._ch(v_o + interval '6 minutes', 'zzt14c-m8', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('59', pg_temp._mot('openrouter_config:modelo_indisponivel', v_o) like 'resolvido | O modelo voltou%', 'modelo: ok do mesmo → 🟢');
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '6 minutes', 'zzt14c-m9', 'zzt/modelo-a', 'pedido_recusado', 403, v_r1, 'zzt-p1');
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m9', 'zzt/modelo-a', 'pedido_recusado', 403, v_r2, 'zzt-p1');
  perform pg_temp._ch(v_o + interval '4 minutes', 'zzt14c-m9', 'zzt/modelo-a', 'ok', 200, gen_random_uuid(), 'zzt-p2');
  perform pg_temp._ok('60', pg_temp._mot('openrouter_config:pedido_recusado', v_o) like 'encerrado | Encerrado sem prova de solução: as recusas caíram%',
                      'MI4: ok de outro prompt → ⚪');
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m9', 'zzt/modelo-a', 'ok', 200, gen_random_uuid(), 'zzt-p1');
  perform pg_temp._ok('61', pg_temp._mot('openrouter_config:pedido_recusado', v_o) like 'resolvido | Uma chamada do mesmo prompt deu certo%',
                      'MI4: ok do mesmo prompt (outra pessoa) → 🟢 alcançável');
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m10', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m10', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ch(v_o + interval '10 minutes', 'zzt14c-m10', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ok('62', pg_temp._mot('openrouter_config:sem_credito', v_o) like 'encerrado | %', 'config: falha depois do ok → ⚪');
  v_o := v_o + interval '10 days';
  perform pg_temp._cr(v_o + interval '1 hour', 100, 50);
  perform pg_temp._ok('63', pg_temp._mot('openrouter_sonda_parada', v_o) like 'resolvido | A sonda voltou a ler o saldo%', 'sonda: 🟢');
  v_o := v_o + interval '10 days';
  perform pg_temp._sd(v_o + interval '1 hour', 'key', 'ok', 200);
  perform pg_temp._sd(v_o + interval '1 hour', 'credits', 'sem_permissao', 403);
  perform pg_temp._ok('64', pg_temp._mot('openrouter_sonda_parada', v_o) like 'encerrado | %só com o limite da chave%', 'sonda: só a key → ⚪');
  v_o := v_o + interval '10 days';
  perform pg_temp._ok('65', pg_temp._mot('openrouter_sonda_parada', v_o) like 'encerrado | Encerrado sem prova%', 'sonda: nada → ⚪');

  -- ===== DETECTOR, MOTIVO E MOTOR =====
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure;
  perform pg_temp._ok('66', md5(v_src) = 'b6a79aace867cd33bf609561284f8f02'
                        and (select md5(p.prosrc) from pg_proc p
                              where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure)
                            = 'e502bb7d8ce6b633f9ad4817886b3f8a',
                      'detector igual ao da 14c; motivo novo');
  perform pg_temp._ok('67', md5(replace(v_src, c_novo, c_ancora)) = '95932fce92c9a1451dd9ed998cc3263b'
                        and cardinality(string_to_array(v_src, E'\n  union all\n')) = 18,
                      'detector: tirar a peça 20 devolve 95932fce; 18 peças');
  perform pg_temp._ok('68', (select format('%s %s %s %s', p.provolatile, p.prosecdef, p.proconfig, p.proacl)
                               from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure)
                            = 'v t {search_path=public} {postgres=X/postgres,service_role=X/postgres}'
                        and (select format('%s %s %s %s', p.provolatile, p.prosecdef, p.proconfig, p.proacl)
                               from pg_proc p where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure)
                            = 's t {search_path=public} {postgres=X/postgres,service_role=X/postgres}',
                      'detector e motivo: atributos e grants de antes');
  perform pg_temp._ch(now() - interval '1 minute', 'zzt14c-int', 'zzt/modelo-int', 'sem_credito', 402);
  perform pg_temp._ok('69', exists (select 1 from public.ob_engine_alerts() a
                                     where a.alert_key = 'openrouter_config:sem_credito' and a.severity = 'error'
                                       and a.notify and a.detail like '%zzt14c-int%'),
                      'detector de verdade (now()): falha de agora abre 🔴');
  perform pg_temp._ok('70', (select bool_and(not has_function_privilege(r, f, 'execute'))
                               from unnest(array['anon', 'authenticated']) r,
                                    unnest(array['public.ob_openrouter_alerts(timestamptz)', 'public.ob_openrouter_saldo_limites()',
                                                 'public.ob_openrouter_config_limites()', 'public.ob_openrouter_esperando()',
                                                 'public.ob_openrouter_alvo_prova(text,text,text,text)']) f)
                        and has_function_privilege('service_role', 'public.ob_openrouter_alerts(timestamptz)', 'execute')
                        and not has_function_privilege('service_role', 'public.ob_openrouter_saldo_limites_14c()', 'execute')
                        and not has_function_privilege('service_role', 'public.ob_openrouter_config_limites_14c()', 'execute'),
                      'funções novas: nada para anon/authenticated; as *_14c aposentadas');
  perform pg_temp._ok('71', (select md5(p.prosrc) from pg_proc p
                              where p.oid = 'public.ob_tick(boolean, integer, boolean, text[])'::regprocedure)
                            = '066a986c4aecb2dc61daae7a534b951c'
                        and (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_alert_digest(integer)'::regprocedure)
                            = 'd4773d05d7f3ffcc0d825d4a0d4c3247',
                      'ob_tick e ob_alert_digest intocados');
  perform pg_temp._ok('72', (select (l.dias_amarelo, l.dias_vermelho, l.piso_usd, l.horas_minimas, l.dias_janela, l.dias_minimos_vermelho)
                                    = (7::numeric, 2::numeric, 5::numeric, 24, 7, 3::numeric)
                               from public.ob_openrouter_saldo_limites() l)
                        and (select (l.horas_janela, l.dias_espera, l.pessoas_minimas_recusa) = (24, 7, 2)
                               from public.ob_openrouter_config_limites() l),
                      'limites: 7/2/US$ 5/24 h/7 dias/3 dias; 24 h/7 dias/2 pessoas');
  perform pg_temp._ok('73', (select pg_get_indexdef(i.indexrelid) from pg_index i
                              where i.indexrelid = 'public.ob_ia_chamadas_ok_edge_ts_idx'::regclass)
                            = 'CREATE INDEX ob_ia_chamadas_ok_edge_ts_idx ON public.ob_ia_chamadas USING btree (edge, ts) WHERE (codigo = ''ok''::text)',
                      'M1: índice parcial (edge, ts) dos ok');

  perform pg_temp._ok('74', (select count(*) from _t14d where n <> '74') = c_esperado - 1, 'contagem de asserções');

  select count(*), coalesce(array_agg(n || ' ' || msg order by n) filter (where not ok), '{}')
    into v_total, v_falhas from _t14d;
  raise warning 'PLACAR alertas_14d: %/% ok (esperado %)', v_total - cardinality(v_falhas), v_total, c_esperado;
  raise exception 'PLACAR alertas_14d: %/% ok (esperado %)%', v_total - cardinality(v_falhas), v_total, c_esperado,
    case when cardinality(v_falhas) > 0 then E' · FALHAS:\n' || array_to_string(v_falhas, E'\n') else '' end;
end;
$suite$;
