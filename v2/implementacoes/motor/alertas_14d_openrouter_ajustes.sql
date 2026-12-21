-- =============================================================================
-- alertas_14d_openrouter_ajustes.sql  |  tarefa 13.0 de prd-alertas-acionaveis: os ajustes da review da etapa B1
-- (13_task_review.md, seção "Review da etapa B1"). Parte do estado da 14c (migração 20261221182055):
--   ob_engine_alerts b6a79aac…, ob_alert_motivo 9bb1507c…, ob_openrouter_alerts f87f5fee….
--
-- O QUE MUDA
--   M1  custo: "resolvido depois" deixa de ser um not exists por falha (falhas × ok da edge, sem índice) e passa a ser o
--       último ok por alvo, calculado uma vez, só desde a falha mais antiga; índice parcial novo
--       ob_ia_chamadas_ok_edge_ts_idx (edge, ts) where codigo = 'ok'. No detector e no motivo.
--   M2  openrouter_config:<código> fica aberta enquanto houver mensagem esperando com aquele código (também sem_credito),
--       mesmo sem falha nas últimas 24 h (fim de semana: os ticks só rodam de segunda a sexta e não há chamada de prova).
--       Falha "pendente" = sem ok do mesmo alvo depois, nos últimos dias_espera (7). Fecha 🟢 com ok posterior; ⚪ só sem
--       ninguém esperando e sem falha recente. A contagem de quem espera vira ob_openrouter_esperando().
--   MI3 saldo: o 🔴 pelo ritmo de gasto só com pelo menos dias_minimos_vermelho (3) dias de leituras; antes disso, o piso
--       de US$ 5 e o 🟡 de 7 dias.
--   MI4 pedido_recusado: conta PESSOAS (ref_id distintos), abre só a partir de pessoas_minimas_recusa (2) nas últimas 24 h,
--       texto de recusa de conteúdo pelo provedor e "provavelmente o prompt"; o alvo da prova passa a ser o PROMPT (acao):
--       🟢 com um ok posterior do mesmo prompt na mesma edge (ob_openrouter_alvo_prova).
-- Limites com coluna nova: as funções da 14c são renomeadas para *_14c (o apply_migration recusa DROP) e recriadas.
-- O detector NÃO muda (a peça 20 só chama ob_openrouter_alerts); o motivo muda por patch âncora-aborta só no ramo
-- openrouter_config. ob_tick, ob_alert_reconcile_v2, ob_alert_digest, edges, crons, campanhas: intocados.
-- ROLLBACK: motor/alertas_14d_openrouter_ajustes_rollback.sql.
-- =============================================================================

-- 0) Guarda --------------------------------------------------------------------------------------------------------
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_engine_alerts()', 'b6a79aace867cd33bf609561284f8f02'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '9bb1507c18ce91b1462308784859aa86'),
      ('public.ob_openrouter_alerts(timestamptz)', 'f87f5fee324b3bd04356a64b49d13ce6'),
      ('public.ob_openrouter_saldo_limites()', '7c24b8ac52f7239c24b932c579f027ea'),
      ('public.ob_openrouter_config_limites()', '8389ce5628f1dc01000d6fe5ae3f88b3'),
      ('public.ob_openrouter_codigo_do_motivo(text)', '72cfc5fae7268f72e0bec0d07f11e266'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c'),
      ('public.ob_alert_reconcile_v2(text)', '10357d91ae8b5f1f643e004e30cdfbba'),
      ('public.ob_alert_digest(integer)', 'd4773d05d7f3ffcc0d825d4a0d4c3247')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_14d: % mudou (esperado %): migração abortada', r.f, r.m;
    end if;
  end loop;
  if to_regprocedure('public.ob_openrouter_saldo_limites_14c()') is not null
     or to_regprocedure('public.ob_openrouter_alvo_prova(text, text, text, text)') is not null then
    raise exception 'alertas_14d: já aplicada: abortada';
  end if;
end;
$guarda$;

-- 1) Índice e limites ----------------------------------------------------------------------------------------------
create index ob_ia_chamadas_ok_edge_ts_idx on public.ob_ia_chamadas (edge, ts) where codigo = 'ok';

alter function public.ob_openrouter_saldo_limites() rename to ob_openrouter_saldo_limites_14c;
alter function public.ob_openrouter_config_limites() rename to ob_openrouter_config_limites_14c;
revoke all on function public.ob_openrouter_saldo_limites_14c() from service_role;
revoke all on function public.ob_openrouter_config_limites_14c() from service_role;

