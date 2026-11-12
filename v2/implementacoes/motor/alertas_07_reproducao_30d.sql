-- =============================================================================
-- alertas_07 · REPRODUÇÃO DE 30 DIAS DA FONTE email (só leitura) — tarefa 7.0 de prd-alertas-acionaveis
--
-- Avalia a função PUBLICADA ob_email_health_alerts(p_agora, p_abertos, p_status) a cada 15 min e simula as
-- transições do reconcile v2 (ob_alert_reconcile_v2_aplicar, copiado da regra viva):
--   open       chave nova                                   → mensagem se notify;
--   escalate   nível passa do maior já avisado             → mensagem se notify;
--   reescalate sobe de novo até um nível já avisado        → só estado;
--   deescalate desce                                        → só estado;
--   recover    chave some                                   → mensagem se notify.
-- O estado (p_abertos) é o da própria simulação, carregado entre os pedaços. O status de cada campanha no
-- instante t é reconstruído como na 3.0: quem hoje está pausada, arquivada ou encerrada conta como ativa até
-- 1 dia depois do último envio (ob_activities 'email_sent'); quem hoje está ativa, ativa.
-- O vigia da higiene (email_higiene_*) só emite ao vivo, então não aparece aqui. A sonda de respostas
-- (email_respostas_mudas) é avaliável em qualquer p_agora e entra.
--
-- Uso: um pedaço por chamada do execute_sql (120 s), com o estado do pedaço anterior:
--   <este arquivo> select pg_temp.r07('2026-09-30 00:00Z', '2026-10-05 00:00Z', '{}');
-- Devolve {md5_fonte, pontos, ms, transicoes: [{t, tr, k, sev, notify}], estado}. Nenhum dado de lead.
-- =============================================================================
create or replace function pg_temp.r07(p_ini timestamptz, p_fim timestamptz, p_estado jsonb)
returns jsonb language plpgsql as $f$
declare
  t       timestamptz := p_ini;
  v_est   jsonb := coalesce(p_estado, '{}'::jsonb);   -- {chave: {"sev": text, "notify": bool, "avisado": int}}
  v_camp  jsonb;
  v_ab    jsonb;
  v_st    jsonb;
  v_cur   jsonb;
  v_tr    jsonb := '[]'::jsonb;
  r       record;
  k       text;
  n_cur   int;
  n_ant   int;
  v_avis  int;
  v_not   boolean;
  v_pts   int := 0;
  v_t0    timestamptz := clock_timestamp();
