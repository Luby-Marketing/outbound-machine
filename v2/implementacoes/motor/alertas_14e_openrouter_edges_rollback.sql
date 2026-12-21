-- =============================================================================
-- alertas_14e_openrouter_edges_rollback.sql  |  desfaz a 14e (sem apagar objetos: o apply_migration recusa DROP).
-- Parte do estado da 14e: ob_openrouter_alerts af7f7d479771fa11306dc7e599f2c50b, ob_alert_motivo 732c54d2a5cac5bc38d126b29170ff5f,
-- ob_openrouter_alvo_prova f1fae8ef38dd2d6c5346587e0f94586b. Devolve: alerts 5a6ce627 (seção 2 da 14d), motivo e502bb7d (ramo da
-- 14d), alvo_prova ab951da5 (corpo da 14d); tira o EXECUTE de service_role das três funções novas (ficam só postgres).
-- O detector não muda (b6a79aac). ⚠️ Aplicado com um aviso openrouter_config aberto, a rodada seguinte pode fechá-lo ou
-- reabri-lo pela regra da 14d (o fechamento volta a ser por edge) e POSTAR no Discord.
-- =============================================================================
do $guarda$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_alvo_prova(text, text, text, text)'::regprocedure)
     is distinct from 'f1fae8ef38dd2d6c5346587e0f94586b' then
    raise exception 'rollback 14e: ob_openrouter_alvo_prova não é a da 14e: abortado';
  end if;
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure) is distinct from 'b6a79aace867cd33bf609561284f8f02' then
    raise exception 'rollback 14e: detector mudou: abortado';
  end if;
end;
$guarda$;

do $ale14r$
declare
  c_sig       constant regprocedure := 'public.ob_openrouter_alerts(timestamptz)'::regprocedure;
  c_md5_antes constant text := 'af7f7d479771fa11306dc7e599f2c50b';
  c_velho     constant text := $vale14r$  -- 2) openrouter_config:<código> -----------------------------------------------------------------------------------
  --    pendente = falha de configuração dos últimos dias_espera sem ok do mesmo alvo depois dela (último ok por alvo,
  --    calculado uma vez: M1). Abre com falha pendente recente (horas_janela) ou, sem ela, com mensagem esperando (M2).
  --    pedido_recusado: só com pessoas_minimas_recusa pessoas distintas recentes (MI4).
  --    14e (review B2): falha da CONTA tem a conta inteira como alvo (ok de qualquer edge prova que voltou:
  --    ob_openrouter_alvo_prova = 'conta'); recusa das triagens de post de terceiro fica fora
  --    (ob_openrouter_recusa_conta); ref_id nulo não é pessoa; o efeito e o "quando fecha" por edge
  --    (ob_openrouter_efeito).
  begin
    select l.horas_janela, l.dias_espera, l.pessoas_minimas_recusa into v_janela, v_dias_espera, v_min_pessoas
      from public.ob_openrouter_config_limites() l;
    for r in
      with f as materialized (
        select c.id, c.ts, c.edge, c.modelo, c.acao, c.http, c.codigo, c.ref_id,
               public.ob_openrouter_alvo_prova(c.codigo, c.edge, c.modelo, c.acao) as alvo
          from ob_ia_chamadas c
         where c.natureza = 'configuracao'
           and (c.codigo <> 'pedido_recusado' or public.ob_openrouter_recusa_conta(c.edge))
           and c.ts > p_agora - make_interval(days => v_dias_espera)
           and c.ts <= p_agora
      ), oks as materialized (
        select o.edge, o.modelo, o.acao, max(o.ts) as ultimo
          from ob_ia_chamadas o
         where o.codigo = 'ok'
           and (o.edge = any (array(select distinct f.edge from f))
                or exists (select 1 from f where public.ob_openrouter_prova_global(f.codigo)))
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
             (count(distinct p.ref_id) filter (where p.recente))::int as pessoas,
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
             string_agg(distinct coalesce(p.http::text, 'sem resposta'), ', ') as https,
             string_agg(distinct public.ob_openrouter_efeito(p.edge, p.codigo), E'\n'
                        order by public.ob_openrouter_efeito(p.edge, p.codigo)) as efeitos,
             bool_or(p.edge in ('gen-li-copy', 'gen-email-copy')) as tem_copy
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
            || E'\n' || r.efeitos
            || E'\n' || 'O que fazer: rever o prompt da campanha e, se ele estiver certo, trocar o modelo.'
            || E'\n' || 'O aviso fecha como resolvido quando uma chamada do mesmo prompt der certo depois dele.'
          else
            format('%s: primeira falha em %s UTC, %s chamada(s) com falha desde então e nenhuma deu certo depois (código %s, HTTP %s).',
                   r.onde, to_char(r.primeira at time zone 'UTC', 'DD/MM "às" HH24:MI'), r.n, r.codigo, r.https)
            || case when r.n_recente = 0
                    then format(' A última tentativa foi em %s UTC: desde então ninguém chamou o OpenRouter (sem envio agendado, por exemplo no fim de semana), e o aviso segue aberto porque há mensagem esperando.',
                                to_char(r.ultima at time zone 'UTC', 'DD/MM "às" HH24:MI'))
                    else '' end
            || case when r.tem_copy or v_li + v_em > 0
                    then E'\n' || case when v_li + v_em = 0
                                        then 'Nenhuma mensagem marcada como esperando por isso agora.'
                                        else format('Esperando por isso agora: %s mensagem(ns) de LinkedIn e %s e-mail(s).', v_li, v_em) end
                    else '' end
            || E'\n' || 'Enquanto isso:' || E'\n' || r.efeitos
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
                 else 'O aviso fecha como resolvido quando qualquer chamada do motor ao OpenRouter der certo depois da última falha, de qualquer função (prova de que a conta voltou); se uma função falhar de novo depois disso, ele reabre. Sem nenhuma chamada, só fecha quando não houver mais mensagem esperando por esse motivo nem falha nas últimas 24 h.' end
          end,
        'notify', true);
    end loop;
  exception when others then
    v_falhas := v_falhas || ('configuração: ' || sqlstate || ' ' || left(sqlerrm, 120));
  end;