create function public.ob_openrouter_saldo_limites()
 returns table(dias_amarelo numeric, dias_vermelho numeric, piso_usd numeric, horas_minimas integer, dias_janela integer,
               dias_minimos_vermelho numeric)
 language sql
 immutable
 set search_path to ''
as $$
  -- K13.1 (21/12/2026): 🟡 abaixo de 7 dias de consumo; 🔴 abaixo de 2 dias ou de US$ 5. O ritmo sai das leituras da
  -- sonda dos 7 dias até a última; com menos de 24 h delas, vale só o piso. Review B1 (MI3): o 🔴 PELO RITMO só com 3
  -- dias ou mais de leituras (uma rajada de outra chave no começo do histórico dava 🔴); o piso vale sempre.
  select 7::numeric, 2::numeric, 5::numeric, 24, 7, 3::numeric
$$;

create function public.ob_openrouter_config_limites()
 returns table(horas_janela integer, dias_espera integer, pessoas_minimas_recusa integer)
 language sql
 immutable
 set search_path to ''
as $$
  -- horas_janela: falha "recente" (abre a chave sozinha). dias_espera (review B1, M2): uma falha sem ok depois, mais velha
  -- que isso, mantém a chave aberta se ainda houver mensagem esperando com o código. pessoas_minimas_recusa (MI4): o
  -- pedido_recusado só abre com pelo menos 2 pessoas distintas nas últimas horas_janela.
  select 24, 7, 2
$$;

create function public.ob_openrouter_alvo_prova(p_codigo text, p_edge text, p_modelo text, p_acao text)
 returns text
 language sql
 immutable
 set search_path to ''
as $$
  -- o que precisa dar certo depois da falha para ela contar como resolvida: a edge (falha da conta, mesma regra do freio),
  -- a edge + o modelo (modelo_indisponivel), a edge + o PROMPT (pedido_recusado: review B1, MI4 - o 🟢 por pessoa era
  -- inalcançável, porque quem foi recusada vai a erro e não é escrita de novo)
  select case p_codigo
           when 'modelo_indisponivel' then p_edge || ' · ' || coalesce(p_modelo, '?')
           when 'pedido_recusado'     then p_edge || ' · ' || coalesce(p_acao, '?')
           else p_edge
         end
$$;

create function public.ob_openrouter_esperando()
 returns table(codigo text, linkedin integer, email integer)
 language sql
 stable
 security definer
 set search_path to 'public'
as $$
  -- quem espera agora por causa de cada código: o motivo que gen-li-copy / gen-email-copy gravam ("gen_copy: [adiado, ]
  -- openrouter <código> (...)"). LinkedIn: passo 'failed' de matrícula viva; e-mail: 'awaiting_copy'. ⚠️ email_outbox não
  -- tem índice para isso (~12 mil blocos: 0,2 s com cache, ~1,2 s frio); só é lida quando há falha de configuração
  -- pendente nos últimos 7 dias.
  with li as (
    select public.ob_openrouter_codigo_do_motivo(s.error_reason) as codigo, count(*)::int as n
      from li_outbox_steps s
      join li_outbox lo on lo.id = s.outbox_id
      join ob_enrollments e on e.id = lo.ob_enrollment_id
     where s.status = 'failed'
       and s.error_reason like 'gen\_copy: %openrouter %'
       and e.status in ('active', 'waiting')
     group by 1
  ), em as (
    select public.ob_openrouter_codigo_do_motivo(eo.error_message) as codigo, count(*)::int as n
      from email_outbox eo
     where eo.status = 'awaiting_copy'
       and eo.error_message like 'gen\_copy: %openrouter %'
     group by 1
  )
  select coalesce(li.codigo, em.codigo), coalesce(li.n, 0), coalesce(em.n, 0)
    from li full join em on em.codigo = li.codigo
   where coalesce(li.codigo, em.codigo) is not null
$$;

-- 2) A checagem (função desta tarefa; troca guardada pelo md5 da 0) ------------------------------------------------
create or replace function public.ob_openrouter_alerts(p_agora timestamptz default now())
 returns table(alert_key text, severity text, title text, detail text, notify boolean)
 language plpgsql
 stable
 security definer
 set search_path to 'public'