begin
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'st', c.status, 'ult', u.ult)), '[]'::jsonb)
    into v_camp
    from ob_campaigns c
    left join lateral (select max(a.created_at) as ult from ob_activities a
                        where a.campaign_id = c.id and a.event_type = 'email_sent') u on true;

  while t < p_fim loop
    v_pts := v_pts + 1;
    select coalesce(jsonb_object_agg(e.key, e.value ->> 'sev'), '{}'::jsonb) into v_ab from jsonb_each(v_est) e;
    select coalesce(jsonb_object_agg(x ->> 'id',
             case when x ->> 'st' = 'active' then 'active'
                  when (x ->> 'ult') is not null and t <= (x ->> 'ult')::timestamptz + interval '1 day' then 'active'
                  else x ->> 'st' end), '{}'::jsonb)
      into v_st from jsonb_array_elements(v_camp) x;
    select coalesce(jsonb_object_agg(d.alert_key, jsonb_build_object('sev', d.severity, 'notify', coalesce(d.notify, true))),
                    '{}'::jsonb)
      into v_cur
      from (select distinct on (a.alert_key) a.alert_key, a.severity, a.notify
              from public.ob_email_health_alerts(t, v_ab, v_st) a
             order by a.alert_key, public.ob_alert_severidade_nivel(a.severity) desc) d;

    for k in select e.key from jsonb_each(v_est) e where not (v_cur ? e.key) order by e.key loop
      v_tr := v_tr || jsonb_build_object('t', t, 'tr', 'recover', 'k', k, 'sev', v_est -> k ->> 'sev',
                                         'notify', (v_est -> k ->> 'notify')::boolean);
      v_est := v_est - k;
    end loop;

    for r in select e.key, e.value from jsonb_each(v_cur) e order by e.key loop
      n_cur := public.ob_alert_severidade_nivel(r.value ->> 'sev');
      v_not := (r.value ->> 'notify')::boolean;
      if not (v_est ? r.key) then
        v_tr  := v_tr || jsonb_build_object('t', t, 'tr', 'open', 'k', r.key, 'sev', r.value ->> 'sev', 'notify', v_not);
        v_est := v_est || jsonb_build_object(r.key, jsonb_build_object('sev', r.value ->> 'sev', 'notify', v_not,
                                                                       'avisado', case when v_not then n_cur end));
      else
        n_ant  := public.ob_alert_severidade_nivel(v_est -> r.key ->> 'sev');
        v_avis := coalesce((v_est -> r.key ->> 'avisado')::int, n_ant);
        if n_cur <> n_ant then
          if n_cur > greatest(n_ant, v_avis) then
            v_tr := v_tr || jsonb_build_object('t', t, 'tr', 'escalate', 'k', r.key, 'sev', r.value ->> 'sev',
                                               'notify', (v_est -> r.key ->> 'notify')::boolean);
            if (v_est -> r.key ->> 'notify')::boolean then
              v_est := jsonb_set(v_est, array[r.key, 'avisado'], to_jsonb(n_cur));
            end if;
          else
            v_tr := v_tr || jsonb_build_object('t', t, 'tr', case when n_cur > n_ant then 'reescalate' else 'deescalate' end,
                                               'k', r.key, 'sev', r.value ->> 'sev', 'notify', false);
          end if;
          v_est := jsonb_set(v_est, array[r.key, 'sev'], to_jsonb(r.value ->> 'sev'));
        end if;
      end if;
    end loop;
    t := t + interval '15 minutes';
  end loop;

  return jsonb_build_object(
    'md5_fonte', (select md5(p.prosrc) from pg_proc p
                   where p.oid = 'public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure),
    'pontos', v_pts,
    'ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000),
    'transicoes', v_tr,
    'estado', v_est);
end;
$f$;

-- =============================================================================
-- COMO REFAZER OS NÚMEROS DO qa_report (review MI2 da 7.0)
--
-- 1) Cortes usados em 06/11 (14 pedaços contíguos; cada um numa chamada; 288 pontos levam 10–26 s; um de 13 dias
--    estourou o tempo do MCP). Estado de entrada do 1º = '{}'; de cada um dos seguintes = o `estado` devolvido pelo
--    anterior, copiado sem mudar nada:
--      2026-09-30 00:00Z → 2026-10-03 00:00Z   (aquecimento: 7 dias antes da janela)
--      2026-10-03 → 10-06 → 10-09 → 10-12 → 10-15 → 10-18 → 10-21 → 10-24 → 10-27 → 10-30 → 11-02 → 11-05
--      2026-11-05 00:00Z → 2026-11-06 00:00Z   (fim da janela de 30 dias)
--      2026-11-06 00:00Z → 2026-11-06 22:00Z   (só para comparar o estado final com o vivo)
--    Estado na entrada de 03/10 (devolvido pelo 1º pedaço):
--      {"resend_conta_bounce":{"sev":"warn","notify":true,"avisado":1},
--       "bounce_bloqueio:2508c7ae-2396-4773-bd85-81269fca919f":{"sev":"error","notify":true,"avisado":2},
--       "bounce_bloqueio:2dbfd847-b4a2-490c-a615-2eafa7a4c9ef":{"sev":"warn","notify":true,"avisado":1},
--       "bounce_bloqueio:9e0217ea-c795-465b-95d4-f135a9820dcb":{"sev":"warn","notify":true,"avisado":1},
--       "bounce_invalido:9e0217ea-c795-465b-95d4-f135a9820dcb":{"sev":"warn","notify":true,"avisado":2},
--       "bounce_invalido:cf72dce0-b364-495a-83de-d855f6326d89":{"sev":"warn","notify":true,"avisado":1}}
--
-- 2) Contagem. Junte as `transicoes` de todos os pedaços num array jsonb só (concatenando com ||) e rode:
--      select split_part(e ->> 'k', ':', 1) as familia, e ->> 'tr' as transicao, count(*) as mensagens,
--             count(*) filter (where extract(isodow from (e ->> 't')::timestamptz) in (6, 7)) as no_fim_de_semana
--        from jsonb_array_elements('<array das transições>'::jsonb) e
--       where e ->> 'tr' in ('open', 'escalate', 'recover')          -- reescalate e deescalate não postam
--         and (e ->> 'notify')::boolean
--         and (e ->> 't')::timestamptz >= '2026-10-07 00:00Z' and (e ->> 't')::timestamptz < '2026-11-06 00:00Z'
--       group by 1, 2 order by 1, 2;
--    Resultado de 06/11: conta 3 (abre 1, piorou 1, fecha 1) · inválido 8 (abre 3, fecha 5) · bloqueio 11 (abre 5,
--    piorou 1, fecha 5) = 22 mensagens em 22 dias úteis, 1 no fim de semana (sábado 24/10).
-- =============================================================================
