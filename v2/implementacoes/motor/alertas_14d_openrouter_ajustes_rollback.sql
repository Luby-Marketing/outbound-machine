-- =============================================================================
-- alertas_14d_openrouter_ajustes_rollback.sql  |  desfaz alertas_14d_openrouter_ajustes.sql (review da B1, tarefa 13.0)
--
-- Sem apagar objetos (o apply_migration do MCP recusa). Volta ao estado da 14c:
--   * ob_alert_motivo: troca o ramo openrouter_config da 14d pelo da 14c (patch âncora-aborta: md5 de partida
--     e502bb7d…, corpo 1 vez na definição, prova de chegada 9bb1507c…, atributos/ACL iguais);
--   * limites: as funções da 14d viram *_14d (sem EXECUTE para service_role) e as *_14c voltam aos nomes de antes;
--   * ob_openrouter_alerts: volta o corpo da 14c (f87f5fee…, conferido);
--   * ob_openrouter_alvo_prova e ob_openrouter_esperando ficam, sem EXECUTE para service_role;
--   * o índice ob_ia_chamadas_ok_edge_ts_idx fica (inofensivo; para tirá-lo, só pelo SQL Editor).
-- O detector (b6a79aac…) não muda. Depois deste, alertas_14c_openrouter_alertas_rollback.sql desfaz a 14c.
-- ⚠️ Com um aviso openrouter_config:* aberto, a regra volta a ser a da 14c (janela de 24 h, pedido_recusado com 1 pessoa):
-- um aviso que só seguia aberto por haver mensagem esperando fecha ⚪ na rodada seguinte, e o fechamento vai ao Discord.
-- =============================================================================
do $rb$
declare
  c_mot       constant regprocedure := 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure;
  c_mot_novo  constant text := 'e502bb7d8ce6b633f9ad4817886b3f8a';
  c_mot_antes constant text := '9bb1507c18ce91b1462308784859aa86';
  c_ramo_14d  constant text := $nm$    elsif v_familia = 'openrouter_config' then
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
  c_ramo_14c  constant text := $vm$    elsif v_familia = 'openrouter_config' then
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
  v_src  text;
  v_novo text;
  v_def  text;
  v_attr text;
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure)
       is distinct from 'b6a79aace867cd33bf609561284f8f02'
     or (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_alerts(timestamptz)'::regprocedure)
       is distinct from '5a6ce627cfd23a7862798f6d2acebe54' then
    raise exception 'rollback 14d: o detector ou ob_openrouter_alerts não são os da 14d: abortado';
  end if;
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p where p.oid = c_mot;
  if md5(v_src) is distinct from c_mot_novo then
    raise exception 'rollback 14d: ob_alert_motivo não é o da 14d (md5 %): abortado', md5(v_src);
  end if;
  if (length(v_src) - length(replace(v_src, c_ramo_14d, ''))) / length(c_ramo_14d) <> 1 then
    raise exception 'rollback 14d: ramo da 14d não aparece 1 vez: abortado';
  end if;
  v_novo := replace(v_src, c_ramo_14d, c_ramo_14c);
  if md5(v_novo) <> c_mot_antes then
    raise exception 'rollback 14d: o motivo não volta a % (deu %): abortado', c_mot_antes, md5(v_novo);
  end if;
  v_def := pg_get_functiondef(c_mot);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'rollback 14d: corpo do motivo não encontrado 1 vez na definição: abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_mot) <> c_mot_antes then
    raise exception 'rollback 14d: o motivo gravado não é o da 14c';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_mot) is distinct from v_attr then
    raise exception 'rollback 14d: atributos ou grants do motivo mudaram';
  end if;
end;
$rb$;

alter function public.ob_openrouter_saldo_limites() rename to ob_openrouter_saldo_limites_14d;
alter function public.ob_openrouter_config_limites() rename to ob_openrouter_config_limites_14d;
alter function public.ob_openrouter_saldo_limites_14c() rename to ob_openrouter_saldo_limites;
alter function public.ob_openrouter_config_limites_14c() rename to ob_openrouter_config_limites;
grant execute on function public.ob_openrouter_saldo_limites() to service_role;
grant execute on function public.ob_openrouter_config_limites() to service_role;
revoke execute on function public.ob_openrouter_saldo_limites_14d() from service_role;
revoke execute on function public.ob_openrouter_config_limites_14d() from service_role;
revoke execute on function public.ob_openrouter_alvo_prova(text, text, text, text) from service_role;
revoke execute on function public.ob_openrouter_esperando() from service_role;

-- o corpo da 14c, copiado de alertas_14c_openrouter_alertas.sql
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

do $confere$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_alerts(timestamptz)'::regprocedure)
       <> 'f87f5fee324b3bd04356a64b49d13ce6'
     or (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_saldo_limites()'::regprocedure)
       <> '7c24b8ac52f7239c24b932c579f027ea'
     or (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_config_limites()'::regprocedure)
       <> '8389ce5628f1dc01000d6fe5ae3f88b3'
     or (select format('%s %s %s', p.provolatile, p.prosecdef, p.proacl) from pg_proc p
          where p.oid = 'public.ob_openrouter_alerts(timestamptz)'::regprocedure)
       <> 's t {postgres=X/postgres,service_role=X/postgres}' then
    raise exception 'rollback 14d: estado da 14c não restaurado';
  end if;
  raise warning 'rollback 14d: motivo e502bb7d -> 9bb1507c, ob_openrouter_alerts 5a6ce627 -> f87f5fee, limites da 14c de volta';
end;
$confere$;