as $function$
declare
  v_saida       jsonb := '[]'::jsonb;
  v_falhas      text[] := '{}';
  -- saldo
  v_lim         record;
  v_s_ts        timestamptz;
  v_s_saldo     numeric;
  v_gasto       numeric;
  v_span        numeric;
  v_por_dia     numeric;
  v_dias        numeric;
  v_sev         text;
  -- configuração
  v_janela      integer;
  v_dias_espera integer;
  v_min_pessoas integer;
  r             record;
  v_esp         jsonb;
  v_li          integer;
  v_em          integer;
  -- sonda
  v_h           integer;
  v_n           integer;
  v_ok          timestamptz;
  v_ok_cred     timestamptz;
  v_ult         timestamptz;
  v_k           integer;
  v_k_erro      integer;
  v_codigos     text;
  v_parada      boolean;
  v_sem_saldo   boolean;
  v_seguidos    boolean;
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
      v_sev := case when v_s_saldo < v_lim.piso_usd
                      or (v_dias < v_lim.dias_vermelho and v_span >= v_lim.dias_minimos_vermelho) then 'error'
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
                         || case when v_dias < v_lim.dias_vermelho and v_span < v_lim.dias_minimos_vermelho
                                 then format(' Com menos de %s dias de leituras, o ritmo ainda não abre vermelho (pode ser uma rajada de outra chave).',
                                             public.ob_alert_num_texto(v_lim.dias_minimos_vermelho, null))
                                 else '' end
                    when v_span * 24 < v_lim.horas_minimas
                    then format('Ainda não há %s h de leituras para medir o ritmo de gasto: vale só o piso de US$ %s.',
                                v_lim.horas_minimas, public.ob_alert_num_texto(v_lim.piso_usd, null))
                    else format('Sem gasto medido nos últimos %s dia(s): vale só o piso de US$ %s.',
                                public.ob_alert_num_texto(v_span, 1), public.ob_alert_num_texto(v_lim.piso_usd, null)) end
            || E'\n' || 'Quando o saldo acaba, a IA do motor para: as mensagens de LinkedIn e os e-mails escritos por IA ficam esperando (voltam sozinhos depois da recarga) e o engajamento com IA (comentários, triagem de posts) deixa de rodar.'
            || E'\n' || 'O que fazer: recarregar a conta em openrouter.ai, em Credits (Add credits). Vale ligar lá também a recarga automática.'
            || E'\n' || format('O aviso fica amarelo quando o saldo cobre menos de %s dias de consumo e vermelho abaixo de %s dias (com %s dias ou mais de leituras) ou de US$ %s. Fecha como resolvido quando a sonda de hora em hora registrar a recarga.',
                               public.ob_alert_num_texto(v_lim.dias_amarelo, null), public.ob_alert_num_texto(v_lim.dias_vermelho, null),
                               public.ob_alert_num_texto(v_lim.dias_minimos_vermelho, null), public.ob_alert_num_texto(v_lim.piso_usd, null)),
          'notify', true);
      end if;
    end if;
  exception when others then
    v_falhas := v_falhas || ('saldo: ' || sqlstate || ' ' || left(sqlerrm, 120));
  end;

  -- 2) openrouter_config:<código> -----------------------------------------------------------------------------------
  --    pendente = falha de configuração dos últimos dias_espera sem ok do mesmo alvo depois dela (último ok por alvo,
  --    calculado uma vez: M1). Abre com falha pendente recente (horas_janela) ou, sem ela, com mensagem esperando (M2).
  --    pedido_recusado: só com pessoas_minimas_recusa pessoas distintas recentes (MI4).
  begin
    select l.horas_janela, l.dias_espera, l.pessoas_minimas_recusa into v_janela, v_dias_espera, v_min_pessoas
      from public.ob_openrouter_config_limites() l;
    for r in
      with f as materialized (
        select c.id, c.ts, c.edge, c.modelo, c.acao, c.http, c.codigo, c.ref_id,
               public.ob_openrouter_alvo_prova(c.codigo, c.edge, c.modelo, c.acao) as alvo
          from ob_ia_chamadas c
         where c.natureza = 'configuracao'
           and c.ts > p_agora - make_interval(days => v_dias_espera)
           and c.ts <= p_agora
      ), oks as materialized (
        select o.edge, o.modelo, o.acao, max(o.ts) as ultimo
          from ob_ia_chamadas o
         where o.codigo = 'ok'
           and o.edge = any (array(select distinct f.edge from f))
           and o.ts > (select min(f.ts) from f)
           and o.ts <= p_agora
         group by 1, 2, 3
      ), ok_alvo as (
        select cs.codigo, public.ob_openrouter_alvo_prova(cs.codigo, k.edge, k.modelo, k.acao) as alvo,
               max(k.ultimo) as ultimo
          from (select distinct f.codigo from f) cs
          cross join oks k
         group by 1, 2
      ), pend as (
        select f.*, (f.ts > p_agora - make_interval(hours => v_janela)) as recente
          from f
          left join ok_alvo a on a.codigo = f.codigo and a.alvo = f.alvo
         where a.ultimo is null or a.ultimo <= f.ts
      )
      select p.codigo,
             min(p.ts) as primeira,
             max(p.ts) as ultima,
             count(*)::int as n,
             (count(*) filter (where p.recente))::int as n_recente,
             min(p.ts) filter (where p.recente) as primeira_recente,
             (count(distinct coalesce(p.ref_id::text, p.id::text)) filter (where p.recente))::int as pessoas,
             string_agg(distinct
               case p.edge
                 when 'gen-li-copy'         then 'mensagens do LinkedIn (gen-li-copy)'
                 when 'gen-email-copy'      then 'e-mails (gen-email-copy)'
                 when 'ob-profile-insights' then 'resumo do perfil (ob-profile-insights)'
                 when 'ob-li-engage'        then 'comentários no LinkedIn (ob-li-engage)'
                 when 'ob-eng-scan-posts'   then 'triagem de posts (ob-eng-scan-posts)'
                 when 'ob-cx-ai'            then 'campanha de conexões (ob-cx-ai)'
                 else 'função ' || p.edge end
               || ', modelo ' || coalesce(p.modelo, 'não informado'), '; ') as onde,
             string_agg(distinct coalesce(p.acao, 'não informado'), ', ') filter (where p.recente) as prompts,
             string_agg(distinct coalesce(p.http::text, 'sem resposta'), ', ') as https
        from pend p
       group by p.codigo
       order by p.codigo
    loop
      if r.codigo = 'pedido_recusado' then
        continue when r.pessoas < v_min_pessoas;
      else
        if v_esp is null then
          select coalesce(jsonb_object_agg(e.codigo, jsonb_build_array(e.linkedin, e.email)), '{}'::jsonb) into v_esp
            from public.ob_openrouter_esperando() e;
        end if;
        v_li := coalesce((v_esp -> r.codigo ->> 0)::int, 0);
        v_em := coalesce((v_esp -> r.codigo ->> 1)::int, 0);
        continue when r.n_recente = 0 and v_li + v_em = 0;
      end if;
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
                   when 'pedido_recusado'     then 'OpenRouter recusando o pedido de várias pessoas'
                   else 'Falha de configuração no OpenRouter' end,
        'detail',
          case when r.codigo = 'pedido_recusado' then
            format('%s: o OpenRouter (ou o provedor do modelo) recusou o conteúdo do pedido de %s pessoa(s) nas últimas %s h, a primeira em %s UTC (prompt %s; código pedido_recusado, HTTP %s). É recusa de conteúdo, formato ou parâmetro pelo provedor, não falta de crédito nem de chave.',
                   r.onde, r.pessoas, v_janela, to_char(r.primeira_recente at time zone 'UTC', 'DD/MM "às" HH24:MI'),
                   r.prompts, r.https)
            || E'\n' || 'Com várias pessoas recusadas no mesmo prompt, o mais provável é o próprio prompt da campanha (as instruções ou os dados que ele envia) ou o modelo escolhido, não as pessoas.'
            || E'\n' || 'Cada recusa conta como tentativa da pessoa: passado o limite (6 no LinkedIn, 3 no e-mail), ela sai da cadência com erro.'
            || E'\n' || 'O que fazer: rever o prompt da campanha e, se ele estiver certo, trocar o modelo.'
            || E'\n' || 'O aviso fecha como resolvido quando uma chamada do mesmo prompt der certo depois dele.'
          else
            format('%s: primeira falha em %s UTC, %s chamada(s) com falha desde então e nenhuma deu certo depois (código %s, HTTP %s).',
                   r.onde, to_char(r.primeira at time zone 'UTC', 'DD/MM "às" HH24:MI'), r.n, r.codigo, r.https)
            || case when r.n_recente = 0
                    then format(' A última tentativa foi em %s UTC: desde então ninguém chamou o OpenRouter (sem envio agendado, por exemplo no fim de semana), e o aviso segue aberto porque há mensagem esperando.',
                                to_char(r.ultima at time zone 'UTC', 'DD/MM "às" HH24:MI'))
                    else '' end
            || E'\n' || case when v_li + v_em = 0
                             then 'Nenhuma mensagem marcada como esperando por isso agora.'
                             else format('Esperando por isso agora: %s mensagem(ns) de LinkedIn e %s e-mail(s).', v_li, v_em) end
            || E'\n' || 'Enquanto isso a IA não escreve essas mensagens: elas ficam esperando e voltam sozinhas quando o problema for resolvido; ninguém perde a mensagem por causa disso.'
            || E'\n' || 'O que fazer: ' || case r.codigo
                 when 'sem_credito'         then 'recarregar a conta em openrouter.ai, em Credits (Add credits).'
                 when 'limite_da_chave'     then 'em openrouter.ai, em Keys, aumentar ou tirar o limite de gasto da chave que o motor usa (a cadastrada como OPENROUTER_API_KEY no Supabase).'
                 when 'orcamento'           then 'em openrouter.ai, aumentar o orçamento de gasto da organização (ou do grupo de chaves) que vale para a chave do motor.'
                 when 'chave_recusada'      then 'gerar uma chave nova em openrouter.ai, em Keys, e trocar o valor de OPENROUTER_API_KEY no Supabase, em Edge Functions, Secrets (a chave atual foi desativada, apagada ou está errada).'
                 when 'modelo_indisponivel' then 'trocar o modelo no prompt da campanha por um que esteja disponível no OpenRouter: o modelo citado acima deixou de existir, não aceita o pedido ou está sem provedor agora.'
                 when 'secret_ausente'      then 'cadastrar a chave do OpenRouter como OPENROUTER_API_KEY no Supabase, em Edge Functions, Secrets.'
                 else 'procurar o código ' || r.codigo || ' no runbook dos alertas.' end
            || E'\n' || case r.codigo
                 when 'modelo_indisponivel' then 'O aviso fecha como resolvido quando uma chamada da mesma função com o mesmo modelo der certo depois dele; sem isso, só fecha quando não houver mais mensagem esperando por esse motivo nem falha nas últimas 24 h.'
                 else 'O aviso fecha como resolvido quando uma chamada da mesma função der certo depois dele; sem isso, só fecha quando não houver mais mensagem esperando por esse motivo nem falha nas últimas 24 h.' end
          end,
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

