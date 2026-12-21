-- =============================================================================
-- alertas_14c_openrouter_alertas.sql  |  tarefa 13.0 de prd-alertas-acionaveis, subtarefa 13.6 (etapa B1): os AVISOS do
-- OpenRouter no canal do motor. Decisões K13.1 e K13.5 aprovadas pela Karime em 21/12/2026 ("Sim, as seis").
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). Parte do estado da etapa A (alertas_14_*, alertas_14b_*):
--   ob_engine_alerts 95932fce…, ob_alert_motivo 87741e39…, ob_tick 066a986c…, registro ob_ia_chamadas, sonda ob_ia_saldo.
--
-- O QUE ENTRA (funções novas)
--   ob_openrouter_saldo_limites()   7 / 2 dias de consumo, piso US$ 5, 24 h mínimas de leitura, janela de 7 dias (K13.1)
--   ob_openrouter_config_limites()  24 h: por quanto tempo uma falha de configuração sem sucesso depois segue aberta
--   ob_openrouter_sonda_limites()   3 h sem leitura boa; 3 últimas leituras com erro
--   ob_openrouter_alvo(...)         o que precisa dar certo para a falha contar como resolvida: a edge (falha da conta),
--                                   a edge + o modelo (modelo_indisponivel) ou a edge + o pedido (pedido_recusado, ref_id)
--   ob_openrouter_codigo_do_motivo  o código no error_reason/error_message que as edges gravam ("gen_copy: [adiado, ]
--                                   openrouter <código> (...)") — para contar as mensagens que esperam por causa dele
--   ob_openrouter_alerts(p_agora)   as três chaves; plpgsql, nunca lança (uma seção que falha vira
--                                   openrouter_checagem_falhou e as outras seguem):
--     openrouter_saldo              🟡 saldo < 7 dias do gasto médio; 🔴 < 2 dias ou < US$ 5. O gasto/dia é a soma das
--                                   subidas de total_usage entre leituras credits ok da sonda nos 7 dias até a última
--                                   (total_usage só sobe: recarga mexe em total_credits e não vira gasto negativo; uma
--                                   descida, se houver, conta 0). Com menos de 24 h de leituras, só o piso.
--     openrouter_config:<código>    🔴 na 1a falha de natureza configuracao em ob_ia_chamadas (24 h) sem chamada ok
--                                   do mesmo alvo depois dela; pedido_recusado é 🟡 (é do texto de uma pessoa, não da
--                                   conta). Texto: a edge, o modelo, o HTTP, quantas mensagens esperam e o que fazer.
--     openrouter_sonda_parada       🟡 sem leitura ok (de qualquer fonte, ou do saldo da conta) há mais de 3 h, ou as 3
--                                   últimas leituras com erro (os códigos no texto).
--   K13.5: falha passageira NÃO abre aviso. A contagem no resumo diário exigiria mudar ob_alert_digest (função viva que
--   não é o detector nem o motivo): fica em alertas_14c_resumo_diario_PROPOSTA.sql, não aplicada.
--
-- O QUE MUDA (patch âncora-aborta, corpo vivo lido e conferido por md5)
--   ob_engine_alerts  uma peça nova no union all, antes do ramo 19 (cold call): "20) OPENROUTER", que lê
--                     ob_openrouter_alerts(). As 17 peças de antes ficam byte a byte (conferido abaixo).
--   ob_alert_motivo   três ramos novos antes do "else" final: 🟢 só com prova depois da abertura (recarga lida pela
--                     sonda; chamada ok do mesmo alvo; leitura do saldo pela sonda), senão ⚪.
-- NÃO MUDA: ob_tick, ob_load_campaign, crons, campanhas, matrículas, leads, remetentes, supressões, as edges, ob_ia_*,
--   ob_alert_reconcile_v2, ob_alert_digest. Nenhum índice novo (ob_ia_chamadas_natureza_ts_idx,
--   ob_ia_chamadas_edge_modelo_ts_idx e ob_ia_saldo_fonte_ts_idx já existem).
-- CUSTO: com as tabelas vazias de falha, < 5 ms; com uma falha de configuração aberta, uma leitura de email_outbox
--   (status awaiting_copy, sem índice: ~0,2 s com cache, ~1,2 s frio) e uma de li_outbox_steps para contar quem espera.
-- ROLLBACK: motor/alertas_14c_openrouter_alertas_rollback.sql (volta o corpo de antes do detector e do motivo).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: o estado de partida é o da etapa A
-- -----------------------------------------------------------------------------
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_engine_alerts()', '95932fce92c9a1451dd9ed998cc3263b'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '87741e39937b6609fecb35706c893bfd'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c'),
      ('public.ob_alert_reconcile_v2(text)', '10357d91ae8b5f1f643e004e30cdfbba'),
      ('public.ob_alert_digest(integer)', 'd4773d05d7f3ffcc0d825d4a0d4c3247'),
      ('public.ob_ia_natureza(text)', 'f66a506dbb610dc6a0c0a192d901ef65'),
      ('public.ob_ia_codigo_conta(text)', 'cdb23a62c2735263eef363e111016b0c')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_14c: % mudou (esperado %): migração abortada', r.f, r.m;
    end if;
  end loop;
  if to_regprocedure('public.ob_openrouter_alerts(timestamptz)') is not null then
    raise exception 'alertas_14c: ob_openrouter_alerts já existe: migração abortada';
  end if;