$vale14r$;
  c_novo      constant text := $nale14r$  -- 2) openrouter_config:<código> -----------------------------------------------------------------------------------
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

$nale14r$;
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
    raise exception 'rollback 14e: ob_openrouter_alerts (seção 2, volta) mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if (length(v_src) - length(replace(v_src, c_velho, ''))) / length(c_velho) <> 1 then
    raise exception 'rollback 14e: ob_openrouter_alerts (seção 2, volta): o trecho de partida não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_velho, c_novo);
  if (length(v_novo) - length(replace(v_novo, c_novo, ''))) / length(c_novo) <> 1 then
    raise exception 'rollback 14e: ob_openrouter_alerts (seção 2, volta): trecho novo repetido: patch abortado';
  end if;
  if md5(replace(v_novo, c_novo, c_velho)) <> c_md5_antes then
    raise exception 'rollback 14e: ob_openrouter_alerts (seção 2, volta): prova reversa falhou: patch abortado';
  end if;
  v_def := pg_get_functiondef(c_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'rollback 14e: ob_openrouter_alerts (seção 2, volta): corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> md5(v_novo) then
    raise exception 'rollback 14e: ob_openrouter_alerts (seção 2, volta): o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_sig) is distinct from v_attr then
    raise exception 'rollback 14e: ob_openrouter_alerts (seção 2, volta): atributos ou grants mudaram';
  end if;
  raise warning 'rollback 14e: ob_openrouter_alerts (seção 2, volta) % -> %', c_md5_antes, md5(v_novo);
end;
$ale14r$;

do $mot14r$
declare
  c_sig       constant regprocedure := 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure;
  c_md5_antes constant text := '732c54d2a5cac5bc38d126b29170ff5f';
  c_velho     constant text := $vmot14r$    elsif v_familia = 'openrouter_config' then
      -- 14d (review B1): M1 último ok por alvo, calculado uma vez; M2 olha os dias_espera; MI4 alvo do pedido = prompt
      -- 14e (review B2): falha da conta = alvo 'conta' (ok de qualquer edge); recusa de triagem de post fora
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
             and (v_resto <> 'pedido_recusado' or public.ob_openrouter_recusa_conta(c.edge))
             and c.ts > p_opened_at - make_interval(days => v_or_dias)
        ), oks as materialized (
          select o.edge, o.modelo, o.acao, max(o.ts) filter (where o.ts <= p_opened_at) as ultimo_antes, max(o.ts) as ultimo
            from ob_ia_chamadas o
           where o.codigo = 'ok'
             and (o.edge = any (array(select distinct f.edge from f)) or public.ob_openrouter_prova_global(v_resto))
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
                      else 'O OpenRouter voltou a responder: uma chamada do motor deu certo depois do aviso e da última falha (de qualquer função: a conta voltou).' end;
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
      end;$vmot14r$;
  c_novo      constant text := $nmot14r$    elsif v_familia = 'openrouter_config' then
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
      end;$nmot14r$;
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
    raise exception 'rollback 14e: ob_alert_motivo (volta) mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if (length(v_src) - length(replace(v_src, c_velho, ''))) / length(c_velho) <> 1 then
    raise exception 'rollback 14e: ob_alert_motivo (volta): o trecho de partida não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_velho, c_novo);
  if (length(v_novo) - length(replace(v_novo, c_novo, ''))) / length(c_novo) <> 1 then
    raise exception 'rollback 14e: ob_alert_motivo (volta): trecho novo repetido: patch abortado';
  end if;
  if md5(replace(v_novo, c_novo, c_velho)) <> c_md5_antes then
    raise exception 'rollback 14e: ob_alert_motivo (volta): prova reversa falhou: patch abortado';
  end if;
  v_def := pg_get_functiondef(c_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'rollback 14e: ob_alert_motivo (volta): corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> md5(v_novo) then
    raise exception 'rollback 14e: ob_alert_motivo (volta): o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_sig) is distinct from v_attr then
    raise exception 'rollback 14e: ob_alert_motivo (volta): atributos ou grants mudaram';
  end if;
  raise warning 'rollback 14e: ob_alert_motivo (volta) % -> %', c_md5_antes, md5(v_novo);
end;
$mot14r$;

create or replace function public.ob_openrouter_alvo_prova(p_codigo text, p_edge text, p_modelo text, p_acao text)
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

revoke all on function public.ob_openrouter_prova_global(text) from service_role;
revoke all on function public.ob_openrouter_recusa_conta(text) from service_role;
revoke all on function public.ob_openrouter_efeito(text, text) from service_role;

do $confere$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_alerts(timestamptz)'::regprocedure) <> '5a6ce627cfd23a7862798f6d2acebe54'
     or (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure) <> 'e502bb7d8ce6b633f9ad4817886b3f8a'
     or (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_openrouter_alvo_prova(text, text, text, text)'::regprocedure) <> 'ab951da5a2b3f0b1fb1a31101d6a0473'
     or (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure) <> 'b6a79aace867cd33bf609561284f8f02' then
    raise exception 'rollback 14e: estado final não é o da 14d';
  end if;
  raise warning 'rollback 14e: alerts 5a6ce627, motivo e502bb7d, alvo_prova ab951da5, detector b6a79aac';
end;
$confere$;
