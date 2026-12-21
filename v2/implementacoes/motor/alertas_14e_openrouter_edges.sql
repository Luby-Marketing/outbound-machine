-- =============================================================================
-- alertas_14e_openrouter_edges.sql  |  tarefa 13.0 de prd-alertas-acionaveis: os ajustes da review da etapa B2
-- (13_task_review.md, "Review da etapa B2", M1) e as três decisões de 21/12 (decididas por Claude, revisáveis pela
-- Karime). Parte do estado da 14d (migração 20261221190749): ob_engine_alerts b6a79aac…, ob_alert_motivo e502bb7d…,
-- ob_openrouter_alerts 5a6ce627…, ob_openrouter_alvo_prova ab951da5….
--
-- O QUE MUDA (o aviso openrouter_config passou a ouvir ob-profile-insights, ob-eng-scan-posts, ob-li-engage e ob-cx-ai)
--   D1  fechamento: falha da CONTA (sem_credito, limite_da_chave, orcamento, chave_recusada, secret_ausente) se resolve
--       com um ok de QUALQUER edge depois da última falha (prova de que a conta voltou); se a edge falhar de novo, reabre.
--       modelo_indisponivel segue por edge + modelo; pedido_recusado por edge + prompt. ob_openrouter_alvo_prova devolve
--       'conta' para as da conta (ob_openrouter_prova_global), e o "último ok" deixa de se limitar às edges com falha.
--   D2  pedido_recusado das triagens (ob-eng-scan-posts, ob-li-engage) é moderação do post de um terceiro: fora da
--       contagem e do motivo (ob_openrouter_recusa_conta); continua no registro, para o resumo.
--   D3  ref_id nulo (cartão de voz do ob-cx-ai) não conta como pessoa: count(distinct ref_id).
--   M1  texto por edge (ob_openrouter_efeito): o que acontece enquanto dura, lido no código de cada edge; o "esperando
--       por isso agora" só quando há copy na falha; o "6 no LinkedIn, 3 no e-mail" só nas linhas da gen-li-copy/
--       gen-email-copy; o "quando fecha" das falhas da conta diz "qualquer chamada" e "reabre".
-- Como: ob_openrouter_alerts por patch âncora-aborta SÓ na seção 2 (configuração; prova reversa = 5a6ce627: saldo e sonda
-- intocados por construção); ob_alert_motivo SÓ no ramo openrouter_config (prova reversa = e502bb7d); alvo_prova por
-- create or replace guardado pelo md5. O detector NÃO muda (a peça 20 só chama ob_openrouter_alerts). ob_tick,
-- ob_alert_reconcile_v2, ob_alert_digest, ob_openrouter_esperando, limites, edges, crons, campanhas: intocados.
-- ROLLBACK: motor/alertas_14e_openrouter_edges_rollback.sql.
-- =============================================================================

-- 0) Guarda --------------------------------------------------------------------------------------------------------
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_engine_alerts()', 'b6a79aace867cd33bf609561284f8f02'),
      ('public.ob_alert_motivo(text, text, timestamptz)', 'e502bb7d8ce6b633f9ad4817886b3f8a'),
      ('public.ob_openrouter_alerts(timestamptz)', '5a6ce627cfd23a7862798f6d2acebe54'),
      ('public.ob_openrouter_alvo_prova(text, text, text, text)', 'ab951da5a2b3f0b1fb1a31101d6a0473'),
      ('public.ob_openrouter_esperando()', '34666f646874a051deb26b3e391339f2'),
      ('public.ob_openrouter_config_limites()', '3919bc94585b3e8a486127595ff383df'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c'),
      ('public.ob_alert_reconcile_v2(text)', '10357d91ae8b5f1f643e004e30cdfbba'),
      ('public.ob_alert_digest(integer)', 'd4773d05d7f3ffcc0d825d4a0d4c3247')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_14e: % mudou (esperado %): migração abortada', r.f, r.m;
    end if;
  end loop;
  if to_regprocedure('public.ob_openrouter_prova_global(text)') is not null
     or to_regprocedure('public.ob_openrouter_efeito(text, text)') is not null then
    raise exception 'alertas_14e: já aplicada: abortada';
  end if;
end;
$guarda$;

-- 1) Funções novas (desta tarefa) ----------------------------------------------------------------------------------
create function public.ob_openrouter_prova_global(p_codigo text)
 returns boolean
 language sql
 immutable
 set search_path to ''
as $$
  -- 14e (decisão de 21/12, revisável pela Karime): as falhas da CONTA (as de ob_ia_codigo_conta menos
  -- modelo_indisponivel, que é de um modelo só) se resolvem com um ok de qualquer edge
  select coalesce(public.ob_ia_codigo_conta(p_codigo) and p_codigo <> 'modelo_indisponivel', false)
$$;

create function public.ob_openrouter_recusa_conta(p_edge text)
 returns boolean
 language sql
 immutable
 set search_path to ''
as $$
  -- 14e (decisão de 21/12, revisável pela Karime): pedido_recusado das TRIAGENS (ob-eng-scan-posts e ob-li-engage) é
  -- moderação do post de um terceiro, justamente o que a triagem existe para barrar: não conta para o aviso (segue no
  -- registro, para o resumo)
  select coalesce(p_edge not in ('ob-eng-scan-posts', 'ob-li-engage'), false)