end;
$guarda$;

-- -----------------------------------------------------------------------------
-- 1) Limites, apoio e a checagem
-- -----------------------------------------------------------------------------
create or replace function public.ob_openrouter_saldo_limites()
 returns table(dias_amarelo numeric, dias_vermelho numeric, piso_usd numeric, horas_minimas integer, dias_janela integer)
 language sql
 immutable
 set search_path to ''
as $$
  -- K13.1 (21/12/2026): 🟡 abaixo de 7 dias de consumo; 🔴 abaixo de 2 dias ou de US$ 5. O ritmo sai das leituras da
  -- sonda dos 7 dias até a última; com menos de 24 h delas, vale só o piso.
  select 7::numeric, 2::numeric, 5::numeric, 24, 7
$$;

create or replace function public.ob_openrouter_config_limites()
 returns table(horas_janela integer)
 language sql
 immutable
 set search_path to ''
as $$
  -- uma falha de configuração sem chamada ok do mesmo alvo depois dela mantém o aviso aberto por até 24 h; enquanto a
  -- falha dura e há mensagem esperando, o freio (ob_ia_freio) deixa passar uma chamada de prova a cada ~15 min, que
  -- registra de novo e renova a janela
  select 24
$$;

create or replace function public.ob_openrouter_sonda_limites()
 returns table(horas_sem_leitura integer, leituras_com_erro integer)
 language sql
 immutable
 set search_path to ''
as $$
  -- a sonda roda de hora em hora (cron ob_ia_saldo, minuto 34) e grava 2 linhas por rodada (credits e key)
  select 3, 3
$$;

create or replace function public.ob_openrouter_alvo(p_codigo text, p_edge text, p_modelo text, p_ref_id uuid)
 returns text
 language sql
 immutable
 set search_path to ''
as $$
  -- o que precisa dar certo depois da falha para ela contar como resolvida (mesma regra do freio, alertas_14b)
  select case p_codigo
           when 'modelo_indisponivel' then p_edge || ' · ' || coalesce(p_modelo, '?')
           when 'pedido_recusado'     then p_edge || ' · ' || coalesce(p_ref_id::text, '?')
           else p_edge
         end
$$;

create or replace function public.ob_openrouter_codigo_do_motivo(p_motivo text)
 returns text
 language sql
 immutable
 set search_path to ''
as $$
  -- "gen_copy: openrouter sem_credito (402)" e "gen_copy: adiado, openrouter sem_credito (freio de 15 min)" -> sem_credito
  select substring(p_motivo from '^gen_copy: (?:adiado, )?openrouter ([a-z_]+) \(')
$$;

create or replace function public.ob_openrouter_alerts(p_agora timestamptz default now())
 returns table(alert_key text, severity text, title text, detail text, notify boolean)
 language plpgsql
 stable
 security definer
 set search_path to 'public'
as $function$
declare
  v_saida     jsonb := '[]'::jsonb;
  v_falhas    text[] := '{}';
  -- saldo
  v_lim       record;
  v_s_ts      timestamptz;
  v_s_saldo   numeric;
  v_gasto     numeric;
  v_span      numeric;
  v_por_dia   numeric;
  v_dias      numeric;
  v_sev       text;
  -- configuração
  v_janela    integer;
  r           record;
  v_esp_li    jsonb;
  v_esp_em    jsonb;
  v_li        integer;
  v_em        integer;
  -- sonda
  v_h         integer;
  v_n         integer;
  v_ok        timestamptz;
  v_ok_cred   timestamptz;
  v_ult       timestamptz;
  v_k         integer;
  v_k_erro    integer;
  v_codigos   text;
  v_parada    boolean;
  v_sem_saldo boolean;
  v_seguidos  boolean;
