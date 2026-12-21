-- =============================================================================
-- HISTÓRICA desde a 14d (21/12/2026): sucessoras alertas_14d_openrouter_ajustes.test.sql (saldo e sonda) e
-- alertas_14e_openrouter_edges.test.sql (configuração e motivo, a vigente). Depois da 14d e da 14e esta suíte cai
-- POR CONSTRUÇÃO em 10 asserções: 03 e 11 (MI3: 🔴 pelo ritmo só com 3 dias de leitura), 18 (M2: falha pendente por
-- 7 dias), 21, 22 e 50 (MI4: pedido_recusado a partir de 2 pessoas, prova pelo prompt), 16, 25 e 46 (D1: falha da
-- conta fecha com ok de qualquer edge) e 55 (md5 do motivo). Rodada do arquivo uma vez, em 21/12/2026
-- 21:39:13–21:39:15 UTC, com o texto de antes deste aviso (md5 f330a8248fcabcabb8240acf880b69e7, 32.576 bytes):
-- PLACAR alertas_14c: 52/62, falhas exatamente as 10 acima (query_logs). Não rodar como prova de estado atual.
-- =============================================================================
-- alertas_14c_openrouter_alertas · SUÍTE (tarefa 13.0 de prd-alertas-acionaveis, 13.6: avisos do OpenRouter)
--
-- Um `do $suite$` só, que termina SEMPRE em raise exception 'PLACAR …' → a transação volta inteira, zero resíduo (o
-- cron 38 nunca vê as fixtures). Sem a palavra de apagar linha (o execute_sql do MCP recusa). Antes de publicar, roda
-- depois do texto da migração na MESMA transação; depois, sozinha.
-- Fixtures só em ob_ia_chamadas e ob_ia_saldo, no futuro (2032-2040), cada cenário na sua faixa de tempo:
--   saldo 2032 (10 em 10 dias), configuração 2033 (2 em 2 dias), sonda 2034, motivo 2040+ (inseridas em ordem: o
--   motivo olha "depois da abertura" sem teto). Edges 'zzt14c-…' (nenhuma edge real tem esse nome), salvo onde o texto
--   da edge real é o que se testa (gen-li-copy, só no futuro). A 58 é a única no presente (now() - 1 min).
-- A 40 troca o nome de ob_ia_saldo dentro da transação (para provar que a checagem não derruba o detector) e segura a
-- tabela até o fim da suíte: não rodar no minuto 34 (a sonda grava nele) nem de :00/:15/:30/:45 até +3 min (o reconcile
-- do cron 38 lê a tabela pelo detector, e o pg_net dispara a edge até ~2 min depois do minuto).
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
  c_esperado constant int := 62;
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
  create temp table _t14c (n text, ok boolean, msg text) on commit drop;
  create or replace function pg_temp._ok(p_n text, p_ok boolean, p_msg text) returns void language sql as
    $f$ insert into _t14c values (p_n, coalesce(p_ok, false), p_msg) $f$;
  create or replace function pg_temp._ch(p_ts timestamptz, p_edge text, p_modelo text, p_codigo text, p_http int,
                                         p_ref uuid default null) returns void language sql as
    $f$ insert into public.ob_ia_chamadas (ts, edge, modelo, http, codigo, natureza, ref_id)
        values (p_ts, p_edge, p_modelo, p_http, p_codigo, public.ob_ia_natureza(p_codigo), p_ref) $f$;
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

  -- ===== SALDO (K13.1) — cenário k em 2032-01-01 12:00 + 10k dias; leituras às T-49h, T-25h e T-1h =====
  -- 01-02: 2 dias de leitura, US$ 10/dia, saldo 30 → 3 dias → 🟡; uma leitura de erro depois é ignorada
  v_t := '2032-01-01 12:00+00';
  perform pg_temp._cr(v_t - interval '49 hours', 150, 100);
  perform pg_temp._cr(v_t - interval '25 hours', 150, 110);
  perform pg_temp._cr(v_t - interval '1 hour', 150, 120);
  perform pg_temp._sd(v_t - interval '30 minutes', 'credits', 'sem_permissao', 403);
  perform pg_temp._ok('01', pg_temp._sev(v_t, 'openrouter_saldo') = 'warn', 'saldo para 3 dias: 🟡 (leitura de erro depois ignorada)');
  v_det := pg_temp._det(v_t, 'openrouter_saldo');
  perform pg_temp._ok('02', v_det like '%US$ 30,00%' and v_det like '%US$ 10,00 por dia%' and v_det like '%cerca de 3,0 dia(s)%'
                        and v_det like '%openrouter.ai%Credits%' and v_det like '%organização%' and v_det like '%01/01 às 11:00%',
                      'texto do saldo: saldo, gasto/dia da conta inteira, dias, o que fazer, instante da leitura');
  -- 03: saldo 15 → 1,5 dia → 🔴
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '49 hours', 135, 100);
  perform pg_temp._cr(v_t - interval '25 hours', 135, 110);
  perform pg_temp._cr(v_t - interval '1 hour', 135, 120);
  perform pg_temp._ok('03', pg_temp._sev(v_t, 'openrouter_saldo') = 'error', 'saldo para 1,5 dia: 🔴');
  -- 04: exatamente 7 dias → nada
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '49 hours', 190, 100);
  perform pg_temp._cr(v_t - interval '25 hours', 190, 110);
  perform pg_temp._cr(v_t - interval '1 hour', 190, 120);
  perform pg_temp._ok('04', pg_temp._sev(v_t, 'openrouter_saldo') is null, 'saldo para exatamente 7 dias: nada');
  -- 05: exatamente 2 dias → 🟡 (não 🔴)
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '49 hours', 140, 100);
  perform pg_temp._cr(v_t - interval '25 hours', 140, 110);
  perform pg_temp._cr(v_t - interval '1 hour', 140, 120);
  perform pg_temp._ok('05', pg_temp._sev(v_t, 'openrouter_saldo') = 'warn', 'saldo para exatamente 2 dias: 🟡');
  -- 06: 23 h de leitura (menos de 24 h): o ritmo não vale, saldo 10 ≥ piso → nada
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '24 hours', 160, 100);
  perform pg_temp._cr(v_t - interval '1 hour', 160, 150);
  perform pg_temp._ok('06', pg_temp._sev(v_t, 'openrouter_saldo') is null, '23 h de leitura: só o piso vale (saldo 10, nada)');
  -- 07-08: uma leitura só, saldo 4,99 → 🔴 pelo piso, texto diz que ainda não há 24 h
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '1 hour', 10, 5.01);
  perform pg_temp._ok('07', pg_temp._sev(v_t, 'openrouter_saldo') = 'error', 'saldo 4,99 abaixo do piso: 🔴');
  v_det := pg_temp._det(v_t, 'openrouter_saldo');
  perform pg_temp._ok('08', v_det like '%Ainda não há 24 h de leituras%' and v_det like '%US$ 4,99%',
                      'texto do piso sem ritmo medido');
  -- 09: saldo exatamente 5 → nada
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '1 hour', 10, 5);
  perform pg_temp._ok('09', pg_temp._sev(v_t, 'openrouter_saldo') is null, 'saldo exatamente no piso: nada');
  -- 10: recarga no meio: gasto pelas subidas de total_usage (9 + 9 em 2 dias = 9/dia), não pela variação do saldo
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '49 hours', 100, 90);
  perform pg_temp._cr(v_t - interval '25 hours', 100, 99);
  perform pg_temp._cr(v_t - interval '1 hour', 150, 108);
  v_det := pg_temp._det(v_t, 'openrouter_saldo');
  perform pg_temp._ok('10', v_det like 'warn || %' and v_det like '%US$ 9,00 por dia%' and v_det like '%US$ 42,00%',
                      'recarga não vira gasto negativo nem esconde o gasto: 9/dia, saldo 42 → 🟡');
  -- 11: total_usage que desce conta 0 (0 + 40 em 2 dias = 20/dia; saldo 30 → 1,5 dia → 🔴)
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '49 hours', 160, 100);
  perform pg_temp._cr(v_t - interval '25 hours', 160, 90);
  perform pg_temp._cr(v_t - interval '1 hour', 160, 130);
  perform pg_temp._ok('11', pg_temp._sev(v_t, 'openrouter_saldo') = 'error', 'descida de total_usage conta 0, não desconta');
  -- 12: leitura de 10 dias antes fica fora da janela de 7 dias (com ela: 101/dia → 🔴; sem: 10/dia, saldo 40 → 🟡)
  v_t := v_t + interval '10 days';
  perform pg_temp._cr(v_t - interval '10 days', 1050, 0);
  perform pg_temp._cr(v_t - interval '25 hours', 1050, 1000);
  perform pg_temp._cr(v_t - interval '1 hour', 1050, 1010);
  perform pg_temp._ok('12', pg_temp._sev(v_t, 'openrouter_saldo') = 'warn', 'janela de 7 dias até a última leitura; 24 h exatas medem');

  -- ===== CONFIGURAÇÃO — cenário k em 2033-01-01 12:00 + 2k dias =====
  -- 13-14: 1a falha sem_credito do gen-li-copy → 🔴 com a edge, o modelo, o HTTP e o que fazer
  v_t := '2033-01-01 12:00+00';
  perform pg_temp._ch(v_t - interval '1 minute', 'gen-li-copy', 'anthropic/claude-sonnet-4.6', 'sem_credito', 402);
  perform pg_temp._ok('13', pg_temp._sev(v_t, 'openrouter_config:sem_credito') = 'error', '1a falha sem crédito: 🔴 na hora');
  v_det := pg_temp._det(v_t, 'openrouter_config:sem_credito');
  perform pg_temp._ok('14', v_det like '%OpenRouter sem crédito%' and v_det like '%gen-li-copy%'
                        and v_det like '%anthropic/claude-sonnet-4.6%' and v_det like '%HTTP 402%'
                        and v_det like '%01/01 às 11:59%' and v_det like '%recarregar a conta em openrouter.ai, em Credits%'
                        and v_det like '%1 chamada(s)%' and v_det like '%esperando%',
                      'texto: edge, modelo, HTTP, primeira falha, quantas, quem espera, o que fazer');
  -- 15: ok da mesma edge com OUTRO modelo depois → falha da conta resolvida
  v_t := v_t + interval '2 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-b', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_t - interval '5 minutes', 'zzt14c-b', 'zzt/modelo-b', 'ok', 200);
  perform pg_temp._ok('15', pg_temp._cfg(v_t) = '', 'ok da mesma edge (outro modelo) depois: fecha a falha da conta');
  -- 16: ok de OUTRA edge depois → segue aberto
  v_t := v_t + interval '2 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-c', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_t - interval '5 minutes', 'zzt14c-c2', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('16', pg_temp._cfg(v_t) = 'openrouter_config:sem_credito', 'ok de outra edge não fecha');
  -- 17: ok ANTES da falha → segue aberto
  v_t := v_t + interval '2 days';
  perform pg_temp._ch(v_t - interval '20 minutes', 'zzt14c-d', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-d', 'zzt/modelo-a', 'limite_da_chave', 403);
  perform pg_temp._ok('17', pg_temp._cfg(v_t) = 'openrouter_config:limite_da_chave', 'ok antes da falha não fecha');
  -- 18: janela de 24 h: a falha de exatamente 24 h fica fora, a de 23h59 dentro
  v_t := v_t + interval '2 days';
  perform pg_temp._ch(v_t - interval '24 hours', 'zzt14c-e1', 'zzt/modelo-a', 'orcamento', 403);
  perform pg_temp._ch(v_t - interval '23 hours 59 minutes', 'zzt14c-e2', 'zzt/modelo-a', 'orcamento', 403);
  v_det := pg_temp._det(v_t, 'openrouter_config:orcamento');
  perform pg_temp._ok('18', v_det like '%zzt14c-e2%' and v_det not like '%zzt14c-e1%' and v_det like '%1 chamada(s)%',
                      'janela de 24 h: exatamente 24 h fora, 23h59 dentro');
  -- 19-20: modelo_indisponivel é por modelo
  v_t := v_t + interval '2 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-f', 'zzt/modelo-a', 'modelo_indisponivel', 404);
  perform pg_temp._ch(v_t - interval '5 minutes', 'zzt14c-f', 'zzt/modelo-b', 'ok', 200);
  v_det := pg_temp._det(v_t, 'openrouter_config:modelo_indisponivel');
  perform pg_temp._ok('19', v_det like 'error || Modelo de IA indisponível%' and v_det like '%zzt/modelo-a%'
                        and v_det like '%trocar o modelo no prompt da campanha%',
                      'modelo indisponível: ok de outro modelo não fecha; texto manda trocar o modelo');
  perform pg_temp._ch(v_t - interval '1 minute', 'zzt14c-f', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('20', pg_temp._cfg(v_t) = '', 'modelo indisponível: ok do mesmo modelo fecha');
  -- 21-23: pedido_recusado é 🟡 e por pedido (ref_id)
  v_t := v_t + interval '2 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-g', 'zzt/modelo-a', 'pedido_recusado', 403, v_r1);
  perform pg_temp._ok('21', pg_temp._sev(v_t, 'openrouter_config:pedido_recusado') = 'warn', 'pedido recusado: 🟡');
  perform pg_temp._ch(v_t - interval '5 minutes', 'zzt14c-g', 'zzt/modelo-a', 'ok', 200, v_r2);
  perform pg_temp._ok('22', pg_temp._cfg(v_t) = 'openrouter_config:pedido_recusado', 'pedido recusado: ok de outro pedido não fecha');
  perform pg_temp._ch(v_t - interval '1 minute', 'zzt14c-g', 'zzt/modelo-a', 'ok', 200, v_r1);
  perform pg_temp._ok('23', pg_temp._cfg(v_t) = '', 'pedido recusado: ok do mesmo pedido fecha');
  -- 24: K13.5 — falha passageira não abre aviso
  v_t := v_t + interval '2 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-h', 'zzt/modelo-a', 'provedor_fora', 502);
  perform pg_temp._ch(v_t - interval '9 minutes', 'zzt14c-h', 'zzt/modelo-a', 'limite_de_requisicoes', 429);
  perform pg_temp._ch(v_t - interval '8 minutes', 'zzt14c-h', 'zzt/modelo-a', 'orcamento_em_voo', 402);
  perform pg_temp._ok('24', pg_temp._cfg(v_t) = '', 'K13.5: 502/429/402 passageiro não abrem aviso');
  -- 25: duas edges sem crédito, uma voltou → segue aberto só com a outra
  v_t := v_t + interval '2 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-i1', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_t - interval '9 minutes', 'zzt14c-i2', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_t - interval '5 minutes', 'zzt14c-i1', 'zzt/modelo-a', 'ok', 200);
  v_det := pg_temp._det(v_t, 'openrouter_config:sem_credito');
  perform pg_temp._ok('25', v_det like '%zzt14c-i2%' and v_det not like '%zzt14c-i1%' and v_det like '%1 chamada(s)%',
                      'duas edges, uma voltou: o aviso segue só com a outra');
  -- 26: falha depois de p_agora não conta
  v_t := v_t + interval '2 days';
  perform pg_temp._ch(v_t + interval '1 minute', 'zzt14c-j', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ok('26', pg_temp._cfg(v_t) = '', 'falha posterior ao instante avaliado não conta');
  -- 27-28: secret_ausente e chave_recusada ao mesmo tempo: duas chaves, cada uma com o seu texto
  v_t := v_t + interval '2 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'zzt14c-k', 'zzt/modelo-a', 'secret_ausente', null);
  perform pg_temp._ch(v_t - interval '9 minutes', 'zzt14c-k2', 'zzt/modelo-a', 'chave_recusada', 401);
  v_det := pg_temp._det(v_t, 'openrouter_config:secret_ausente');
  perform pg_temp._ok('27', v_det like '%Chave do OpenRouter ausente%' and v_det like '%OPENROUTER_API_KEY%'
                        and v_det like '%HTTP sem resposta%',
                      'chave ausente: título, onde cadastrar, sem HTTP');
  perform pg_temp._ok('28', pg_temp._cfg(v_t) = 'openrouter_config:chave_recusada,openrouter_config:secret_ausente'
                        and pg_temp._det(v_t, 'openrouter_config:chave_recusada') like '%trocar o valor de OPENROUTER_API_KEY%',
                      'uma chave por código; chave recusada manda trocar o secret');
  -- 29-30: apoio
  perform pg_temp._ok('29', public.ob_openrouter_codigo_do_motivo('gen_copy: openrouter sem_credito (402)') = 'sem_credito'
                        and public.ob_openrouter_codigo_do_motivo('gen_copy: adiado, openrouter chave_recusada (freio de 15 min)') = 'chave_recusada'
                        and public.ob_openrouter_codigo_do_motivo('gen_copy: openrouter resposta_sem_campo (200, cortada no max_tokens)') = 'resposta_sem_campo'
                        and public.ob_openrouter_codigo_do_motivo('LLM sem campo util') is null
                        and public.ob_openrouter_codigo_do_motivo('xgen_copy: openrouter sem_credito (402)') is null,
                      'código lido do motivo que as edges gravam');
  perform pg_temp._ok('30', public.ob_openrouter_alvo('sem_credito', 'e', 'm', v_r1) = 'e'
                        and public.ob_openrouter_alvo('modelo_indisponivel', 'e', 'm', v_r1) = 'e · m'
                        and public.ob_openrouter_alvo('pedido_recusado', 'e', 'm', v_r1) = 'e · ' || v_r1,
                      'alvo: edge; edge + modelo; edge + pedido');

  -- ===== SONDA — cenário k em 2034-01-01 12:00 + k dias =====
  -- 31: leituras boas há 26 min → nada
  v_t := '2034-01-01 12:00+00';
  perform pg_temp._cr(v_t - interval '26 minutes', 100, 50);
  perform pg_temp._sd(v_t - interval '26 minutes', 'key', 'ok', 200);
  perform pg_temp._ok('31', pg_temp._sev(v_t, 'openrouter_sonda_parada') is null, 'sonda em dia: nada');
  -- 32-33: borda das 3 h
  v_t := v_t + interval '1 day';
  perform pg_temp._cr(v_t - interval '3 hours', 100, 50);
  perform pg_temp._sd(v_t - interval '3 hours', 'key', 'ok', 200);
  v_det := pg_temp._det(v_t, 'openrouter_sonda_parada');
  perform pg_temp._ok('32', v_det like 'warn || Sonda de saldo do OpenRouter parada%' and v_det like '%está sem leitura boa há mais de 3 h%'
                        and v_det like '%ob_ia_saldo%' and v_det like '%LI_PUSH_SECRET%' and v_det like '%ob-ia-saldo%',
                      '3 h sem leitura boa: 🟡, com o que conferir');
  perform pg_temp._ok('33', pg_temp._sev(v_t - interval '1 second', 'openrouter_sonda_parada') is null, '2h59m59s: nada');
  -- 34-35: a sonda responde (key ok), mas o saldo não é lido há 4 h (403) → 🟡 com a chave de gestão
  v_t := v_t + interval '1 day';
  perform pg_temp._cr(v_t - interval '4 hours', 100, 50);
  perform pg_temp._sd(v_t - interval '3 hours 20 minutes', 'credits', 'sem_permissao', 403);
  perform pg_temp._sd(v_t - interval '3 hours 20 minutes', 'key', 'ok', 200);
  perform pg_temp._sd(v_t - interval '80 minutes', 'credits', 'sem_permissao', 403);
  perform pg_temp._sd(v_t - interval '80 minutes', 'key', 'ok', 200);
  perform pg_temp._sd(v_t - interval '20 minutes', 'credits', 'sem_permissao', 403);
  perform pg_temp._sd(v_t - interval '20 minutes', 'key', 'ok', 200);
  v_det := pg_temp._det(v_t, 'openrouter_sonda_parada');
  perform pg_temp._ok('34', v_det like '%não lê o saldo da conta há mais de 3 h%', 'saldo sem leitura há 4 h com a key ok: 🟡');
  perform pg_temp._ok('35', v_det like '%sem_permissao (HTTP 403)%' and v_det like '%OPENROUTER_MANAGEMENT_KEY%',
                      '403 no saldo: código no texto e a chave de gestão');
  -- 36-37: as 3 últimas leituras com erro (401), com leitura boa há 1 h
  v_t := v_t + interval '1 day';
  perform pg_temp._cr(v_t - interval '1 hour', 100, 50);
  perform pg_temp._sd(v_t - interval '1 hour', 'key', 'ok', 200);
  perform pg_temp._sd(v_t - interval '40 minutes', 'credits', 'chave_recusada', 401);
  perform pg_temp._sd(v_t - interval '40 minutes', 'key', 'chave_recusada', 401);
  perform pg_temp._sd(v_t - interval '10 minutes', 'credits', 'chave_recusada', 401);
  perform pg_temp._sd(v_t - interval '10 minutes', 'key', 'chave_recusada', 401);
  v_det := pg_temp._det(v_t, 'openrouter_sonda_parada');
  perform pg_temp._ok('36', v_det like '%As 3 últimas leituras%deram erro%', '3 últimas leituras com erro: 🟡 antes das 3 h');
  perform pg_temp._ok('37', v_det like '%chave_recusada (HTTP 401)%' and v_det like '%trocar OPENROUTER_API_KEY%',
                      '401: código no texto e trocar a chave');
  -- 38: 2 erros + 1 leitura boa entre as 3 últimas → nada
  v_t := v_t + interval '1 day';
  perform pg_temp._cr(v_t - interval '1 hour', 100, 50);
  perform pg_temp._sd(v_t - interval '1 hour', 'key', 'ok', 200);
  perform pg_temp._sd(v_t - interval '10 minutes', 'credits', 'provedor_fora', 502);
  perform pg_temp._sd(v_t - interval '10 minutes', 'key', 'provedor_fora', 502);
  perform pg_temp._ok('38', pg_temp._sev(v_t, 'openrouter_sonda_parada') is null, 'uma rodada com erro só: nada');
  -- 39: nenhuma leitura até o instante
  perform pg_temp._ok('39', pg_temp._det('2020-01-01 00:00+00', 'openrouter_sonda_parada') like '%nunca gravou%',
                      'sem nenhuma leitura: 🟡 "nunca gravou"');
  -- 40: a checagem não derruba nada: sem a tabela da sonda, saldo e sonda viram openrouter_checagem_falhou e a
  --     configuração segue
  alter table public.ob_ia_saldo rename to ob_ia_saldo_zzt14c;
  v_det := (select string_agg(a.alert_key || ' ' || a.severity || ' ' || a.detail, ' ## ' order by a.alert_key)
              from public.ob_openrouter_alerts('2033-01-01 12:00+00') a);
  alter table public.ob_ia_saldo_zzt14c rename to ob_ia_saldo;
  perform pg_temp._ok('40', v_det like 'openrouter_checagem_falhou warn ob_openrouter_alerts: saldo: 42P01%sonda: 42P01%'
                        and v_det like '%## openrouter_config:sem_credito error%',
                      'seção com erro vira openrouter_checagem_falhou; a outra seção segue');

  -- ===== MOTIVO — cenário k em 2040-01-01 12:00 + 10k dias, inserido em ordem (o motivo olha depois da abertura) =====
  -- 41: saldo com recarga depois da abertura → 🟢
  v_o := '2040-01-01 12:00+00';
  perform pg_temp._cr(v_o - interval '1 hour', 100, 98);
  perform pg_temp._cr(v_o + interval '1 hour', 150, 99);
  v_det := pg_temp._mot('openrouter_saldo', v_o);
  perform pg_temp._ok('41', v_det like 'resolvido | Houve recarga%US$ 51,00%', 'saldo: recarga depois da abertura → 🟢');
  -- 42: sem recarga → ⚪
  v_o := v_o + interval '10 days';
  perform pg_temp._cr(v_o - interval '1 hour', 100, 90);
  perform pg_temp._cr(v_o + interval '1 hour', 100, 91);
  perform pg_temp._ok('42', pg_temp._mot('openrouter_saldo', v_o) like 'encerrado | Encerrado sem recarga%US$ 9,00%',
                      'saldo: leitura nova sem recarga → ⚪');
  -- 43: sem leitura depois → ⚪
  v_o := v_o + interval '10 days';
  perform pg_temp._cr(v_o - interval '1 hour', 100, 90);
  perform pg_temp._ok('43', pg_temp._mot('openrouter_saldo', v_o) like 'encerrado | %não leu o saldo%',
                      'saldo: sem leitura depois → ⚪');
  -- 44: configuração: ok da mesma edge depois da abertura → 🟢
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m4', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m4', 'zzt/modelo-b', 'ok', 200);
  perform pg_temp._ok('44', pg_temp._mot('openrouter_config:sem_credito', v_o) like 'resolvido | O OpenRouter voltou%',
                      'configuração: ok da mesma edge depois → 🟢');
  -- 45: falha que já tinha voltado ANTES da abertura não conta
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '2 hours', 'zzt14c-m5a', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o - interval '1 hour', 'zzt14c-m5a', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m5b', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m5b', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('45', pg_temp._mot('openrouter_config:sem_credito', v_o) like 'resolvido | %',
                      'configuração: falha resolvida antes da abertura fica fora da prova');
  -- 46: duas edges, só uma voltou → ⚪ "1 de 2"
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m6a', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o - interval '4 minutes', 'zzt14c-m6b', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m6a', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('46', pg_temp._mot('openrouter_config:sem_credito', v_o) like 'encerrado | Encerrado sem prova completa: 1 de 2%',
                      'configuração: uma de duas edges voltou → ⚪ com a conta');
  -- 47: nenhuma chamada ok → ⚪
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m7', 'zzt/modelo-a', 'chave_recusada', 401);
  perform pg_temp._ok('47', pg_temp._mot('openrouter_config:chave_recusada', v_o) like 'encerrado | Encerrado sem prova de solução: nenhuma chamada%24 h%',
                      'configuração: nenhuma chamada deu certo → ⚪');
  -- 48-49: modelo indisponível: ok de outro modelo → ⚪; do mesmo → 🟢
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m8', 'zzt/modelo-a', 'modelo_indisponivel', 404);
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m8', 'zzt/modelo-b', 'ok', 200);
  perform pg_temp._ok('48', pg_temp._mot('openrouter_config:modelo_indisponivel', v_o) like 'encerrado | %',
                      'modelo indisponível: ok de outro modelo → ⚪');
  perform pg_temp._ch(v_o + interval '6 minutes', 'zzt14c-m8', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('49', pg_temp._mot('openrouter_config:modelo_indisponivel', v_o) like 'resolvido | O modelo voltou%',
                      'modelo indisponível: ok do mesmo modelo → 🟢');
  -- 50: pedido recusado: o mesmo pedido escrito depois → 🟢
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m9', 'zzt/modelo-a', 'pedido_recusado', 403, v_r1);
  perform pg_temp._ch(v_o + interval '4 minutes', 'zzt14c-m9', 'zzt/modelo-a', 'ok', 200, v_r2);
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m9', 'zzt/modelo-a', 'ok', 200, v_r1);
  perform pg_temp._ok('50', pg_temp._mot('openrouter_config:pedido_recusado', v_o) like 'resolvido | A mensagem recusada%',
                      'pedido recusado: o mesmo pedido escrito depois → 🟢');
  -- 51: falhou de novo DEPOIS do ok → a prova tem de ser depois da última falha
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'zzt14c-m10', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ch(v_o + interval '5 minutes', 'zzt14c-m10', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ch(v_o + interval '10 minutes', 'zzt14c-m10', 'zzt/modelo-a', 'sem_credito', 402);
  perform pg_temp._ok('51', pg_temp._mot('openrouter_config:sem_credito', v_o) like 'encerrado | %',
                      'configuração: falha depois do ok → ⚪');
  -- 52-54: sonda
  v_o := v_o + interval '10 days';
  perform pg_temp._cr(v_o + interval '1 hour', 100, 50);
  perform pg_temp._ok('52', pg_temp._mot('openrouter_sonda_parada', v_o) like 'resolvido | A sonda voltou a ler o saldo%',
                      'sonda: leitura do saldo depois → 🟢');
  v_o := v_o + interval '10 days';
  perform pg_temp._sd(v_o + interval '1 hour', 'key', 'ok', 200);
  perform pg_temp._sd(v_o + interval '1 hour', 'credits', 'sem_permissao', 403);
  perform pg_temp._ok('53', pg_temp._mot('openrouter_sonda_parada', v_o) like 'encerrado | %só com o limite da chave%',
                      'sonda: só a key voltou → ⚪');
  v_o := v_o + interval '10 days';
  perform pg_temp._ok('54', pg_temp._mot('openrouter_sonda_parada', v_o) like 'encerrado | Encerrado sem prova%',
                      'sonda: nada depois → ⚪');

  -- ===== DETECTOR, MOTIVO E MOTOR =====
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure;
  perform pg_temp._ok('55', md5(v_src) = 'b6a79aace867cd33bf609561284f8f02'
                        and (select md5(p.prosrc) from pg_proc p
                              where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure)
                            = '9bb1507c18ce91b1462308784859aa86',
                      'md5 do detector e do motivo novos');
  perform pg_temp._ok('56', md5(replace(v_src, c_novo, c_ancora)) = '95932fce92c9a1451dd9ed998cc3263b'
                        and cardinality(string_to_array(v_src, E'\n  union all\n')) = 18,
                      'detector: tirar a peça 20 devolve o corpo de antes (95932fce); 18 peças');
  perform pg_temp._ok('57', (select format('%s %s %s %s', p.provolatile, p.prosecdef, p.proconfig, p.proacl)
                               from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure)
                            = 'v t {search_path=public} {postgres=X/postgres,service_role=X/postgres}',
                      'detector: atributos e grants de antes');
  perform pg_temp._ch(now() - interval '1 minute', 'zzt14c-int', 'zzt/modelo-int', 'sem_credito', 402);
  perform pg_temp._ok('58', exists (select 1 from public.ob_engine_alerts() a
                                     where a.alert_key = 'openrouter_config:sem_credito' and a.severity = 'error'
                                       and a.notify and a.detail like '%zzt14c-int%'),
                      'detector de verdade (now()): falha de agora abre openrouter_config:sem_credito 🔴');
  perform pg_temp._ok('59', (select bool_and(not has_function_privilege(r, f, 'execute'))
                               from unnest(array['anon', 'authenticated']) r,
                                    unnest(array['public.ob_openrouter_alerts(timestamptz)',
                                                 'public.ob_openrouter_saldo_limites()', 'public.ob_openrouter_config_limites()',
                                                 'public.ob_openrouter_sonda_limites()',
                                                 'public.ob_openrouter_alvo(text,text,text,uuid)',
                                                 'public.ob_openrouter_codigo_do_motivo(text)']) f)
                        and has_function_privilege('service_role', 'public.ob_openrouter_alerts(timestamptz)', 'execute'),
                      'funções novas: nada para anon/authenticated; service_role executa');
  perform pg_temp._ok('60', (select md5(p.prosrc) from pg_proc p
                              where p.oid = 'public.ob_tick(boolean, integer, boolean, text[])'::regprocedure)
                            = '066a986c4aecb2dc61daae7a534b951c'
                        and (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_alert_digest(integer)'::regprocedure)
                            = 'd4773d05d7f3ffcc0d825d4a0d4c3247',
                      'ob_tick e ob_alert_digest intocados');
  perform pg_temp._ok('61', (select (l.dias_amarelo, l.dias_vermelho, l.piso_usd, l.horas_minimas, l.dias_janela)
                                    = (7::numeric, 2::numeric, 5::numeric, 24, 7)
                               from public.ob_openrouter_saldo_limites() l)
                        and (select l.horas_janela = 24 from public.ob_openrouter_config_limites() l)
                        and (select (l.horas_sem_leitura, l.leituras_com_erro) = (3, 3) from public.ob_openrouter_sonda_limites() l),
                      'limites: 7/2 dias, US$ 5, 24 h, 7 dias · 24 h · 3 h, 3 leituras');

  perform pg_temp._ok('62', (select count(*) from _t14c where n <> '62') = c_esperado - 1, 'contagem de asserções');

  select count(*), coalesce(array_agg(n || ' ' || msg order by n) filter (where not ok), '{}')
    into v_total, v_falhas from _t14c;
  raise warning 'PLACAR alertas_14c: %/% ok (esperado %)', v_total - cardinality(v_falhas), v_total, c_esperado;
  raise exception 'PLACAR alertas_14c: %/% ok (esperado %)%', v_total - cardinality(v_falhas), v_total, c_esperado,
    case when cardinality(v_falhas) > 0 then E' · FALHAS:\n' || array_to_string(v_falhas, E'\n') else '' end;
end;
$suite$;