$$;

create function public.ob_openrouter_efeito(p_edge text, p_codigo text)
 returns text
 language sql
 immutable
 set search_path to ''
as $$
  -- 14e (review B2, M1): o que acontece enquanto a falha dura, por edge (lido no código de cada uma em 21/12)
  select case
    when p_codigo = 'pedido_recusado' then
      case p_edge
        when 'gen-li-copy'         then 'Mensagens do LinkedIn (gen-li-copy): cada recusa conta como tentativa da pessoa; passadas 6, ela sai da cadência com erro.'
        when 'gen-email-copy'      then 'E-mails (gen-email-copy): cada recusa conta como tentativa da pessoa; passadas 3, ela sai da cadência com erro.'
        when 'ob-profile-insights' then 'Análise de perfil (ob-profile-insights): a mensagem dessa pessoa sai sem a análise de perfil.'
        when 'ob-cx-ai'            then 'Campanha de conexões (ob-cx-ai): a pessoa recusada fica reprovada na rodada (sem nota ou sem mensagem).'
        when 'ob-eng-scan-posts'   then 'Triagem de curtidas (ob-eng-scan-posts): recusa do post de um terceiro; não conta para este aviso.'
        when 'ob-li-engage'        then 'Curtidas e comentários (ob-li-engage): recusa do post de um terceiro; não conta para este aviso.'
        else 'Função ' || p_edge || ': efeito não mapeado (ver o runbook dos alertas).' end
    else
      case p_edge
        when 'gen-li-copy'         then 'Mensagens do LinkedIn (gen-li-copy): a IA não as escreve; elas ficam esperando e voltam sozinhas quando o problema for resolvido, sem gastar tentativa da pessoa.'
        when 'gen-email-copy'      then 'E-mails (gen-email-copy): a IA não os escreve; eles ficam esperando e voltam sozinhos quando o problema for resolvido, sem gastar tentativa da pessoa.'
        when 'ob-profile-insights' then 'Análise de perfil (ob-profile-insights): as mensagens que pedem a análise saem sem ela; para essas pessoas a análise não é refeita depois.'
        when 'ob-cx-ai'            then 'Campanha de conexões (ob-cx-ai): a rodada parou e não volta sozinha; depois de resolver, rodar de novo a skill de conexões.'
        when 'ob-eng-scan-posts'   then 'Rotina de curtidas (ob-eng-scan-posts): os posts novos não são triados, então nenhuma curtida nova é liberada; cada pessoa é varrida de novo em cerca de um dia e a rotina volta sozinha.'
        when 'ob-li-engage'        then 'Curtidas e comentários da campanha (ob-li-engage): o passo não fica pronto e nada é publicado; a preparação é tentada de novo nas rodadas seguintes e volta sozinha quando o problema for resolvido.'
        else 'Função ' || p_edge || ': efeito não mapeado (ver o runbook dos alertas).' end
  end
$$;

revoke all on function public.ob_openrouter_prova_global(text) from public, anon, authenticated;
revoke all on function public.ob_openrouter_recusa_conta(text) from public, anon, authenticated;
revoke all on function public.ob_openrouter_efeito(text, text) from public, anon, authenticated;
grant execute on function public.ob_openrouter_prova_global(text) to service_role;
grant execute on function public.ob_openrouter_recusa_conta(text) to service_role;
grant execute on function public.ob_openrouter_efeito(text, text) to service_role;

-- 2) Alvo da prova (função desta tarefa; troca guardada pelo md5 da 0) --------------------------------------------
create or replace function public.ob_openrouter_alvo_prova(p_codigo text, p_edge text, p_modelo text, p_acao text)
 returns text
 language sql
 immutable
 set search_path to ''
as $$
  -- o que precisa dar certo depois da falha para ela contar como resolvida. 14e (review B2): falha da CONTA (sem crédito,
  -- limite da chave, orçamento, chave recusada, chave ausente) = a conta inteira: um ok de QUALQUER edge prova que voltou;
  -- modelo_indisponivel = a edge + o modelo; pedido_recusado = a edge + o PROMPT (MI4 da B1)
  select case
           when public.ob_openrouter_prova_global(p_codigo) then 'conta'
           when p_codigo = 'modelo_indisponivel' then p_edge || ' · ' || coalesce(p_modelo, '?')
           when p_codigo = 'pedido_recusado'     then p_edge || ' · ' || coalesce(p_acao, '?')
           else p_edge
         end
$$;

-- 3) A checagem: só a seção 2 (configuração), por patch âncora-aborta -------------------------------------------
do $ale14e$
declare
  c_sig       constant regprocedure := 'public.ob_openrouter_alerts(timestamptz)'::regprocedure;
  c_md5_antes constant text := '5a6ce627cfd23a7862798f6d2acebe54';
  c_velho     constant text := $vale14e$  -- 2) openrouter_config:<código> -----------------------------------------------------------------------------------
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