begin
  -- 1) openrouter_saldo ---------------------------------------------------------------------------------------------
  begin
    select l.* into v_lim from public.ob_openrouter_saldo_limites() l;
    select s.ts, s.saldo into v_s_ts, v_s_saldo
      from ob_ia_saldo s
     where s.fonte = 'credits' and s.codigo = 'ok' and s.ts <= p_agora
     order by s.ts desc, s.id desc
     limit 1;
    if v_s_ts is not null then
      with leit as (
        select s.ts, s.total_usage, lag(s.total_usage) over (order by s.ts, s.id) as anterior
          from ob_ia_saldo s
         where s.fonte = 'credits' and s.codigo = 'ok'
           and s.ts <= v_s_ts
           and s.ts >= v_s_ts - make_interval(days => v_lim.dias_janela)
      )
      select coalesce(sum(greatest(l.total_usage - l.anterior, 0)), 0),
             extract(epoch from (v_s_ts - min(l.ts))) / 86400.0
        into v_gasto, v_span
        from leit l;
      v_por_dia := case when v_span * 24 >= v_lim.horas_minimas and v_gasto > 0 then v_gasto / v_span end;
      v_dias := case when v_por_dia > 0 then v_s_saldo / v_por_dia end;
      v_sev := case when v_s_saldo < v_lim.piso_usd or v_dias < v_lim.dias_vermelho then 'error'
                    when v_dias < v_lim.dias_amarelo then 'warn' end;
      if v_sev is not null then
        v_saida := v_saida || jsonb_build_object(
          'alert_key', 'openrouter_saldo',
          'severity', v_sev,
          'title', 'Saldo do OpenRouter baixo',
          'detail',
            format('Saldo da conta do OpenRouter: US$ %s (leitura de %s UTC). ',
                   public.ob_alert_num_texto(v_s_saldo, 2), to_char(v_s_ts at time zone 'UTC', 'DD/MM "às" HH24:MI'))
            || case when v_dias is not null
                    then format('No ritmo dos últimos %s dia(s) — %s por dia, somando todas as chaves da organização no OpenRouter, não só a do motor —, dá para cerca de %s dia(s).',
                                public.ob_alert_num_texto(v_span, 1),
                                case when v_por_dia < 0.01 then 'menos de US$ 0,01'
                                     else 'US$ ' || public.ob_alert_num_texto(v_por_dia, 2) end,
                                public.ob_alert_num_texto(v_dias, 1))
                    when v_span * 24 < v_lim.horas_minimas
                    then format('Ainda não há %s h de leituras para medir o ritmo de gasto: vale só o piso de US$ %s.',
                                v_lim.horas_minimas, public.ob_alert_num_texto(v_lim.piso_usd, null))
                    else format('Sem gasto medido nos últimos %s dia(s): vale só o piso de US$ %s.',
                                public.ob_alert_num_texto(v_span, 1), public.ob_alert_num_texto(v_lim.piso_usd, null)) end
            || E'\n' || 'Quando o saldo acaba, a IA do motor para: as mensagens de LinkedIn e os e-mails escritos por IA ficam esperando (voltam sozinhos depois da recarga) e o engajamento com IA (comentários, triagem de posts) deixa de rodar.'
            || E'\n' || 'O que fazer: recarregar a conta em openrouter.ai, em Credits (Add credits). Vale ligar lá também a recarga automática.'
            || E'\n' || format('O aviso fica amarelo quando o saldo cobre menos de %s dias de consumo e vermelho abaixo de %s dias ou de US$ %s. Fecha como resolvido quando a sonda de hora em hora registrar a recarga.',
                               public.ob_alert_num_texto(v_lim.dias_amarelo, null), public.ob_alert_num_texto(v_lim.dias_vermelho, null),
                               public.ob_alert_num_texto(v_lim.piso_usd, null)),
          'notify', true);
      end if;
    end if;
  exception when others then
    v_falhas := v_falhas || ('saldo: ' || sqlstate || ' ' || left(sqlerrm, 120));
  end;

  -- 2) openrouter_config:<código> -----------------------------------------------------------------------------------
  begin
    select l.horas_janela into v_janela from public.ob_openrouter_config_limites() l;
    for r in
      with f as (
        select c.ts, c.edge, c.modelo, c.http, c.codigo,
               public.ob_openrouter_alvo(c.codigo, c.edge, c.modelo, c.ref_id) as alvo
          from ob_ia_chamadas c
         where c.natureza = 'configuracao'
           and c.ts > p_agora - make_interval(hours => v_janela)
           and c.ts <= p_agora
      )
      select f.codigo, min(f.ts) as primeira, count(*)::int as n,
             string_agg(distinct
               case f.edge
                 when 'gen-li-copy'         then 'mensagens do LinkedIn (gen-li-copy)'
                 when 'gen-email-copy'      then 'e-mails (gen-email-copy)'
                 when 'ob-profile-insights' then 'resumo do perfil (ob-profile-insights)'
                 when 'ob-li-engage'        then 'comentários no LinkedIn (ob-li-engage)'
                 when 'ob-eng-scan-posts'   then 'triagem de posts (ob-eng-scan-posts)'
                 when 'ob-cx-ai'            then 'campanha de conexões (ob-cx-ai)'
                 else 'função ' || f.edge end
               || ', modelo ' || coalesce(f.modelo, 'não informado'), '; ') as onde,
             string_agg(distinct coalesce(f.http::text, 'sem resposta'), ', ') as https
        from f
       where not exists (
               select 1
                 from ob_ia_chamadas o
                where o.edge = f.edge
                  and o.codigo = 'ok'
                  and o.ts > f.ts
                  and o.ts <= p_agora
                  and public.ob_openrouter_alvo(f.codigo, o.edge, o.modelo, o.ref_id) = f.alvo)
       group by f.codigo
       order by f.codigo
    loop
      if v_esp_li is null then
        -- quem espera agora por causa de cada código (o motivo que gen-li-copy / gen-email-copy gravam)
        select coalesce(jsonb_object_agg(x.codigo, x.n), '{}'::jsonb) into v_esp_li
          from (select public.ob_openrouter_codigo_do_motivo(s.error_reason) as codigo, count(*)::int as n
                  from li_outbox_steps s
                  join li_outbox lo on lo.id = s.outbox_id
                  join ob_enrollments e on e.id = lo.ob_enrollment_id
                 where s.status = 'failed'
                   and s.error_reason like 'gen\_copy: %openrouter %'
                   and e.status in ('active', 'waiting')
                 group by 1) x
         where x.codigo is not null;
        select coalesce(jsonb_object_agg(x.codigo, x.n), '{}'::jsonb) into v_esp_em
          from (select public.ob_openrouter_codigo_do_motivo(eo.error_message) as codigo, count(*)::int as n
                  from email_outbox eo
                 where eo.status = 'awaiting_copy'
                   and eo.error_message like 'gen\_copy: %openrouter %'
                 group by 1) x
         where x.codigo is not null;
      end if;
      v_li := coalesce((v_esp_li ->> r.codigo)::int, 0);
      v_em := coalesce((v_esp_em ->> r.codigo)::int, 0);
      v_saida := v_saida || jsonb_build_object(
        'alert_key', 'openrouter_config:' || r.codigo,
        'severity', case when r.codigo = 'pedido_recusado' then 'warn' else 'error' end,
        'title', case r.codigo
                   when 'sem_credito'         then 'OpenRouter sem crédito'
                   when 'limite_da_chave'     then 'Chave do OpenRouter no limite de gasto'
                   when 'orcamento'           then 'Orçamento do OpenRouter esgotado'
                   when 'chave_recusada'      then 'OpenRouter recusou a chave do motor'
                   when 'modelo_indisponivel' then 'Modelo de IA indisponível no OpenRouter'
                   when 'secret_ausente'      then 'Chave do OpenRouter ausente'
                   when 'pedido_recusado'     then 'OpenRouter recusou o pedido de uma mensagem'
                   else 'Falha de configuração no OpenRouter' end,
        'detail',
          format('%s: primeira falha em %s UTC, %s chamada(s) com falha desde então e nenhuma deu certo depois (código %s, HTTP %s).',
                 r.onde, to_char(r.primeira at time zone 'UTC', 'DD/MM "às" HH24:MI'), r.n, r.codigo, r.https)
          || E'\n' || case when v_li + v_em = 0
                           then 'Nenhuma mensagem marcada como esperando por isso agora.'
                           else format('Esperando por isso agora: %s mensagem(ns) de LinkedIn e %s e-mail(s).', v_li, v_em) end
          || E'\n' || case when r.codigo = 'pedido_recusado'
                           then 'Cada nova tentativa conta para a pessoa: passado o limite (6 no LinkedIn, 3 no e-mail), ela sai da cadência com erro.'
                           else 'Enquanto isso a IA não escreve essas mensagens: elas ficam esperando e voltam sozinhas quando o problema for resolvido; ninguém perde a mensagem por causa disso.' end
          || E'\n' || 'O que fazer: ' || case r.codigo
               when 'sem_credito'         then 'recarregar a conta em openrouter.ai, em Credits (Add credits).'
               when 'limite_da_chave'     then 'em openrouter.ai, em Keys, aumentar ou tirar o limite de gasto da chave que o motor usa (a cadastrada como OPENROUTER_API_KEY no Supabase).'
               when 'orcamento'           then 'em openrouter.ai, aumentar o orçamento de gasto da organização (ou do grupo de chaves) que vale para a chave do motor.'
               when 'chave_recusada'      then 'gerar uma chave nova em openrouter.ai, em Keys, e trocar o valor de OPENROUTER_API_KEY no Supabase, em Edge Functions, Secrets (a chave atual foi desativada, apagada ou está errada).'
               when 'modelo_indisponivel' then 'trocar o modelo no prompt da campanha por um que esteja disponível no OpenRouter: o modelo citado acima deixou de existir, não aceita o pedido ou está sem provedor agora.'
               when 'secret_ausente'      then 'cadastrar a chave do OpenRouter como OPENROUTER_API_KEY no Supabase, em Edge Functions, Secrets.'
               when 'pedido_recusado'     then 'o OpenRouter (ou o provedor do modelo) barrou o texto do pedido pela política de conteúdo. Rever o prompt da campanha ou trocar o modelo; se for o texto de uma pessoa só, ela pode sair da campanha.'
               else 'procurar o código ' || r.codigo || ' no runbook dos alertas.' end
          || E'\n' || case r.codigo
               when 'modelo_indisponivel' then 'O aviso fecha como resolvido quando uma chamada da mesma função com o mesmo modelo der certo depois dele.'
               when 'pedido_recusado'     then 'O aviso fecha como resolvido quando a mesma mensagem for escrita depois dele.'
               else 'O aviso fecha como resolvido quando uma chamada da mesma função der certo depois dele.' end,
        'notify', true);
    end loop;
  exception when others then
    v_falhas := v_falhas || ('configuração: ' || sqlstate || ' ' || left(sqlerrm, 120));
  end;

  -- 3) openrouter_sonda_parada --------------------------------------------------------------------------------------
  begin
    select l.horas_sem_leitura, l.leituras_com_erro into v_h, v_n from public.ob_openrouter_sonda_limites() l;
    select max(s.ts) filter (where s.codigo = 'ok'),
           max(s.ts) filter (where s.codigo = 'ok' and s.fonte = 'credits'),
           max(s.ts)
      into v_ok, v_ok_cred, v_ult
      from ob_ia_saldo s
     where s.ts <= p_agora;
    select count(*)::int, (count(*) filter (where u.codigo <> 'ok'))::int,
           string_agg(distinct u.codigo || coalesce(' (HTTP ' || u.http || ')', ''), ', ') filter (where u.codigo <> 'ok')
      into v_k, v_k_erro, v_codigos
      from (select s.codigo, s.http
              from ob_ia_saldo s
             where s.ts <= p_agora
             order by s.ts desc, s.id desc
             limit v_n) u;
    v_parada    := v_ok is null or v_ok <= p_agora - make_interval(hours => v_h);
    v_sem_saldo := v_ok_cred is null or v_ok_cred <= p_agora - make_interval(hours => v_h);
    v_seguidos  := v_k >= v_n and v_k_erro = v_k;
    if v_parada or v_sem_saldo or v_seguidos then
      v_saida := v_saida || jsonb_build_object(
        'alert_key', 'openrouter_sonda_parada',
        'severity', 'warn',
        'title', 'Sonda de saldo do OpenRouter parada',
        'detail',
          case when v_ult is null
                 then 'A sonda de saldo do OpenRouter nunca gravou uma leitura.'
               when v_parada
                 then format('A sonda de saldo do OpenRouter está sem leitura boa há mais de %s h (última leitura boa: %s; última leitura de qualquer tipo: %s).',
                             v_h, coalesce(to_char(v_ok at time zone 'UTC', 'DD/MM "às" HH24:MI "UTC"'), 'nenhuma'),
                             public.ob_alert_idade_texto(p_agora - v_ult))
               when v_sem_saldo
                 then format('A sonda segue respondendo, mas não lê o saldo da conta há mais de %s h (última leitura do saldo: %s).',
                             v_h, coalesce(to_char(v_ok_cred at time zone 'UTC', 'DD/MM "às" HH24:MI "UTC"'), 'nenhuma'))
               else format('As %s últimas leituras da sonda de saldo do OpenRouter deram erro.', v_n) end
          || case when v_codigos is not null then format(' Erros nas últimas leituras: %s.', v_codigos) else '' end
          || E'\n' || 'Enquanto isso, o aviso de saldo baixo fica cego: ele usa a última leitura boa, e o crédito pode acabar sem aviso antes da falha.'
          || E'\n' || 'O que fazer: ' || case
               when v_codigos like '%chave_recusada%'
                 then 'o OpenRouter recusou a chave (401): trocar OPENROUTER_API_KEY por uma chave válida no Supabase, em Edge Functions, Secrets — as mensagens escritas por IA também vão parar com ela.'
               when v_codigos like '%sem_permissao%'
                 then 'o OpenRouter passou a negar a leitura do saldo (403): conta de organização pode exigir uma chave de gestão; criar uma em openrouter.ai e cadastrá-la como OPENROUTER_MANAGEMENT_KEY nos Secrets das Edge Functions (a sonda passa a usá-la).'
               when v_codigos like '%secret%'
                 then 'o agendamento da sonda não leu o LI_PUSH_SECRET no Vault (ou a função não achou OPENROUTER_API_KEY nos Secrets): conferir os dois.'
               else 'conferir o agendamento ob_ia_saldo (de hora em hora), o LI_PUSH_SECRET e os registros da função ob-ia-saldo no Supabase; se o OpenRouter estiver fora, esperar a próxima rodada.' end
          || E'\n' || 'O aviso fecha como resolvido quando a sonda voltar a ler o saldo da conta.',
        'notify', true);
    end if;
  exception when others then
    v_falhas := v_falhas || ('sonda: ' || sqlstate || ' ' || left(sqlerrm, 120));
  end;

  -- a checagem nunca derruba o detector do motor: o que falhou vira um aviso próprio
  if cardinality(v_falhas) > 0 then
    v_saida := v_saida || jsonb_build_object(
      'alert_key', 'openrouter_checagem_falhou',
      'severity', 'warn',
      'title', 'A checagem dos avisos do OpenRouter falhou',
      'detail', 'ob_openrouter_alerts: ' || array_to_string(v_falhas, ' · ')
                || E'\n' || 'Os avisos dessa parte ficam mudos até a checagem voltar. O que fazer: ver o erro acima nos registros do banco.',
      'notify', true);
  end if;

  return query
  select x ->> 'alert_key', x ->> 'severity', x ->> 'title', x ->> 'detail', (x ->> 'notify')::boolean
    from jsonb_array_elements(v_saida) x;