revoke all on function public.ob_openrouter_saldo_limites() from public, anon, authenticated;
revoke all on function public.ob_openrouter_config_limites() from public, anon, authenticated;
revoke all on function public.ob_openrouter_alvo_prova(text, text, text, text) from public, anon, authenticated;
revoke all on function public.ob_openrouter_esperando() from public, anon, authenticated;
grant execute on function public.ob_openrouter_saldo_limites() to service_role;
grant execute on function public.ob_openrouter_config_limites() to service_role;
grant execute on function public.ob_openrouter_alvo_prova(text, text, text, text) to service_role;
grant execute on function public.ob_openrouter_esperando() to service_role;

-- 3) Motivo: só o ramo openrouter_config, por patch âncora-aborta ------------------------------------------------
do $motivo$
declare
  c_sig       constant regprocedure := 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure;
  c_md5_antes constant text := '9bb1507c18ce91b1462308784859aa86';
  c_velho     constant text := $vm$    elsif v_familia = 'openrouter_config' then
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
      end;$vm$;
  c_novo      constant text := $nm$    elsif v_familia = 'openrouter_config' then
      -- 14d (review B1): M1 último ok por alvo, calculado uma vez; M2 olha os dias_espera; MI4 alvo do pedido = prompt
      declare
        v_or_dias   integer;
        v_or_janela integer;
        v_or_alvos  integer;
        v_or_ok     integer;
      begin
        select l.horas_janela, l.dias_espera into v_or_janela, v_or_dias from public.ob_openrouter_config_limites() l;
        -- alvos que estavam com a falha pendente na abertura (sem ok do alvo entre a falha e a abertura) ou que falharam
        -- com o aviso aberto; voltou = ok do mesmo alvo depois da abertura e da última falha dele
        with f as materialized (
          select public.ob_openrouter_alvo_prova(c.codigo, c.edge, c.modelo, c.acao) as alvo, c.edge, c.ts
            from ob_ia_chamadas c
           where c.natureza = 'configuracao'
             and c.codigo = v_resto
             and c.ts > p_opened_at - make_interval(days => v_or_dias)
        ), oks as materialized (
          select o.edge, o.modelo, o.acao, max(o.ts) filter (where o.ts <= p_opened_at) as ultimo_antes, max(o.ts) as ultimo
            from ob_ia_chamadas o
           where o.codigo = 'ok'
             and o.edge = any (array(select distinct f.edge from f))
             and o.ts > (select min(f.ts) from f)
           group by 1, 2, 3
        ), ok_alvo as (
          select public.ob_openrouter_alvo_prova(v_resto, k.edge, k.modelo, k.acao) as alvo,
                 max(k.ultimo_antes) as ultimo_antes, max(k.ultimo) as ultimo
            from oks k
           group by 1
        ), g as (
          select f.alvo, max(f.ts) as ultima
            from f
            left join ok_alvo a on a.alvo = f.alvo
           where f.ts > p_opened_at or a.ultimo_antes is null or a.ultimo_antes <= f.ts
           group by f.alvo
        )
        select count(*)::int, (count(*) filter (where a.ultimo > greatest(g.ultima, p_opened_at)))::int
          into v_or_alvos, v_or_ok
          from g
          left join ok_alvo a on a.alvo = g.alvo;
        if v_or_alvos > 0 and v_or_ok = v_or_alvos then
          classe := 'resolvido';
          motivo := case v_resto
                      when 'modelo_indisponivel' then 'O modelo voltou a responder: uma chamada da mesma função com o mesmo modelo deu certo depois do aviso.'
                      when 'pedido_recusado'     then 'Uma chamada do mesmo prompt deu certo depois do aviso: o provedor voltou a aceitar o pedido.'
                      else 'O OpenRouter voltou a responder: uma chamada da mesma função deu certo depois do aviso.' end;
        elsif v_or_ok > 0 then
          classe := 'encerrado';
          motivo := format('Encerrado sem prova completa: %s de %s ponto(s) com a falha voltaram a funcionar depois do aviso; nos outros, não há mais mensagem esperando por esse motivo nem falha nas últimas %s h.',
                           v_or_ok, v_or_alvos, v_or_janela);
        elsif v_resto = 'pedido_recusado' then
          classe := 'encerrado';
          motivo := format('Encerrado sem prova de solução: as recusas caíram abaixo do mínimo de pessoas nas últimas %s h e nenhuma chamada do mesmo prompt deu certo depois do aviso.',
                           v_or_janela);
        else
          classe := 'encerrado';
          motivo := format('Encerrado sem prova de solução: nenhuma chamada deu certo depois do aviso, e não há mais mensagem esperando por esse motivo nem falha nas últimas %s h (a cadência pode ter terminado ou a campanha ter sido pausada). Se o problema seguir, o aviso reabre na próxima tentativa.',
                           v_or_janela);
        end if;
      end;$nm$;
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
  if (length(v_src) - length(replace(v_src, c_velho, ''))) / length(c_velho) <> 1 then
    raise exception 'ob_alert_motivo: o ramo openrouter_config da 14c não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_velho, c_novo);
  if (length(v_novo) - length(replace(v_novo, c_novo, ''))) / length(c_novo) <> 1 then
    raise exception 'ob_alert_motivo: trecho novo repetido: patch abortado';
  end if;
  if md5(replace(v_novo, c_novo, c_velho)) <> c_md5_antes then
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
  raise warning 'alertas_14d: ob_alert_motivo % -> % (ramo openrouter_config)', c_md5_antes, md5(v_novo);
end;
$motivo$;

-- 4) Conferência ----------------------------------------------------------------------------------------------------
do $confere$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_engine_alerts()', 'b6a79aace867cd33bf609561284f8f02'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c'),
      ('public.ob_alert_reconcile_v2(text)', '10357d91ae8b5f1f643e004e30cdfbba'),
      ('public.ob_alert_digest(integer)', 'd4773d05d7f3ffcc0d825d4a0d4c3247')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_14d: % mudou durante a migração', r.f;
    end if;
  end loop;
  if (select string_agg(p.proacl::text, ' ' order by p.oid)
        from pg_proc p
       where p.oid in ('public.ob_openrouter_alerts(timestamptz)'::regprocedure,
                       'public.ob_openrouter_esperando()'::regprocedure,
                       'public.ob_openrouter_config_limites()'::regprocedure))
     is distinct from '{postgres=X/postgres,service_role=X/postgres} {postgres=X/postgres,service_role=X/postgres} {postgres=X/postgres,service_role=X/postgres}' then
    raise exception 'alertas_14d: grants diferentes do esperado';
  end if;
end;
$confere$;