$vale14e$;
  c_novo      constant text := $nale14e$  -- 2) openrouter_config:<código> -----------------------------------------------------------------------------------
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

$nale14e$;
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
    raise exception 'alertas_14e: ob_openrouter_alerts (seção 2) mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if (length(v_src) - length(replace(v_src, c_velho, ''))) / length(c_velho) <> 1 then
    raise exception 'alertas_14e: ob_openrouter_alerts (seção 2): o trecho de partida não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_velho, c_novo);
  if (length(v_novo) - length(replace(v_novo, c_novo, ''))) / length(c_novo) <> 1 then
    raise exception 'alertas_14e: ob_openrouter_alerts (seção 2): trecho novo repetido: patch abortado';
  end if;
  if md5(replace(v_novo, c_novo, c_velho)) <> c_md5_antes then
    raise exception 'alertas_14e: ob_openrouter_alerts (seção 2): prova reversa falhou: patch abortado';
  end if;
  v_def := pg_get_functiondef(c_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'alertas_14e: ob_openrouter_alerts (seção 2): corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> md5(v_novo) then
    raise exception 'alertas_14e: ob_openrouter_alerts (seção 2): o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_sig) is distinct from v_attr then
    raise exception 'alertas_14e: ob_openrouter_alerts (seção 2): atributos ou grants mudaram';
  end if;
  raise warning 'alertas_14e: ob_openrouter_alerts (seção 2) % -> %', c_md5_antes, md5(v_novo);
end;
$ale14e$;

-- 4) Motivo: só o ramo openrouter_config, por patch âncora-aborta ------------------------------------------------
do $mot14e$
declare
  c_sig       constant regprocedure := 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure;
  c_md5_antes constant text := 'e502bb7d8ce6b633f9ad4817886b3f8a';
  c_velho     constant text := $vmot14e$    elsif v_familia = 'openrouter_config' then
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
      end;$vmot14e$;
  c_novo      constant text := $nmot14e$    elsif v_familia = 'openrouter_config' then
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
      end;$nmot14e$;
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
    raise exception 'alertas_14e: ob_alert_motivo (ramo openrouter_config) mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if (length(v_src) - length(replace(v_src, c_velho, ''))) / length(c_velho) <> 1 then
    raise exception 'alertas_14e: ob_alert_motivo (ramo openrouter_config): o trecho de partida não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_velho, c_novo);
  if (length(v_novo) - length(replace(v_novo, c_novo, ''))) / length(c_novo) <> 1 then
    raise exception 'alertas_14e: ob_alert_motivo (ramo openrouter_config): trecho novo repetido: patch abortado';
  end if;
  if md5(replace(v_novo, c_novo, c_velho)) <> c_md5_antes then
    raise exception 'alertas_14e: ob_alert_motivo (ramo openrouter_config): prova reversa falhou: patch abortado';
  end if;
  v_def := pg_get_functiondef(c_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'alertas_14e: ob_alert_motivo (ramo openrouter_config): corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> md5(v_novo) then
    raise exception 'alertas_14e: ob_alert_motivo (ramo openrouter_config): o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_sig) is distinct from v_attr then
    raise exception 'alertas_14e: ob_alert_motivo (ramo openrouter_config): atributos ou grants mudaram';
  end if;
  raise warning 'alertas_14e: ob_alert_motivo (ramo openrouter_config) % -> %', c_md5_antes, md5(v_novo);
end;
$mot14e$;

-- 5) Conferência ----------------------------------------------------------------------------------------------------
do $confere$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_engine_alerts()', 'b6a79aace867cd33bf609561284f8f02'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c'),
      ('public.ob_alert_reconcile_v2(text)', '10357d91ae8b5f1f643e004e30cdfbba'),
      ('public.ob_alert_digest(integer)', 'd4773d05d7f3ffcc0d825d4a0d4c3247'),
      ('public.ob_openrouter_esperando()', '34666f646874a051deb26b3e391339f2'),
      ('public.ob_openrouter_config_limites()', '3919bc94585b3e8a486127595ff383df'),
      ('public.ob_openrouter_alvo_prova(text, text, text, text)', 'f1fae8ef38dd2d6c5346587e0f94586b')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_14e: % fora do esperado depois da migração', r.f;
    end if;
  end loop;
  if (select string_agg(coalesce(p.proacl::text, '-'), ' ' order by p.oid)
        from pg_proc p
       where p.oid in ('public.ob_openrouter_alerts(timestamptz)'::regprocedure,
                       'public.ob_openrouter_alvo_prova(text, text, text, text)'::regprocedure,
                       'public.ob_openrouter_prova_global(text)'::regprocedure,
                       'public.ob_openrouter_recusa_conta(text)'::regprocedure,
                       'public.ob_openrouter_efeito(text, text)'::regprocedure))
     is distinct from '{postgres=X/postgres,service_role=X/postgres} {postgres=X/postgres,service_role=X/postgres} {postgres=X/postgres,service_role=X/postgres} {postgres=X/postgres,service_role=X/postgres} {postgres=X/postgres,service_role=X/postgres}' then
    raise exception 'alertas_14e: grants diferentes do esperado';
  end if;
end;
$confere$;
