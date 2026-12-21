-- =============================================================================
-- alertas_14e_openrouter_edges · SUÍTE (tarefa 13.0, ajustes da review da B2: M1 e as decisões D1-D3 de 21/12).
-- Cobre as quatro edges que passaram a registrar (ob-cx-ai, ob-profile-insights, ob-eng-scan-posts, ob-li-engage) no
-- aviso openrouter_config e no motivo. A da 14d (alertas_14d_openrouter_ajustes.test.sql) segue valendo para saldo e
-- sonda (seções intocadas pela 14e, prova reversa na migração); nela caem por construção as que esta muda: 18 ("ok de
-- outra edge não fecha", agora fecha - D1), 34 (alvo da conta = 'conta'), 66 (md5 do motivo).
--
-- Um `do $suite$` só, que termina SEMPRE em raise exception 'PLACAR …': nada fica. Sem a palavra de apagar linha.
-- Fixtures só em ob_ia_chamadas, no futuro: configuração 2035 (8 em 8 dias, mais que os 7 dias da espera), fim de semana
-- jun/2036, motivo 2041+ (inserido em ordem). Edges reais em datas futuras; a 30 é a única no presente (now() - 1 s).
-- Quem espera (M2): a 20-22 troca ob_openrouter_esperando() por uma de fixture DENTRO da transação e devolve o corpo de
-- antes logo depois (pg_get_functiondef); nenhuma linha de outbox é tocada. ob_ia_saldo não é tocada.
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
  v_r3     uuid := gen_random_uuid();
  v_det    text;
  v_def_esp text;
  v_md5_esp text;
  c_esperado   constant int := 32;
  c_md5_alerts constant text := 'af7f7d479771fa11306dc7e599f2c50b';
  c_md5_motivo constant text := '732c54d2a5cac5bc38d126b29170ff5f';
  c_md5_alvo   constant text := 'f1fae8ef38dd2d6c5346587e0f94586b';
begin
  create temp table _t14e (n text, ok boolean, msg text) on commit drop;
  create or replace function pg_temp._ok(p_n text, p_ok boolean, p_msg text) returns void language sql as
    $f$ insert into _t14e values (p_n, coalesce(p_ok, false), p_msg) $f$;
  create or replace function pg_temp._ch(p_ts timestamptz, p_edge text, p_modelo text, p_codigo text, p_http int,
                                         p_ref uuid default null, p_acao text default null) returns void language sql as
    $f$ insert into public.ob_ia_chamadas (ts, edge, modelo, acao, http, codigo, natureza, ref_id)
        values (p_ts, p_edge, p_modelo, p_acao, p_http, p_codigo, public.ob_ia_natureza(p_codigo), p_ref) $f$;
  create or replace function pg_temp._det(p_agora timestamptz, p_key text) returns text language sql as
    $f$ select string_agg(a.severity || ' || ' || a.title || ' || ' || a.detail, ',')
          from public.ob_openrouter_alerts(p_agora) a where a.alert_key = p_key $f$;
  create or replace function pg_temp._cfg(p_agora timestamptz) returns text language sql as
    $f$ select coalesce(string_agg(a.alert_key, ',' order by a.alert_key), '')
          from public.ob_openrouter_alerts(p_agora) a where a.alert_key like 'openrouter_config:%' $f$;
  create or replace function pg_temp._mot(p_key text, p_open timestamptz) returns text language sql as
    $f$ select m.classe || ' | ' || m.motivo from public.ob_alert_motivo(p_key, 'engine', p_open) m $f$;

  -- ===== D1: falha da CONTA se resolve com ok de qualquer edge — cenário k em 2035-01-01 12:00 + 8k dias =====
  v_t := '2035-01-01 12:00+00';
  perform pg_temp._ch(v_t - interval '10 minutes', 'ob-cx-ai', 'anthropic/claude-haiku-5.5', 'sem_credito', 402, v_r1, 'ob_cx_score_v9');
  perform pg_temp._ch(v_t - interval '5 minutes', 'gen-li-copy', 'openai/gpt-4o-mini', 'ok', 200, gen_random_uuid(), 'li-x');
  perform pg_temp._ok('01', pg_temp._cfg(v_t) = '', 'D1: sem crédito no ob-cx-ai, ok da gen-li-copy depois: fecha');
  perform pg_temp._ch(v_t - interval '2 minutes', 'ob-cx-ai', 'anthropic/claude-haiku-5.5', 'sem_credito', 402, v_r2, 'ob_cx_score_v9');
  perform pg_temp._ok('02', pg_temp._cfg(v_t) = 'openrouter_config:sem_credito', 'D1: o ob-cx-ai falha de novo depois do ok: reabre');
  v_det := pg_temp._det(v_t, 'openrouter_config:sem_credito');
  perform pg_temp._ok('03', v_det like 'error || OpenRouter sem crédito || campanha de conexões (ob-cx-ai), modelo anthropic/claude-haiku-5.5%'
                        and v_det like '%1 chamada(s)%'
                        and v_det like '%Enquanto isso:' || E'\n' || 'Campanha de conexões (ob-cx-ai): a rodada parou e não volta sozinha; depois de resolver, rodar de novo a skill de conexões.%'
                        and v_det like '%qualquer chamada do motor ao OpenRouter der certo depois da última falha%ele reabre%'
                        and v_det not like '%ninguém perde%' and v_det not like '%Esperando por isso agora%'
                        and v_det not like '%Nenhuma mensagem marcada%' and v_det not like '%voltam sozinhas%',
                      'M1: texto do ob-cx-ai: efeito real (rodar a skill), sem "ninguém perde" nem "esperando"');
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '5 minutes', 'ob-profile-insights', 'openai/gpt-4o-mini', 'chave_recusada', 401, gen_random_uuid(), 'li-profile-digest-v1');
  v_det := pg_temp._det(v_t, 'openrouter_config:chave_recusada');
  perform pg_temp._ok('04', v_det like 'error || %resumo do perfil (ob-profile-insights)%'
                        and v_det like '%Análise de perfil (ob-profile-insights): as mensagens que pedem a análise saem sem ela%'
                        and v_det not like '%ninguém perde%' and v_det not like '%Nenhuma mensagem marcada%',
                      'M1: ob-profile-insights: a mensagem sai sem a análise');
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '5 minutes', 'ob-eng-scan-posts', 'openai/gpt-4o-mini', 'limite_da_chave', 402, gen_random_uuid(), 'eng-screen-post-v1');
  v_det := pg_temp._det(v_t, 'openrouter_config:limite_da_chave');
  perform pg_temp._ok('05', v_det like '%Rotina de curtidas (ob-eng-scan-posts): os posts novos não são triados, então nenhuma curtida nova é liberada%',
                      'M1: ob-eng-scan-posts: nenhuma curtida nova, volta sozinha');
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '5 minutes', 'ob-li-engage', 'openai/gpt-4o-mini', 'orcamento', 403, gen_random_uuid(), 'li-comment-writer-v1');
  v_det := pg_temp._det(v_t, 'openrouter_config:orcamento');
  perform pg_temp._ok('06', v_det like '%Curtidas e comentários da campanha (ob-li-engage): o passo não fica pronto e nada é publicado%',
                      'M1: ob-li-engage: nada é publicado, tenta de novo');
  -- 07: três edges na mesma chave: uma linha de efeito por edge, e o "esperando" porque há copy
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '9 minutes', 'gen-li-copy', 'openai/gpt-4o-mini', 'secret_ausente', null, gen_random_uuid(), 'li-x');
  perform pg_temp._ch(v_t - interval '8 minutes', 'gen-email-copy', 'openai/gpt-4o-mini', 'secret_ausente', null, gen_random_uuid(), 'em-x');
  perform pg_temp._ch(v_t - interval '7 minutes', 'ob-cx-ai', null, 'secret_ausente', null);
  v_det := pg_temp._det(v_t, 'openrouter_config:secret_ausente');
  perform pg_temp._ok('07', v_det like '%Nenhuma mensagem marcada como esperando por isso agora.%'
                        and v_det like '%Mensagens do LinkedIn (gen-li-copy): a IA não as escreve; elas ficam esperando e voltam sozinhas%'
                        and v_det like '%E-mails (gen-email-copy): a IA não os escreve%'
                        and v_det like '%Campanha de conexões (ob-cx-ai): a rodada parou%'
                        and v_det like '%3 chamada(s)%',
                      'M1: três edges: um efeito por edge e o "esperando" porque há copy');
  -- 08-10: modelo_indisponivel continua por edge + modelo
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'ob-cx-ai', 'zzt/modelo-a', 'modelo_indisponivel', 404);
  perform pg_temp._ch(v_t - interval '8 minutes', 'gen-li-copy', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('08', pg_temp._cfg(v_t) = 'openrouter_config:modelo_indisponivel', 'modelo: ok de outra edge com o mesmo modelo não fecha');
  perform pg_temp._ch(v_t - interval '6 minutes', 'ob-cx-ai', 'zzt/modelo-b', 'ok', 200);
  perform pg_temp._ok('09', pg_temp._cfg(v_t) = 'openrouter_config:modelo_indisponivel', 'modelo: ok da mesma edge com outro modelo não fecha');
  perform pg_temp._ch(v_t - interval '4 minutes', 'ob-cx-ai', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('10', pg_temp._cfg(v_t) = '', 'modelo: ok da mesma edge com o mesmo modelo fecha');

  -- ===== D2: recusa das triagens não conta; D3: ref_id nulo não é pessoa =====
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'ob-eng-scan-posts', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r1, 'eng-screen-post-v1');
  perform pg_temp._ch(v_t - interval '9 minutes', 'ob-eng-scan-posts', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r2, 'eng-screen-post-v1');
  perform pg_temp._ch(v_t - interval '8 minutes', 'ob-eng-scan-posts', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r3, 'eng-screen-post-v1');
  perform pg_temp._ok('11', pg_temp._cfg(v_t) = '', 'D2: 3 alvos recusados na triagem de curtidas: não abre');
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'ob-li-engage', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r1, 'li-comment-screen-v1');
  perform pg_temp._ch(v_t - interval '9 minutes', 'ob-li-engage', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r2, 'li-comment-screen-v1');
  perform pg_temp._ok('12', pg_temp._cfg(v_t) = '', 'D2: 2 matrículas recusadas nas triagens do ob-li-engage: não abre');
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'gen-li-copy', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r1, 'li-x');
  perform pg_temp._ch(v_t - interval '9 minutes', 'ob-eng-scan-posts', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r2, 'li-x');
  perform pg_temp._ok('13', pg_temp._cfg(v_t) = '', 'D2: 1 pessoa da copy + 1 da triagem: só a da copy conta, não abre');
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'ob-cx-ai', 'anthropic/claude-haiku-5.5', 'pedido_recusado', 403, null, 'ob_cx_voz_v2');
  perform pg_temp._ch(v_t - interval '9 minutes', 'ob-cx-ai', 'anthropic/claude-haiku-5.5', 'pedido_recusado', 403, null, 'ob_cx_voz_v2');
  perform pg_temp._ch(v_t - interval '8 minutes', 'ob-cx-ai', 'anthropic/claude-haiku-5.5', 'pedido_recusado', 403, null, 'ob_cx_voz_v2');
  perform pg_temp._ch(v_t - interval '7 minutes', 'ob-cx-ai', 'anthropic/claude-haiku-5.5', 'pedido_recusado', 403, v_r1, 'ob_cx_voz_v2');
  perform pg_temp._ok('14', pg_temp._cfg(v_t) = '', 'D3: 3 recusas sem ref_id (voz) + 1 pessoa: não abre');
  perform pg_temp._ch(v_t - interval '6 minutes', 'ob-cx-ai', 'anthropic/claude-haiku-5.5', 'pedido_recusado', 403, v_r2, 'ob_cx_voz_v2');
  v_det := pg_temp._det(v_t, 'openrouter_config:pedido_recusado');
  perform pg_temp._ok('15', v_det like 'warn || %2 pessoa(s)%'
                        and v_det like '%Campanha de conexões (ob-cx-ai): a pessoa recusada fica reprovada na rodada%'
                        and v_det not like '%6 no LinkedIn%' and v_det not like '%sai da cadência%',
                      'D3/M1: 2 pessoas com ref_id abre; texto do ob-cx-ai sem o limite de tentativas da copy');
  v_t := v_t + interval '8 days';
  perform pg_temp._ch(v_t - interval '10 minutes', 'gen-li-copy', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r1, 'li-x');
  perform pg_temp._ch(v_t - interval '9 minutes', 'gen-li-copy', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r2, 'li-x');
  v_det := pg_temp._det(v_t, 'openrouter_config:pedido_recusado');
  perform pg_temp._ok('16', v_det like '%Mensagens do LinkedIn (gen-li-copy): cada recusa conta como tentativa da pessoa; passadas 6, ela sai da cadência com erro.%'
                        and v_det not like '%passadas 3%' and v_det not like '%6 no LinkedIn, 3 no e-mail%',
                      'M1: gen-li-copy: o limite de 6, só ele');

  -- ===== apoio =====
  perform pg_temp._ok('17', (select bool_and(public.ob_openrouter_alvo_prova(c, 'e', 'm', 'p') = 'conta')
                               from unnest(array['sem_credito', 'limite_da_chave', 'orcamento', 'chave_recusada', 'secret_ausente']) c)
                        and public.ob_openrouter_alvo_prova('modelo_indisponivel', 'e', 'm', 'p') = 'e · m'
                        and public.ob_openrouter_alvo_prova('pedido_recusado', 'e', 'm', 'p') = 'e · p',
                      'alvo da prova: conta (as cinco da conta); edge + modelo; edge + prompt');
  perform pg_temp._ok('18', not public.ob_openrouter_prova_global('modelo_indisponivel') and not public.ob_openrouter_prova_global('pedido_recusado')
                        and not public.ob_openrouter_prova_global('ok') and not public.ob_openrouter_prova_global('provedor_fora')
                        and not public.ob_openrouter_prova_global(null)
                        and not public.ob_openrouter_recusa_conta('ob-eng-scan-posts') and not public.ob_openrouter_recusa_conta('ob-li-engage')
                        and public.ob_openrouter_recusa_conta('gen-li-copy') and public.ob_openrouter_recusa_conta('ob-cx-ai')
                        and public.ob_openrouter_recusa_conta('ob-profile-insights') and not public.ob_openrouter_recusa_conta(null),
                      'prova global só nas da conta; recusa conta fora das triagens');
  perform pg_temp._ok('19', (select count(distinct public.ob_openrouter_efeito(e, k)) = 12
                                    and bool_and(public.ob_openrouter_efeito(e, k) not like '%não mapeado%')
                               from unnest(array['gen-li-copy', 'gen-email-copy', 'ob-profile-insights', 'ob-cx-ai', 'ob-eng-scan-posts', 'ob-li-engage']) e,
                                    unnest(array['sem_credito', 'pedido_recusado']) k)
                        and public.ob_openrouter_efeito('zzt-x', 'sem_credito') like 'Função zzt-x: efeito não mapeado%',
                      'efeito: um texto próprio para cada edge × tipo; edge desconhecida cai no runbook');

  -- ===== M2 + D1: fim de semana (sexta 06/06/2036 18:00), gente esperando =====
  v_def_esp := pg_get_functiondef('public.ob_openrouter_esperando()'::regprocedure);
  select md5(p.prosrc) into v_md5_esp from pg_proc p where p.oid = 'public.ob_openrouter_esperando()'::regprocedure;
  create or replace function public.ob_openrouter_esperando()
   returns table(codigo text, linkedin integer, email integer)
   language sql stable security definer set search_path to 'public'
  as $s$ select 'sem_credito'::text, 3, 1 $s$;
  perform pg_temp._ch('2036-06-06 18:00+00', 'gen-li-copy', 'openai/gpt-4o-mini', 'sem_credito', 402);
  v_det := pg_temp._det('2036-06-07 19:00+00', 'openrouter_config:sem_credito');
  perform pg_temp._ok('20', v_det like 'error || %' and v_det like '%Esperando por isso agora: 3 mensagem(ns) de LinkedIn e 1 e-mail(s).%'
                        and v_det like '%Mensagens do LinkedIn (gen-li-copy): a IA não as escreve%',
                      'M2: sábado com gente esperando: segue 🔴 com o efeito da copy');
  perform pg_temp._ch('2036-06-07 20:00+00', 'ob-eng-scan-posts', 'openai/gpt-4o-mini', 'ok', 200);
  perform pg_temp._ok('21', pg_temp._cfg('2036-06-07 21:00+00') = '', 'D1: ok da rotina de curtidas no sábado prova a conta: fecha');
  execute v_def_esp;
  perform pg_temp._ok('22', (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_esperando()'::regprocedure) = v_md5_esp,
                      'esperando de volta ao corpo real');

  -- ===== MOTIVO — cenário k em 2041-01-01 12:00 + 10k dias, inserido em ordem =====
  v_o := '2041-01-01 12:00+00';
  perform pg_temp._ch(v_o - interval '5 minutes', 'ob-cx-ai', 'anthropic/claude-haiku-5.5', 'sem_credito', 402, v_r1);
  perform pg_temp._ch(v_o + interval '5 minutes', 'gen-li-copy', 'openai/gpt-4o-mini', 'ok', 200);
  perform pg_temp._ok('23', pg_temp._mot('openrouter_config:sem_credito', v_o) like 'resolvido | O OpenRouter voltou a responder: uma chamada do motor deu certo%a conta voltou%',
                      'D1 motivo: ok de outra edge depois da abertura: 🟢');
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'ob-profile-insights', 'openai/gpt-4o-mini', 'sem_credito', 402, v_r1);
  perform pg_temp._ch(v_o + interval '2 minutes', 'gen-email-copy', 'openai/gpt-4o-mini', 'ok', 200);
  perform pg_temp._ch(v_o + interval '4 minutes', 'ob-profile-insights', 'openai/gpt-4o-mini', 'sem_credito', 402, v_r2);
  perform pg_temp._ok('24', pg_temp._mot('openrouter_config:sem_credito', v_o) like 'encerrado | %',
                      'D1 motivo: o ok veio antes da última falha: ⚪');
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '5 minutes', 'ob-cx-ai', 'zzt/modelo-a', 'modelo_indisponivel', 404);
  perform pg_temp._ch(v_o + interval '5 minutes', 'gen-li-copy', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('25', pg_temp._mot('openrouter_config:modelo_indisponivel', v_o) like 'encerrado | %',
                      'motivo modelo: ok de outra edge não prova');
  perform pg_temp._ch(v_o + interval '6 minutes', 'ob-cx-ai', 'zzt/modelo-a', 'ok', 200);
  perform pg_temp._ok('26', pg_temp._mot('openrouter_config:modelo_indisponivel', v_o) like 'resolvido | O modelo voltou%',
                      'motivo modelo: ok da mesma edge e modelo: 🟢');
  v_o := v_o + interval '10 days';
  perform pg_temp._ch(v_o - interval '6 minutes', 'gen-li-copy', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r1, 'li-x');
  perform pg_temp._ch(v_o - interval '5 minutes', 'gen-li-copy', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r2, 'li-x');
  perform pg_temp._ch(v_o - interval '4 minutes', 'ob-eng-scan-posts', 'openai/gpt-4o-mini', 'pedido_recusado', 403, v_r3, 'eng-screen-post-v1');
  perform pg_temp._ch(v_o + interval '5 minutes', 'gen-li-copy', 'openai/gpt-4o-mini', 'ok', 200, gen_random_uuid(), 'li-x');
  perform pg_temp._ok('27', pg_temp._mot('openrouter_config:pedido_recusado', v_o) like 'resolvido | Uma chamada do mesmo prompt deu certo%',
                      'D2 motivo: a recusa da triagem não vira ponto pendente; o ok do prompt da copy dá 🟢');

  -- ===== DETECTOR, MOTIVO, MOTOR =====
  perform pg_temp._ok('28', (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure) = 'b6a79aace867cd33bf609561284f8f02'
                        and (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_tick(boolean, integer, boolean, text[])'::regprocedure) = '066a986c4aecb2dc61daae7a534b951c'
                        and (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_alert_digest(integer)'::regprocedure) = 'd4773d05d7f3ffcc0d825d4a0d4c3247'
                        and (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_alert_reconcile_v2(text)'::regprocedure) = '10357d91ae8b5f1f643e004e30cdfbba'
                        and (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_config_limites()'::regprocedure) = '3919bc94585b3e8a486127595ff383df',
                      'detector, ob_tick, digest, reconcile e limites intocados');
  perform pg_temp._ok('29', (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_alerts(timestamptz)'::regprocedure) = c_md5_alerts
                        and (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure) = c_md5_motivo
                        and (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_alvo_prova(text, text, text, text)'::regprocedure) = c_md5_alvo
                        and (select format('%s %s %s %s', p.provolatile, p.prosecdef, p.proconfig, p.proacl)
                               from pg_proc p where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure)
                            = 's t {search_path=public} {postgres=X/postgres,service_role=X/postgres}',
                      'alerts, motivo e alvo_prova da 14e; atributos do motivo de antes');
  perform pg_temp._ch(now() - interval '1 second', 'ob-cx-ai', 'zzt/modelo-int', 'sem_credito', 402);
  perform pg_temp._ok('30', exists (select 1 from public.ob_engine_alerts() a
                                     where a.alert_key = 'openrouter_config:sem_credito' and a.severity = 'error' and a.notify
                                       and a.detail like '%campanha de conexões (ob-cx-ai), modelo zzt/modelo-int%'
                                       and a.detail like '%a rodada parou e não volta sozinha%'),
                      'detector de verdade (now()): falha do ob-cx-ai abre 🔴 com o efeito dela');
  perform pg_temp._ok('31', (select bool_and(not has_function_privilege(r, f, 'execute'))
                               from unnest(array['anon', 'authenticated']) r,
                                    unnest(array['public.ob_openrouter_prova_global(text)', 'public.ob_openrouter_recusa_conta(text)',
                                                 'public.ob_openrouter_efeito(text,text)', 'public.ob_openrouter_alvo_prova(text,text,text,text)',
                                                 'public.ob_openrouter_alerts(timestamptz)']) f)
                        and has_function_privilege('service_role', 'public.ob_openrouter_efeito(text,text)', 'execute'),
                      'funções novas: nada para anon/authenticated');

  perform pg_temp._ok('32', (select count(*) from _t14e where n <> '32') = c_esperado - 1, 'contagem de asserções');

  select count(*), coalesce(array_agg(n || ' ' || msg order by n) filter (where not ok), '{}')
    into v_total, v_falhas from _t14e;
  raise warning 'PLACAR alertas_14e: %/% ok (esperado %)', v_total - cardinality(v_falhas), v_total, c_esperado;
  raise exception 'PLACAR alertas_14e: %/% ok (esperado %) · motivo=% %', v_total - cardinality(v_falhas), v_total, c_esperado,
    (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure),
    case when cardinality(v_falhas) > 0 then E' · FALHAS:\n' || array_to_string(v_falhas, E'\n') else '' end;
end;
$suite$;