end;
$function$;

comment on function public.ob_openrouter_alerts(timestamptz) is
  'Tarefa 13.0 (prd-alertas-acionaveis, 13.6): avisos do OpenRouter lidos pelo ramo 20 de ob_engine_alerts - '
  'openrouter_saldo (K13.1), openrouter_config:<codigo> e openrouter_sonda_parada. Nunca lança: seção com erro vira '
  'openrouter_checagem_falhou. p_agora só para reprodução e suíte.';

revoke all on function public.ob_openrouter_saldo_limites() from public, anon, authenticated;
revoke all on function public.ob_openrouter_config_limites() from public, anon, authenticated;
revoke all on function public.ob_openrouter_sonda_limites() from public, anon, authenticated;
revoke all on function public.ob_openrouter_alvo(text, text, text, uuid) from public, anon, authenticated;
revoke all on function public.ob_openrouter_codigo_do_motivo(text) from public, anon, authenticated;
revoke all on function public.ob_openrouter_alerts(timestamptz) from public, anon, authenticated;
grant execute on function public.ob_openrouter_saldo_limites() to service_role;
grant execute on function public.ob_openrouter_config_limites() to service_role;
grant execute on function public.ob_openrouter_sonda_limites() to service_role;
grant execute on function public.ob_openrouter_alvo(text, text, text, uuid) to service_role;
grant execute on function public.ob_openrouter_codigo_do_motivo(text) to service_role;
grant execute on function public.ob_openrouter_alerts(timestamptz) to service_role;

-- -----------------------------------------------------------------------------
-- 2) Detector: a peça 20 entra antes do ramo 19; as 17 de antes ficam byte a byte
-- -----------------------------------------------------------------------------
do $ramo20$
declare
  c_sig       constant regprocedure := 'public.ob_engine_alerts()'::regprocedure;
  c_md5_antes constant text := '95932fce92c9a1451dd9ed998cc3263b';
  c_ancora    constant text := $a20$
  union all
  -- =========================================================================
  -- 19) COLD CALL$a20$;
  c_novo      constant text := $n20$
  union all
  -- =========================================================================
  -- 20) OPENROUTER - saldo da conta, falha de configuracao da conta/chave/modelo e sonda de saldo parada - NOTIFICA
  --     condicoes em ob_openrouter_alerts() (tarefa 13.0 de prd-alertas-acionaveis, 13.6), que nunca lanca
  select o.alert_key, o.severity, o.title, o.detail, o.notify from public.ob_openrouter_alerts() o
  union all
  -- =========================================================================
  -- 19) COLD CALL$n20$;
  v_src   text;
  v_novo  text;
  v_def   text;
  v_attr  text;
  v_antes text[];
  v_dep   text[];
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p where p.oid = c_sig;
  if md5(v_src) is distinct from c_md5_antes then
    raise exception 'ob_engine_alerts mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if (length(v_src) - length(replace(v_src, c_ancora, ''))) / length(c_ancora) <> 1 then
    raise exception 'ob_engine_alerts: âncora do ramo 19 não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_ancora, c_novo);
  if (length(v_novo) - length(replace(v_novo, c_novo, ''))) / length(c_novo) <> 1 then
    raise exception 'ob_engine_alerts: trecho novo repetido: patch abortado';
  end if;
  if md5(replace(v_novo, c_novo, c_ancora)) <> c_md5_antes then
    raise exception 'ob_engine_alerts: prova reversa falhou: patch abortado';
  end if;
  v_antes := string_to_array(v_src,  E'\n  union all\n');
  v_dep   := string_to_array(v_novo, E'\n  union all\n');
  if cardinality(v_antes) <> 17 or cardinality(v_dep) <> 18 then
    raise exception 'ob_engine_alerts: % / % peças (esperado 17 / 18): patch abortado', cardinality(v_antes), cardinality(v_dep);
  end if;
  for i in 1 .. 16 loop
    if v_antes[i] is distinct from v_dep[i] then
      raise exception 'ob_engine_alerts: a peça % mudou: patch abortado', i;
    end if;
  end loop;
  if v_antes[17] is distinct from v_dep[18] or strpos(v_dep[17] || chr(10), '20) OPENROUTER') = 0 then
    raise exception 'ob_engine_alerts: o ramo 19 mudou ou a peça 17 não é a nova: patch abortado';
  end if;
  v_def := pg_get_functiondef(c_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'ob_engine_alerts: corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> md5(v_novo) then
    raise exception 'ob_engine_alerts: o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_sig) is distinct from v_attr then
    raise exception 'ob_engine_alerts: atributos ou grants mudaram';
  end if;
  raise warning 'alertas_14c: ob_engine_alerts % -> % (peça 20, OpenRouter)', c_md5_antes, md5(v_novo);
end;
$ramo20$;

-- -----------------------------------------------------------------------------
-- 3) Motivo: três ramos novos antes do "else" final
-- -----------------------------------------------------------------------------
do $motivo$
declare
  c_sig       constant regprocedure := 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure;
  c_md5_antes constant text := '87741e39937b6609fecb35706c893bfd';
  c_ancora    constant text := $am$

    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then$am$;
  c_ramos     constant text := $rm$

    -- tarefa 13.0 (OpenRouter, alertas_14c): 🟢 só com prova depois da abertura
    elsif p_alert_key = 'openrouter_saldo' then
      declare
        v_or_antes numeric;
        v_or_ts    timestamptz;
        v_or_saldo numeric;
      begin
        -- recarga = uma leitura do saldo depois da abertura com mais crédito comprado (total_credits) que a última antes
        select s.total_credits into v_or_antes
          from ob_ia_saldo s
         where s.fonte = 'credits' and s.codigo = 'ok' and s.ts <= p_opened_at
         order by s.ts desc, s.id desc
         limit 1;
        select s.ts, s.saldo into v_or_ts, v_or_saldo
          from ob_ia_saldo s
         where s.fonte = 'credits' and s.codigo = 'ok' and s.ts > p_opened_at
           and s.total_credits > v_or_antes
         order by s.ts, s.id
         limit 1;
        if v_or_ts is not null then
          classe := 'resolvido';
          motivo := format('Houve recarga no OpenRouter: o saldo passou a US$ %s (leitura de %s UTC).',
                           public.ob_alert_num_texto(v_or_saldo, 2), to_char(v_or_ts at time zone 'UTC', 'DD/MM "às" HH24:MI'));
        else
          select s.ts, s.saldo into v_or_ts, v_or_saldo
            from ob_ia_saldo s
           where s.fonte = 'credits' and s.codigo = 'ok' and s.ts > p_opened_at
           order by s.ts desc, s.id desc
           limit 1;
          classe := 'encerrado';
          motivo := case when v_or_ts is null
                         then 'Encerrado sem prova de solução: a sonda não leu o saldo desde o aviso.'
                         else format('Encerrado sem recarga: o saldo é US$ %s (leitura de %s UTC) e o ritmo de gasto ficou abaixo do limite do aviso.',
                                     public.ob_alert_num_texto(v_or_saldo, 2), to_char(v_or_ts at time zone 'UTC', 'DD/MM "às" HH24:MI')) end;
        end if;
      end;

    elsif v_familia = 'openrouter_config' then
      declare
        v_or_janela integer;
        v_or_alvos  integer;
        v_or_ok     integer;
      begin
        select l.horas_janela into v_or_janela from public.ob_openrouter_config_limites() l;
        -- cada alvo que estava com a falha pendente na abertura (sem ok do mesmo alvo entre a falha e a abertura) ou
        -- que falhou enquanto o aviso esteve aberto; voltou = chamada ok do mesmo alvo depois da abertura e da última
        -- falha dele
        with f as (
          select public.ob_openrouter_alvo(c.codigo, c.edge, c.modelo, c.ref_id) as alvo, c.edge, max(c.ts) as ultima
            from ob_ia_chamadas c
           where c.natureza = 'configuracao'
             and c.codigo = v_resto
             and c.ts > p_opened_at - make_interval(hours => v_or_janela)
             and not exists (
                   select 1 from ob_ia_chamadas o
                    where o.edge = c.edge and o.codigo = 'ok' and o.ts > c.ts and o.ts <= p_opened_at
                      and public.ob_openrouter_alvo(c.codigo, o.edge, o.modelo, o.ref_id)
                          = public.ob_openrouter_alvo(c.codigo, c.edge, c.modelo, c.ref_id))
           group by 1, 2
        )
        select count(*)::int,
               (count(*) filter (where exists (
                  select 1 from ob_ia_chamadas o
                   where o.edge = f.edge and o.codigo = 'ok' and o.ts > greatest(f.ultima, p_opened_at)
                     and public.ob_openrouter_alvo(v_resto, o.edge, o.modelo, o.ref_id) = f.alvo)))::int
          into v_or_alvos, v_or_ok
          from f;
        if v_or_alvos > 0 and v_or_ok = v_or_alvos then
          classe := 'resolvido';
          motivo := case v_resto
                      when 'modelo_indisponivel' then 'O modelo voltou a responder: uma chamada da mesma função com o mesmo modelo deu certo depois do aviso.'
                      when 'pedido_recusado'     then 'A mensagem recusada foi escrita depois do aviso.'
                      else 'O OpenRouter voltou a responder: uma chamada da mesma função deu certo depois do aviso.' end;
        elsif v_or_ok > 0 then
          classe := 'encerrado';
          motivo := format('Encerrado sem prova completa: %s de %s ponto(s) com a falha voltaram a funcionar depois do aviso; nos outros, a falha saiu da janela de %s h sem nenhuma chamada dar certo.',
                           v_or_ok, v_or_alvos, v_or_janela);
        else
          classe := 'encerrado';
          motivo := format('Encerrado sem prova de solução: nenhuma chamada deu certo depois do aviso; a falha só saiu da janela de %s h. Se ainda há mensagem esperando, conferir o que o aviso pedia.',
                           v_or_janela);
        end if;
      end;

    elsif p_alert_key = 'openrouter_sonda_parada' then
      select min(s.ts) into v_quando
        from ob_ia_saldo s
       where s.fonte = 'credits' and s.codigo = 'ok' and s.ts > p_opened_at;
      if v_quando is not null then
        classe := 'resolvido';
        motivo := format('A sonda voltou a ler o saldo da conta (%s UTC).', to_char(v_quando at time zone 'UTC', 'DD/MM "às" HH24:MI'));
      elsif exists (select 1 from ob_ia_saldo s where s.codigo = 'ok' and s.ts > p_opened_at) then
        classe := 'encerrado';
        motivo := 'A sonda voltou a responder, mas só com o limite da chave: o saldo da conta segue sem leitura.';
      else
        classe := 'encerrado';
        motivo := 'Encerrado sem prova de solução: nenhuma leitura boa da sonda desde o aviso.';
      end if;$rm$;
  v_src  text;
  v_novo text;
  v_def  text;
  v_attr text;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p where p.oid = c_sig;
  if md5(v_src) is distinct from c_md5_antes then
    raise exception 'ob_alert_motivo mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if (length(v_src) - length(replace(v_src, c_ancora, ''))) / length(c_ancora) <> 1 then
    raise exception 'ob_alert_motivo: âncora do else final não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_ancora, c_ramos || c_ancora);
  if (length(v_novo) - length(replace(v_novo, c_ramos, ''))) / length(c_ramos) <> 1 then
    raise exception 'ob_alert_motivo: trecho novo repetido: patch abortado';
  end if;
  if md5(replace(v_novo, c_ramos, '')) <> c_md5_antes then
    raise exception 'ob_alert_motivo: prova reversa falhou: patch abortado';
  end if;
  v_def := pg_get_functiondef(c_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'ob_alert_motivo: corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> md5(v_novo) then
    raise exception 'ob_alert_motivo: o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_sig) is distinct from v_attr then
    raise exception 'ob_alert_motivo: atributos ou grants mudaram';
  end if;
  raise warning 'alertas_14c: ob_alert_motivo % -> % (ramos openrouter_*)', c_md5_antes, md5(v_novo);
end;
$motivo$;

-- -----------------------------------------------------------------------------
-- 4) Conferência: o resto do motor intocado
-- -----------------------------------------------------------------------------
do $confere$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c'),
      ('public.ob_alert_reconcile_v2(text)', '10357d91ae8b5f1f643e004e30cdfbba'),
      ('public.ob_alert_digest(integer)', 'd4773d05d7f3ffcc0d825d4a0d4c3247'),
      ('public.ob_ia_natureza(text)', 'f66a506dbb610dc6a0c0a192d901ef65'),
      ('public.ob_ia_codigo_conta(text)', 'cdb23a62c2735263eef363e111016b0c')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_14c: % mudou durante a migração', r.f;
    end if;
  end loop;
  if (select p.proacl::text from pg_proc p where p.oid = 'public.ob_openrouter_alerts(timestamptz)'::regprocedure)
       is distinct from '{postgres=X/postgres,service_role=X/postgres}' then
    raise exception 'alertas_14c: grants de ob_openrouter_alerts diferentes do esperado';
  end if;
end;
$confere$;
