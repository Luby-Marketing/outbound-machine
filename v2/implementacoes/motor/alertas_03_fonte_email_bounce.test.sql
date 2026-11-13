-- =============================================================================
-- Suíte da tarefa 3.0 de prd-alertas-acionaveis — fonte email: bounce da conta Resend e bounce por categoria,
-- histerese, motivos, ligação ao reconcile v2 e fim do vigia e das travas.
--
-- Padrão do repo: um único `do $suite$ … $suite$;` que termina SEMPRE em raise exception 'PLACAR {...}' — a
-- transação inteira volta, sem resíduo. Rodar pelo envelope que prova "rodou este arquivo" (md5 do texto LF).
--
-- Dois modos, decididos pelo corpo vivo de ob_alert_motivo:
--   pré  (parte 2 ainda não aplicada): a suíte executa o texto da migração alertas_03b_ligar_fonte_email (abaixo,
--        em v_parte_b) DENTRO da transação — patches, cron.unschedule e limpeza do vigia — e testa o resultado.
--        É o ensaio sem gravar da parte 2: no raise final tudo volta, inclusive os crons.
--   pós  (parte 2 no ar): testa o que está no banco.
-- As asserções são as mesmas nos dois modos.
--
-- Quando rodar: fora dos minutos 00/15/30/45 (a R06 roda o reconcile email de verdade, com a trava consultiva da
-- fonte), fora do 05 e do 10 (no modo pré a limpeza do vigia segura as linhas dele até o raise) e terminando 2 min
-- antes do próximo quarto de hora. O texto não usa as palavras que o execute_sql do MCP recusa.
--
-- Fixtures: janelas de 7 dias no FUTURO (2031), onde só existe a fixture — a conta Resend medida nelas é só dela —,
-- e um bloco no presente para os motivos (que medem em now()). Campanhas "[TESTE a03] …" com ids
-- a1e0a003-0000-4000-8000-…, eventos com provider_message_id 'zzt-a03-…', destinatários
-- 'zzt-a03-N@dominio-a03.invalid' (nenhum endereço real de lead). As caixas são duas reais de email_senders, só como
-- referência (nada nelas é alterado: inserir caixa nova dispara o warm-up).
-- Blocos: P estrutura · L limites · H níveis e números · E erros · F fixture · D detector por campanha ·
--         C conta Resend · Y oscilação perto do limiar · R reconcile (abrir, escalar, descer, fechar, desfazer) ·
--         M motivos · G gravação de posted_at (ob_alert_marcar_postado, review M2).
-- Revisão de 06/11 (review da 3.0): P01/P02 com a parte 3 (alertas_03c), D14/C03 com o texto de borda da conta
-- (B2), R08 sem a prova vazia por posted_at (M1), R09 (desfazer com histerese, B4) e o bloco G (M2). O modo pré
-- (executar a parte 2 dentro da transação) só existe enquanto a parte 2 não está no ar; desde 06/11 08:50 a
-- suíte roda no modo pós.
-- =============================================================================
do $suite$
declare
  c_esperadas constant integer := 69;
  v_t0      timestamptz := clock_timestamp();
  v_parte_b text := $B03$-- Tarefa 3.0 de prd-alertas-acionaveis, parte 2: liga a fonte email ao reconcile v2 (motivos das famílias de bounce
-- e o detector no lugar do conjunto vazio da 2.0), desliga o vigia (cron 51) e as travas (48, 49, 52, 62) e limpa o
-- estado do vigia — NESTA ORDEM e na mesma transação (review B5 da 2.0: limpar antes de desligar faz o vigia repostar).
-- Nenhuma campanha muda de status aqui (decisão de 05/11: só avisar, nunca pausar). As funções do vigia e das travas
-- ficam no banco, sem agendamento (o rollback é reagendar; ver o runbook).
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      (48::bigint, 'ob_bounce_guard_ailegacy_lote2'),
      (49::bigint, 'ob_bounce_guard_cto_us'),
      (51::bigint, 'ob_bounce_watch'),
      (52::bigint, 'ob_bounce_guard_wagner_signals_nsm'),
      (62::bigint, 'ob_bounce_guard_tp_email')
    ) as t(jobid, nome)
  loop
    if not exists (select 1 from cron.job j where j.jobid = r.jobid and j.jobname = r.nome) then
      raise exception 'alertas_03b: o cron % (%) não está como lido em 06/11; conferir antes de aplicar', r.jobid, r.nome;
    end if;
  end loop;
  if to_regprocedure('public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)') is null then
    raise exception 'alertas_03b: ob_email_health_alerts não existe; aplicar alertas_03_fonte_email_bounce antes';
  end if;
end $guarda$;

do $patch$
declare
  v_sig    text := 'public.ob_alert_motivo(text,text,timestamp with time zone)';
  v_antes  text := 'b0b1276f9eb8560ea942a8890f45ae74';
  v_depois text := 'e8b32cf47efdad1c90394c48806daf76';
  v_trocas text[] := array[
    [$de$  v_suspensas    integer;
begin$de$, $para$  v_suspensas    integer;
  v_status       text;
  v_lim          record;
  v_env          integer;
  v_cnt          integer;
  v_taxa         numeric;
begin$para$],
    [$de$    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;$de$, $para$    -- tarefa 3.0, bounce da conta e por campanha: 🟢 só com a taxa medida agora abaixo do limite de atenção
    elsif v_familia in ('resend_conta_bounce', 'bounce_invalido', 'bounce_bloqueio') then
      select l.* into v_lim from public.ob_email_bounce_limites() l where l.familia = v_familia;
      v_cid := case when v_resto ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                    then v_resto::uuid end;
      if v_familia <> 'resend_conta_bounce' and v_cid is not null then
        select c.status into v_status from ob_campaigns c where c.id = v_cid;
      end if;
      if v_familia <> 'resend_conta_bounce' and v_cid is null then
        classe := 'encerrado';
        motivo := 'A campanha do alerta não foi identificada.';
      elsif v_familia <> 'resend_conta_bounce' and v_status is null then
        classe := 'encerrado';
        motivo := 'A campanha foi removida.';
      elsif v_familia <> 'resend_conta_bounce' and v_status <> 'active' then
        classe := 'encerrado';
        motivo := case v_status
                    when 'paused'    then 'A campanha foi pausada; o bounce dela deixou de ser acompanhado.'
                    when 'archived'  then 'A campanha foi arquivada; o bounce dela deixou de ser acompanhado.'
                    when 'completed' then 'A campanha foi encerrada; o bounce dela deixou de ser acompanhado.'
                    else                  'A campanha deixou de estar ativa; o bounce dela deixou de ser acompanhado.'
                  end;
      else
        select coalesce(sum(b.enviados), 0)::int,
               coalesce(sum(case v_familia
                              when 'bounce_invalido' then b.inexistente + b.dominio
                              when 'bounce_bloqueio' then b.bloqueio
                              else b.inexistente + b.dominio + b.bloqueio + b.outro
                            end), 0)::int
          into v_env, v_cnt
          from public.ob_email_envios_bounces(now() - v_lim.janela, now()) b
         where v_familia = 'resend_conta_bounce' or b.campaign_id = v_cid;
        v_taxa := 100.0 * v_cnt / nullif(v_env, 0);
        if v_env < v_lim.min_envios then
          classe := 'encerrado';
          motivo := format('Menos de %s envios nos últimos 7 dias (%s): a taxa deixou de ser medida.',
                           v_lim.min_envios, public.ob_alert_num_texto(v_env));
        elsif public.ob_alert_nivel_banda(v_taxa, v_lim.warn, v_lim.error, v_lim.estrito, 0, v_lim.banda) = 0 then
          classe := 'resolvido';
          motivo := format('A taxa voltou para %s%% em 7 dias (%s de %s envios), abaixo do limite de atenção de %s%%.',
                           public.ob_alert_num_texto(v_taxa, 2), public.ob_alert_num_texto(v_cnt),
                           public.ob_alert_num_texto(v_env), public.ob_alert_num_texto(v_lim.warn, null));
        else
          classe := 'encerrado';
          motivo := 'A condição deixou de aparecer, sem prova de solução.';
        end if;
      end if;

    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;$para$]
  ];
  v_def text;
  v_src text;
  v_n   integer;
  i     integer;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_antes then
    raise exception 'alertas_03b_ligar_fonte_email: % mudou (md5 % <> %); conferir antes de aplicar', v_sig, coalesce(md5(v_src), 'ausente'), v_antes;
  end if;
  v_def := pg_get_functiondef(to_regprocedure(v_sig));
  for i in 1 .. array_length(v_trocas, 1) loop
    v_n := (length(v_def) - length(replace(v_def, v_trocas[i][1], ''))) / length(v_trocas[i][1]);
    if v_n <> 1 then
      raise exception 'alertas_03b_ligar_fonte_email: âncora % de % aparece % vez(es)', i, v_sig, v_n;
    end if;
    v_def := replace(v_def, v_trocas[i][1], v_trocas[i][2]);
  end loop;
  execute v_def;
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_depois then
    raise exception 'alertas_03b_ligar_fonte_email: corpo novo de % com md5 % (esperado %)', v_sig, md5(v_src), v_depois;
  end if;
end $patch$;

do $patch$
declare
  v_sig    text := 'public.ob_alert_reconcile_v2(text)';
  v_antes  text := 'f3ba30acb4d60cd6a94b39d5d63b17d9';
  v_depois text := '10357d91ae8b5f1f643e004e30cdfbba';
  v_trocas text[] := array[
    [$de$    v_atual := '[]'::jsonb;  -- [fonte email] vazia até a 3.0, que troca esta linha pelo detector ob_email_health_alerts(now())$de$, $para$    -- [fonte email] tarefa 3.0: bounce da conta Resend e por campanha. O detector lê o estado desta fonte
    -- (ob_alert_state, source 'email') para a histerese; a trava consultiva acima vale para ele também.
    select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) into v_atual from public.ob_email_health_alerts(now()) a;$para$]
  ];
  v_def text;
  v_src text;
  v_n   integer;
  i     integer;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_antes then
    raise exception 'alertas_03b_ligar_fonte_email: % mudou (md5 % <> %); conferir antes de aplicar', v_sig, coalesce(md5(v_src), 'ausente'), v_antes;
  end if;
  v_def := pg_get_functiondef(to_regprocedure(v_sig));
  for i in 1 .. array_length(v_trocas, 1) loop
    v_n := (length(v_def) - length(replace(v_def, v_trocas[i][1], ''))) / length(v_trocas[i][1]);
    if v_n <> 1 then
      raise exception 'alertas_03b_ligar_fonte_email: âncora % de % aparece % vez(es)', i, v_sig, v_n;
    end if;
    v_def := replace(v_def, v_trocas[i][1], v_trocas[i][2]);
  end loop;
  execute v_def;
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_depois then
    raise exception 'alertas_03b_ligar_fonte_email: corpo novo de % com md5 % (esperado %)', v_sig, md5(v_src), v_depois;
  end if;
end $patch$;

comment on function public.ob_alert_reconcile_v2(text) is
  'Reconcile v2 por fonte: engine (status visto + ob_engine_alerts), email (ob_email_health_alerts: bounce da conta Resend e por campanha, tarefa 3.0), ob_bounce_watch e warmup (aposentadas: fecham tudo com notify=false). Ver ob_alert_reconcile_v2_aplicar.';
comment on function public.ob_alert_reconcile_email() is
  'RPC da edge ob-engine-alert v18 para a fonte email (ob_email_health_alerts, tarefa 3.0). statement_timeout=30s próprio.';

-- B5, passo 1: desligar o vigia e as travas ANTES de limpar o estado do vigia
select cron.unschedule(51::bigint);
select cron.unschedule(48::bigint);
select cron.unschedule(49::bigint);
select cron.unschedule(52::bigint);
select cron.unschedule(62::bigint);

-- B5, passo 2: o reconcile v2 da fonte aposentada fecha o estado do vigia com notify=false (nada vai ao canal: esta
-- chamada é SQL, não passa pela edge) e grava o fechamento com motivo em ob_alert_log
do $limpa$
declare
  v_n     integer;
  v_avisa integer;
  v_resto integer;
begin
  select count(*), count(*) filter (where t.notify)
    into v_n, v_avisa
    from public.ob_alert_reconcile_v2('ob_bounce_watch') t;
  select count(*) into v_resto from public.ob_alert_state s where s.source = 'ob_bounce_watch';
  if v_avisa > 0 then
    raise exception 'alertas_03b: a limpeza do vigia devolveu % transição(ões) com notify', v_avisa;
  end if;
  if v_resto > 0 then
    raise exception 'alertas_03b: sobraram % linha(s) do vigia em ob_alert_state', v_resto;
  end if;
  if exists (select 1 from cron.job j where j.jobid in (48, 49, 51, 52, 62)) then
    raise exception 'alertas_03b: algum cron do vigia ou das travas continua agendado';
  end if;
end $limpa$;

notify pgrst, 'reload schema';
$B03$;
  v_modo    text;
  w1 constant timestamptz := '2031-01-10 12:00+00';   -- bordas por campanha (e a conta com campanhas)
  w2 constant timestamptz := '2031-02-10 12:00+00';   -- conta Resend, só fora do motor
  w3 constant timestamptz := '2031-03-10 12:00+00';   -- oscilação perto do limiar
  w4 constant timestamptz := '2031-04-10 12:00+00';   -- abrir, escalar, descer, reescalar, fechar
  w5 constant timestamptz := '2031-05-10 12:00+00';   -- escalada recusada, desfeita e repetida (histerese, B4)
  v_lead  uuid := 'a1e0a003-0000-4000-8000-0000000000f1';
  c_199   uuid := 'a1e0a003-0000-4000-8000-000000000d01';
  c_200   uuid := 'a1e0a003-0000-4000-8000-000000000d02';
  c_201a  uuid := 'a1e0a003-0000-4000-8000-000000000d03';
  c_201b  uuid := 'a1e0a003-0000-4000-8000-000000000d04';
  c_200e  uuid := 'a1e0a003-0000-4000-8000-000000000d05';
  c_b201  uuid := 'a1e0a003-0000-4000-8000-000000000d06';
  c_b200  uuid := 'a1e0a003-0000-4000-8000-000000000d07';
  c_b201w uuid := 'a1e0a003-0000-4000-8000-000000000d08';
  c_b200e uuid := 'a1e0a003-0000-4000-8000-000000000d09';
  c_outro uuid := 'a1e0a003-0000-4000-8000-000000000d10';
  c_pau   uuid := 'a1e0a003-0000-4000-8000-000000000d11';
  c_cx    uuid := 'a1e0a003-0000-4000-8000-000000000d12';
  c_osc   uuid := 'a1e0a003-0000-4000-8000-000000000e01';
  c_esc   uuid := 'a1e0a003-0000-4000-8000-000000000e02';
  c_desf  uuid := 'a1e0a003-0000-4000-8000-000000000e03';
  c_mok   uuid := 'a1e0a003-0000-4000-8000-000000000f11';
  c_mvol  uuid := 'a1e0a003-0000-4000-8000-000000000f12';
  c_malto uuid := 'a1e0a003-0000-4000-8000-000000000f13';
  c_mpau  uuid := 'a1e0a003-0000-4000-8000-000000000f14';
  c_marq  uuid := 'a1e0a003-0000-4000-8000-000000000f15';
  c_mfim  uuid := 'a1e0a003-0000-4000-8000-000000000f16';
  c_mrasc uuid := 'a1e0a003-0000-4000-8000-000000000f17';
  c_mfora uuid := 'a1e0a003-0000-4000-8000-000000000f18';   -- nunca criada: "campanha removida"
  v_s1 uuid; v_s2 uuid; v_cx1 text; v_cx2 text;
  v_e  uuid[];
  v_x  text;
  v_y  text;
  v_i  integer;
  v_n  integer;
  v_b  boolean;
  v_j  jsonb;
  v_k  jsonb;
  v_ts timestamptz;
  v_env integer;
  v_bnc integer;
  v_tot integer;
  v_falhas text[];
begin
  create temp table _a03_r (n serial, id text, ok boolean, got text);

  -- ── modo: a parte 2 já está no ar? ──────────────────────────────────────────
  select case when strpos(p.prosrc, 'tarefa 3.0, bounce da conta e por campanha') > 0 then 'pos' else 'pre' end
    into v_modo
    from pg_proc p where p.oid = to_regprocedure('public.ob_alert_motivo(text,text,timestamp with time zone)');
  if v_modo = 'pre' then
    execute v_parte_b;
  end if;

  -- ── P estrutura ─────────────────────────────────────────────────────────────
  -- 06/11 (tarefa 7.0): P01 com os corpos finais da fonte email (83fc5bdf, 6.0) e do motivo (d7e585e9, 06b)
  -- 09/11 (tarefa 8.0): fonte email 561c2823 e motivo 87067e8b (chave email_events_parado)
-- 11/11 (tarefa 10.0): fonte email 0ad45f1c e motivo 30d968d5 (chave resend_webhook_parado, 10 + 10b)
-- 12/11 (tarefa 11.0): motivo 87741e39 (lado C e fechamento N de M; a fonte email não muda)
  -- 09/11 (tarefa 8.0b): motivo 2fd40e72 (a fonte email não muda)
  select string_agg(md5(p.prosrc), ',' order by t.n) into v_x
    from unnest(array[
      'public.ob_email_bounce_limites()',
      'public.ob_alert_nivel_banda(numeric,numeric,numeric,boolean,integer,numeric)',
      'public.ob_email_envios_bounces(timestamp with time zone,timestamp with time zone)',
      'public.ob_alert_num_texto(numeric,integer)',
      'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)',
      'public.ob_alert_motivo(text,text,timestamp with time zone)',
      'public.ob_alert_reconcile_v2(text)',
      'public.ob_alert_marcar_postado(text,jsonb)']) with ordinality as t(sig, n)
    left join pg_proc p on p.oid = to_regprocedure(t.sig);
  insert into _a03_r (id, ok, got) values ('P01 md5 dos 8 corpos (5 novos, motivo e reconcile da parte 2, detector e marcar_postado da parte 3)', v_x =
    '47570cd3e729a1e5799a35a8f4f0456d,5085b8a43b8c2dab87662dfaab6ea37d,a5b9c401e328a8bf8184c244b6bea910,7ea85e8c65f20d6dcc285283b29a98fe,0ad45f1cb9d9aec5e61c1c594a46f8ca,87741e39937b6609fecb35706c893bfd,10357d91ae8b5f1f643e004e30cdfbba,10c5bda6cff582ac016176199ae2b114',
    v_modo || ' ' || coalesce(v_x, '∅'));

  select count(*) filter (where has_function_privilege('anon', t.sig, 'execute') or has_function_privilege('authenticated', t.sig, 'execute')),
         count(*) filter (where not has_function_privilege('service_role', t.sig, 'execute'))
    into v_i, v_n
    from unnest(array['public.ob_email_bounce_limites()',
                      'public.ob_alert_nivel_banda(numeric,numeric,numeric,boolean,integer,numeric)',
                      'public.ob_email_envios_bounces(timestamp with time zone,timestamp with time zone)',
                      'public.ob_alert_num_texto(numeric,integer)',
                      'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)',
                      'public.ob_alert_marcar_postado(text,jsonb)',
                      -- as 3 aposentadas (review A1: ob_bounce_guard_since pausa campanha e era executável por anon)
                      'public.ob_bounce_watch(numeric,integer,boolean,interval)',
                      'public.ob_bounce_guard(uuid,numeric,integer)',
                      'public.ob_bounce_guard_since(uuid,timestamp with time zone,numeric,integer)']) t(sig);
  insert into _a03_r (id, ok, got) values ('P02 novas e aposentadas so para service_role (nenhuma para anon/authenticated)', v_i = 0 and v_n = 0, v_i || ' / ' || v_n);

  select string_agg(p.proname || '=' || array_to_string(p.proconfig, ';') || '/' || p.prosecdef, ' ' order by p.proname) into v_x
    from pg_proc p
   where p.oid in (to_regprocedure('public.ob_email_envios_bounces(timestamp with time zone,timestamp with time zone)'),
                   to_regprocedure('public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)'),
                   to_regprocedure('public.ob_email_bounce_limites()'));
  insert into _a03_r (id, ok, got) values ('P03 search_path fixado (security definer so nas que leem tabela)', v_x =
    'ob_email_bounce_limites=search_path=""/false ob_email_envios_bounces=search_path=public/true ob_email_health_alerts=search_path=public/true', v_x);

  select count(*) filter (where j.jobid in (48, 49, 51, 52, 62)),
         count(*) filter (where j.jobid in (38, 80) and j.active)
    into v_i, v_n
    from cron.job j;
  insert into _a03_r (id, ok, got) values ('P04 vigia e travas sem agendamento; jobs 38 e 80 ativos', v_i = 0 and v_n = 2, v_i || ' / ' || v_n);

  select count(*) into v_i from ob_alert_state s where s.source = 'ob_bounce_watch';
  insert into _a03_r (id, ok, got) values ('P05 nenhum estado do vigia em ob_alert_state', v_i = 0, v_i::text);

  select (strpos(p.prosrc, 'from public.ob_email_health_alerts(now()) a;') > 0)::text || '/' ||
         (strpos(p.prosrc, 'vazia até a 3.0') > 0)::text
    into v_x from pg_proc p where p.oid = to_regprocedure('public.ob_alert_reconcile_v2(text)');
  insert into _a03_r (id, ok, got) values ('P06 fonte email do reconcile v2 = o detector (a linha vazia da 2.0 saiu)', v_x = 'true/false', v_x);

  select string_agg(md5(p.prosrc), ',' order by p.proname) into v_x
    from pg_proc p where p.proname in ('ob_bounce_watch', 'ob_bounce_guard', 'ob_bounce_guard_since') and p.pronamespace = 'public'::regnamespace;
  insert into _a03_r (id, ok, got) values ('P07 vigia e travas continuam no banco, intocados (so sem agendamento)', v_x =
    '6c17599707f03e256253d0f6fbeac5ad,c2e3276c31cc775b848db2ea16f77eb6,3c31f867777aa1ed97f29b88448deddb', v_x);

  -- ── L limites ───────────────────────────────────────────────────────────────
  select string_agg(format('%s %s/%s %s b%s m%s %s', l.familia, l.warn, l.error, l.estrito::text, l.banda, l.min_envios, l.janela), ' | ' order by l.familia)
    into v_x from public.ob_email_bounce_limites() l;
  insert into _a03_r (id, ok, got) values ('L01 limites da Karime (abertura e subida) e a banda calibrada', v_x =
    'bounce_bloqueio 1.0/2.0 false b0.5 m200 7 days | bounce_invalido 2.0/3.0 false b0.75 m200 7 days | resend_conta_bounce 3.0/3.5 true b0.5 m200 7 days', v_x);

  -- ── H níveis (bordas) e números ─────────────────────────────────────────────
  select string_agg(public.ob_alert_nivel_banda(t, 2.0, 3.0, false, 0, 0.75)::text, ',' order by t) into v_x from unnest(array[1.99, 2.00, 2.99, 3.00]) t;
  insert into _a03_r (id, ok, got) values ('H01 invalido sem estado: 1,99/2,00/2,99/3,00 = 0,1,1,2', v_x = '0,1,1,2', v_x);
  select string_agg(public.ob_alert_nivel_banda(t, 1.0, 2.0, false, 0, 0.5)::text, ',' order by t) into v_x from unnest(array[0.99, 1.00, 1.99, 2.00]) t;
  insert into _a03_r (id, ok, got) values ('H02 bloqueio sem estado: 0,99/1,00/1,99/2,00 = 0,1,1,2', v_x = '0,1,1,2', v_x);
  select string_agg(public.ob_alert_nivel_banda(t, 3.0, 3.5, true, 0, 0.5)::text, ',' order by t) into v_x from unnest(array[2.99, 3.00, 3.01, 3.50, 3.51]) t;
  insert into _a03_r (id, ok, got) values ('H03 conta sem estado ("acima de"): 2,99/3,00/3,01/3,50/3,51 = 0,0,1,1,2', v_x = '0,0,1,1,2', v_x);
  select string_agg(public.ob_alert_nivel_banda(t, 2.0, 3.0, false, 1, 0.75)::text, ',' order by t) into v_x from unnest(array[1.24, 1.25, 1.99, 2.99, 3.00]) t;
  insert into _a03_r (id, ok, got) values ('H04 invalido aberto em atencao: fica ate 1,25; sobe so em 3,00', v_x = '0,1,1,1,2', v_x);
  select string_agg(public.ob_alert_nivel_banda(t, 2.0, 3.0, false, 2, 0.75)::text, ',' order by t) into v_x from unnest(array[1.24, 1.25, 2.24, 2.25]) t;
  insert into _a03_r (id, ok, got) values ('H05 invalido aberto em acao: desce abaixo de 2,25, fecha abaixo de 1,25', v_x = '0,1,1,2', v_x);
  select string_agg(public.ob_alert_nivel_banda(t, 1.0, 2.0, false, a, 0.5)::text, ',' order by a, t)
    into v_x from (values (0.49, 1), (0.50, 1), (1.49, 2), (1.50, 2)) v(t, a);
  insert into _a03_r (id, ok, got) values ('H06 bloqueio com banda: 0,49/0,50 em atencao, 1,49/1,50 em acao', v_x = '0,1,1,2', v_x);
  select string_agg(public.ob_alert_nivel_banda(t, 3.0, 3.5, true, a, 0.5)::text, ',' order by a, t)
    into v_x from (values (2.50, 1), (2.51, 1), (3.00, 2), (3.01, 2)) v(t, a);
  insert into _a03_r (id, ok, got) values ('H07 conta com banda ("acima de"): 2,50/2,51 em atencao, 3,00/3,01 em acao', v_x = '0,1,1,2', v_x);
  select coalesce(public.ob_alert_nivel_banda(null, 2.0, 3.0, false, 2, 0.75), -1)::text || ',' ||
         public.ob_alert_nivel_banda(1.5, 2.0, 3.0, false, 1, null)::text || ',' ||
         public.ob_alert_nivel_banda(2.5, 2.0, 3.0, false, null, 0.75)::text
    into v_x;
  insert into _a03_r (id, ok, got) values ('H08 taxa nula = 0; banda nula = so o limite exato; estado nulo = sem estado', v_x = '0,0,1', v_x);
  select string_agg(v, ' | ' order by n) into v_x from (values
    (1, public.ob_alert_num_texto(6812)), (2, public.ob_alert_num_texto(3.4123, 2)), (3, public.ob_alert_num_texto(2.0, null)),
    (4, public.ob_alert_num_texto(3.5, null)), (5, public.ob_alert_num_texto(1.25, null)), (6, public.ob_alert_num_texto(0.5, null)),
    (7, public.ob_alert_num_texto(1234567)), (8, public.ob_alert_num_texto(0, 2)), (9, public.ob_alert_num_texto(null)),
    (10, public.ob_alert_num_texto(10.0, null))) as t(n, v);
  insert into _a03_r (id, ok, got) values ('H09 numero em pt-BR', v_x = '6.812 | 3,41 | 2 | 3,5 | 1,25 | 0,5 | 1.234.567 | 0,00 | — | 10', v_x);

  -- ── E erros (nunca conjunto vazio calado) ───────────────────────────────────
  begin perform * from public.ob_email_health_alerts(null); v_x := 'sem erro'; exception when others then v_x := sqlstate; end;
  begin perform * from public.ob_email_health_alerts(now(), '[]'::jsonb); v_y := 'sem erro'; exception when others then v_y := sqlstate; end;
  insert into _a03_r (id, ok, got) values ('E01 p_agora nulo e p_abertos lista = 22023', v_x = '22023' and v_y = '22023', v_x || ' / ' || v_y);
  begin perform * from public.ob_email_health_alerts(now(), '{}'::jsonb, '["x"]'::jsonb); v_x := 'sem erro'; exception when others then v_x := sqlstate; end;
  insert into _a03_r (id, ok, got) values ('E02 p_status lista = 22023', v_x = '22023', v_x);
  -- a guarda é da própria função (a de ob_email_bounces, chamada depois, também recusaria: o texto prova qual recusou)
  begin perform * from public.ob_email_envios_bounces(now(), now() - interval '1 day'); v_x := 'sem erro'; exception when others then v_x := sqlstate || ' ' || left(sqlerrm, 40); end;
  begin perform * from public.ob_email_envios_bounces(null, now()); v_y := 'sem erro'; exception when others then v_y := sqlstate || ' ' || left(sqlerrm, 40); end;
  insert into _a03_r (id, ok, got) values ('E03 janela invertida ou nula = 22023 da propria ob_email_envios_bounces',
    v_x = '22023 ob_email_envios_bounces: janela inválida' and v_y = '22023 ob_email_envios_bounces: janela inválida', v_x || ' / ' || v_y);
  select count(*) into v_i from public.ob_email_envios_bounces(w1 + interval '400 days', w1 + interval '400 days');
  insert into _a03_r (id, ok, got) values ('E04 janela vazia valida = nenhuma linha (sem erro)', v_i = 0, v_i::text);

  -- ── fixture ─────────────────────────────────────────────────────────────────
  select s.id, lower(s.from_email) into v_s1, v_cx1 from email_senders s where s.from_email like '%@%' order by s.created_at, s.id limit 1;
  select s.id, lower(s.from_email) into v_s2, v_cx2 from email_senders s where s.from_email like '%@%' and s.id <> v_s1 order by s.created_at, s.id limit 1;
  if v_s1 is null or v_s2 is null then raise exception 'SETUP: faltam duas caixas em email_senders para referência'; end if;
  insert into ob_leads (id) values (v_lead);

  create function pg_temp._a03_camp(p_id uuid, p_nome text, p_status text, p_lead uuid) returns uuid[] language plpgsql as $f$
  declare v_seq uuid; v_step uuid; v_enr uuid;
  begin
    insert into ob_campaigns (id, name, status, timezone, active_days, start_hour, end_hour)
    values (p_id, p_nome, p_status, 'UTC', '{1,2,3,4,5}', 0, 23);
    insert into ob_sequences (campaign_id, name, version, is_active) values (p_id, 'a03', 'A', true) returning id into v_seq;
    insert into ob_steps (sequence_id, sort_order, type) values (v_seq, 1, 'email') returning id into v_step;
    insert into ob_enrollments (lead_id, campaign_id, sequence_id, status, next_step_id, next_run_at)
    values (p_lead, p_id, v_seq, 'active', v_step, now() + interval '30 days') returning id into v_enr;
    return array[v_enr, v_step];
  end $f$;
  -- p_n envios (outbox + email.sent) com ids p_tag:i, i = p_ini .. p_ini+p_n-1, um por segundo a partir de p_ts
  create function pg_temp._a03_env(p_e uuid[], p_sender uuid, p_tag text, p_ini integer, p_n integer, p_ts timestamptz) returns void language sql as $f$
    insert into email_outbox (ob_enrollment_id, ob_step_id, sender_id, lead_email, status, resend_email_id, sent_at)
    select p_e[1], p_e[2], p_sender, 'zzt-a03-lead@example.invalid', 'sent', 'zzt-a03-' || p_tag || ':' || i, p_ts + (i - p_ini) * interval '1 second'
      from generate_series(p_ini, p_ini + p_n - 1) i;
    insert into email_events (provider, event_type, provider_message_id, email_to, payload, created_at)
    select 'resend', 'email.sent', 'zzt-a03-' || p_tag || ':' || i, 'zzt-a03-' || i || '@dominio-a03.invalid', '{"type":"email.sent"}'::jsonb,
           p_ts + (i - p_ini) * interval '1 second'
      from generate_series(p_ini, p_ini + p_n - 1) i;
  $f$;
  -- envios fora do motor (sem email_outbox): contam só para a conta
  create function pg_temp._a03_fora(p_tag text, p_ini integer, p_n integer, p_ts timestamptz) returns void language sql as $f$
    insert into email_events (provider, event_type, provider_message_id, email_to, payload, created_at)
    select 'resend', 'email.sent', 'zzt-a03-' || p_tag || ':' || i, 'zzt-a03-' || i || '@dominio-a03.invalid', '{"type":"email.sent"}'::jsonb,
           p_ts + (i - p_ini) * interval '1 second'
      from generate_series(p_ini, p_ini + p_n - 1) i;
  $f$;
  -- bounces da categoria p_cat para as mensagens p_tag:i (as do envio, ou ids sem outbox = fora do motor)
  create function pg_temp._a03_bnc(p_tag text, p_ini integer, p_n integer, p_cat text, p_ts timestamptz) returns void language sql as $f$
    insert into email_events (provider, event_type, provider_message_id, email_to, payload, created_at)
    select 'resend', 'email.bounced', 'zzt-a03-' || p_tag || ':' || i, 'zzt-a03-' || i || '@dominio-a03.invalid',
           jsonb_build_object('type', 'email.bounced', 'data', jsonb_build_object(
             'to', jsonb_build_array('zzt-a03-' || i || '@dominio-a03.invalid'),
             'bounce', case p_cat
               when 'inexistente' then jsonb_build_object('type', 'Permanent', 'subType', 'General',
                                         'diagnosticCode', jsonb_build_array('smtp; 550 5.1.1 User Unknown'))
               when 'dominio' then jsonb_build_object('type', 'Transient', 'subType', 'General',
                                     'diagnosticCode', jsonb_build_array('smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for dominio-a03.invalid>'))
               when 'bloqueio' then jsonb_build_object('type', 'Transient', 'subType', 'General',
                                      'diagnosticCode', jsonb_build_array('smtp; 550 5.7.1 blocked by policy'))
               else jsonb_build_object('type', 'Transient', 'subType', 'MailboxFull',
                                       'diagnosticCode', jsonb_build_array('smtp; 552 mailbox full'))
             end)),
           p_ts + (i - p_ini) * interval '1 second'
      from generate_series(p_ini, p_ini + p_n - 1) i;
  $f$;

  -- W1: bordas por campanha (tudo 2 dias antes de w1)
  v_ts := w1 - interval '2 days';
  v_e := pg_temp._a03_camp(c_199,   '[TESTE a03] D01 199 envios', 'active', v_lead);   perform pg_temp._a03_env(v_e, v_s1, 'd01', 1, 199, v_ts); perform pg_temp._a03_bnc('d01', 1, 10, 'inexistente', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_200,   '[TESTE a03] D02 invalido 2,00', 'active', v_lead); perform pg_temp._a03_env(v_e, v_s1, 'd02', 1, 200, v_ts); perform pg_temp._a03_bnc('d02', 1, 2, 'inexistente', v_ts + interval '1 hour'); perform pg_temp._a03_bnc('d02', 3, 2, 'dominio', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_201a,  '[TESTE a03] D03 invalido 1,99', 'active', v_lead); perform pg_temp._a03_env(v_e, v_s1, 'd03', 1, 201, v_ts); perform pg_temp._a03_bnc('d03', 1, 4, 'inexistente', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_201b,  '[TESTE a03] D04 invalido 2,99', 'active', v_lead); perform pg_temp._a03_env(v_e, v_s1, 'd04', 1, 201, v_ts); perform pg_temp._a03_bnc('d04', 1, 6, 'inexistente', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_200e,  '[TESTE a03] D05 invalido 3,00', 'active', v_lead); perform pg_temp._a03_env(v_e, v_s1, 'd05', 1, 200, v_ts); perform pg_temp._a03_bnc('d05', 1, 6, 'dominio', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_b201,  '[TESTE a03] D06 bloqueio 0,99', 'active', v_lead); perform pg_temp._a03_env(v_e, v_s1, 'd06', 1, 201, v_ts); perform pg_temp._a03_bnc('d06', 1, 2, 'bloqueio', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_b200,  '[TESTE a03] D07 bloqueio 1,00', 'active', v_lead); perform pg_temp._a03_env(v_e, v_s1, 'd07', 1, 200, v_ts); perform pg_temp._a03_bnc('d07', 1, 2, 'bloqueio', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_b201w, '[TESTE a03] D08 bloqueio 1,99', 'active', v_lead); perform pg_temp._a03_env(v_e, v_s1, 'd08', 1, 201, v_ts); perform pg_temp._a03_bnc('d08', 1, 4, 'bloqueio', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_b200e, '[TESTE a03] D09 bloqueio 2,00', 'active', v_lead); perform pg_temp._a03_env(v_e, v_s1, 'd09', 1, 200, v_ts); perform pg_temp._a03_bnc('d09', 1, 4, 'bloqueio', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_outro, '[TESTE a03] D10 outro', 'active', v_lead);         perform pg_temp._a03_env(v_e, v_s1, 'd10', 1, 200, v_ts); perform pg_temp._a03_bnc('d10', 1, 10, 'outro', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_pau,   '[TESTE a03] D11 pausada', 'paused', v_lead);       perform pg_temp._a03_env(v_e, v_s1, 'd11', 1, 200, v_ts); perform pg_temp._a03_bnc('d11', 1, 10, 'inexistente', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_cx,    '[TESTE a03] D12 duas caixas', 'active', v_lead);
  perform pg_temp._a03_env(v_e, v_s1, 'd12', 1, 100, v_ts); perform pg_temp._a03_env(v_e, v_s2, 'd12', 101, 100, v_ts + interval '10 minutes');
  perform pg_temp._a03_bnc('d12', 1, 3, 'bloqueio', v_ts + interval '1 hour'); perform pg_temp._a03_bnc('d12', 101, 1, 'bloqueio', v_ts + interval '1 hour');
  perform pg_temp._a03_bnc('w1fora', 1, 20, 'inexistente', v_ts + interval '2 hours');   -- bounces fora do motor (sem outbox)

  select string_agg(b.categoria || '=' || b.n, ' ' order by b.categoria) into v_x
    from (select categoria, count(*) n from public.ob_email_bounces(w1 - interval '7 days', w1) group by 1) b;
  insert into _a03_r (id, ok, got) values ('F01 categorias da fixture (1.0): inexistente, dominio, bloqueio, outro', v_x =
    'bloqueio=16 invalido_dominio=8 invalido_inexistente=52 outro=10', v_x);

  -- ── D detector por campanha (W1) ────────────────────────────────────────────
  create temp table _a03_d1 as select * from public.ob_email_health_alerts(w1, '{}'::jsonb);
  select string_agg(alert_key || '=' || severity, ' ' order by alert_key) into v_x from _a03_d1 where alert_key like 'bounce_%';
  insert into _a03_r (id, ok, got) values ('D01 chaves de campanha em W1 (todas as bordas de uma vez)', v_x =
    'bounce_bloqueio:' || c_b200 || '=warn bounce_bloqueio:' || c_b201w || '=warn bounce_bloqueio:' || c_b200e || '=error bounce_bloqueio:' || c_cx || '=error ' ||
    'bounce_invalido:' || c_200 || '=warn bounce_invalido:' || c_201b || '=warn bounce_invalido:' || c_200e || '=error', v_x);
  insert into _a03_r (id, ok, got) values ('D02 199 envios nao mede (minimo de 200), mesmo a 5%',
    not exists (select 1 from _a03_d1 where alert_key like '%' || c_199), (select count(*) from _a03_d1 where alert_key like '%' || c_199)::text);
  insert into _a03_r (id, ok, got) values ('D03 invalido 1,99% e bloqueio 0,99% nao abrem',
    not exists (select 1 from _a03_d1 where alert_key in ('bounce_invalido:' || c_201a, 'bounce_bloqueio:' || c_b201)), '');
  insert into _a03_r (id, ok, got) values ('D04 outro nao conta para invalido nem bloqueio',
    not exists (select 1 from _a03_d1 where alert_key like '%' || c_outro), '');
  insert into _a03_r (id, ok, got) values ('D05 campanha pausada nao emite (status de agora)',
    not exists (select 1 from _a03_d1 where alert_key like '%' || c_pau), '');
  select string_agg(alert_key || '=' || severity, ' ' order by alert_key) into v_x
    from public.ob_email_health_alerts(w1, '{}'::jsonb, jsonb_build_object(c_pau::text, 'active', c_200::text, 'paused'))
   where alert_key like 'bounce_invalido:%';
  insert into _a03_r (id, ok, got) values ('D06 p_status troca o status do instante (pausada vira ativa e vice-versa)', v_x =
    'bounce_invalido:' || c_201b || '=warn bounce_invalido:' || c_200e || '=error bounce_invalido:' || c_pau || '=error', v_x);
  select title || E'\n' || detail into v_x from _a03_d1 where alert_key = 'bounce_invalido:' || c_200;
  insert into _a03_r (id, ok, got) values ('D07 titulo e detalhe do invalido em atencao', v_x =
    'Bounce de endereço inválido — [TESTE a03] D02 invalido 2,00' || E'\n' ||
    'Endereço inválido: 2,00% em 7 dias (4 de 200 envios). Atenção a partir de 2%, ação a partir de 3%.' || E'\n' ||
    'Endereço inexistente 2 · domínio sem servidor 2.' || E'\n' ||
    'Caixas com mais bounce: ' || v_cx1 || ' 4 de 200.' || E'\n' ||
    'O aviso fecha abaixo de 1,25%.' || E'\n' ||
    'O que fazer: a lista tem endereços que não existem ou domínios sem servidor. Limpar ou validar a lista antes de carregar mais pessoas.', v_x);
  select detail into v_x from _a03_d1 where alert_key = 'bounce_invalido:' || c_200e;
  insert into _a03_r (id, ok, got) values ('D08 detalhe do invalido em acao: banda de descida e pedido de decisao',
    strpos(v_x, 'Endereço inválido: 3,00% em 7 dias (6 de 200 envios).') = 1
    and strpos(v_x, E'\nVolta para atenção abaixo de 2,25%; fecha abaixo de 1,25%.\n') > 0
    and strpos(v_x, 'O que fazer: decidir se pausa a campanha até limpar a lista. O sistema não pausa nada sozinho.') > 0, v_x);
  select detail into v_x from _a03_d1 where alert_key = 'bounce_bloqueio:' || c_cx;
  insert into _a03_r (id, ok, got) values ('D09 bloqueio: caixas na ordem de quem mais contribui, sem a linha de categorias do invalido', v_x =
    'Bloqueio: 2,00% em 7 dias (4 de 200 envios). Atenção a partir de 1%, ação a partir de 2%.' || E'\n' ||
    'Caixas com mais bounce: ' || v_cx1 || ' 3 de 100 · ' || v_cx2 || ' 1 de 100.' || E'\n' ||
    'Volta para atenção abaixo de 1,5%; fecha abaixo de 0,5%.' || E'\n' ||
    'O que fazer: decidir se pausa a campanha e rever texto, links e caixas antes de retomar. O sistema não pausa nada sozinho.', v_x);
  select detail into v_x from _a03_d1 where alert_key = 'bounce_bloqueio:' || c_b200;
  insert into _a03_r (id, ok, got) values ('D10 bloqueio em atencao: o que fazer de atencao',
    strpos(v_x, 'Bloqueio: 1,00% em 7 dias (2 de 200 envios).') = 1
    and strpos(v_x, 'O que fazer: os servidores dos destinatários estão recusando as mensagens por filtro ou política.') > 0
    and strpos(v_x, 'O aviso fecha abaixo de 0,5%.') > 0, v_x);
  select string_agg(alert_key || '=' || severity, ' ' order by alert_key) into v_x from public.ob_email_health_alerts(w1,
    jsonb_build_object('bounce_invalido:' || c_201a, 'warn', 'bounce_bloqueio:' || c_b201, 'warn', 'bounce_invalido:' || c_201b, 'error'))
   where alert_key in ('bounce_invalido:' || c_201a, 'bounce_bloqueio:' || c_b201, 'bounce_invalido:' || c_201b);
  insert into _a03_r (id, ok, got) values ('D11 histerese pelo p_abertos: quem ja esta aberto fica (1,99 e 0,99) e acao a 2,99 fica acao', v_x =
    'bounce_bloqueio:' || c_b201 || '=warn bounce_invalido:' || c_201a || '=warn bounce_invalido:' || c_201b || '=error', v_x);
  insert into ob_alert_state (alert_key, severity, title, detail, notify, source, opened_at, last_seen_at)
  values ('bounce_invalido:' || c_201a, 'warn', 'fixture a03', null, true, 'email', now() - interval '1 hour', now() - interval '1 hour'),
         ('bounce_bloqueio:' || c_b201, 'warn', 'fixture a03 (outra fonte)', null, true, 'engine', now() - interval '1 hour', now() - interval '1 hour');
  select string_agg(alert_key || '=' || severity, ' ' order by alert_key) into v_x from public.ob_email_health_alerts(w1)
   where alert_key in ('bounce_invalido:' || c_201a, 'bounce_bloqueio:' || c_b201);
  insert into _a03_r (id, ok, got) values ('D12 sem p_abertos le o estado da fonte email (e so dela)', v_x = 'bounce_invalido:' || c_201a || '=warn', coalesce(v_x, '∅'));
  select count(*) filter (where strpos(title || coalesce(detail, ''), 'dominio-a03') > 0 or strpos(title || coalesce(detail, ''), 'zzt-a03-') > 0
                                 or strpos(title || coalesce(detail, ''), 'example.invalid') > 0),
         count(*) filter (where not notify), count(*)
    into v_i, v_n, v_tot from _a03_d1 where alert_key <> 'email_higiene_parada';
  insert into _a03_r (id, ok, got) values ('D13 LGPD: nenhum destinatario nos textos; notify sempre true', v_i = 0 and v_n = 0 and v_tot = 8, v_i || ' / ' || v_n || ' / ' || v_tot);
  select severity || E'\n' || detail into v_x from _a03_d1 where alert_key = 'resend_conta_bounce';
  insert into _a03_r (id, ok, got) values ('D14 conta com campanhas: soma tudo (dentro e fora do motor, ativa ou pausada) e lista as 3 que mais contribuem', v_x =
    'error' || E'\n' ||
    'Bounce da conta: 3,58% em 7 dias (86 bounces em 2.403 envios). Atenção acima de 3%, ação acima de 3,5%; acima de 4% o Resend pode pausar todos os envios de e-mail da Luby.' || E'\n' ||
    'Por tipo: endereço inexistente 52 · domínio sem servidor 8 · bloqueio 16 · outro 10.' || E'\n' ||
    'Campanhas que mais contribuem: [TESTE a03] D10 outro 10 (5,00%) · [TESTE a03] D11 pausada 10 (5,00%) · [TESTE a03] D01 199 envios 10 (5,03%). Fora das campanhas: 20 bounce(s).' || E'\n' ||
    'Volta para atenção em 3% ou menos; fecha em 2,5% ou menos.' || E'\n' ||
    'O que fazer: decidir hoje se pausa as campanhas que mais contribuem. O sistema não pausa nada sozinho.', coalesce(v_x, '∅'));
  select count(*), sum(enviados), sum(inexistente + dominio + bloqueio + outro) into v_i, v_env, v_bnc
    from public.ob_email_envios_bounces(w1 - interval '7 days', w1) where campaign_id is null;
  select caixa into v_x from public.ob_email_envios_bounces(w1 - interval '7 days', w1) where campaign_id is null;
  insert into _a03_r (id, ok, got) values ('D15 fora do motor: uma linha sem campanha e sem caixa (conta so para a conta)',
    v_i = 1 and v_env = 0 and v_bnc = 20 and v_x is null, v_i || ' / ' || v_env || ' / ' || v_bnc || ' / ' || coalesce(v_x, 'nula'));

  -- ── C conta Resend (W2: só fora do motor) ───────────────────────────────────
  -- 06/11 (tarefa 7.0): desde a 4.0b (13:56) a fonte email também emite o vigia da higiene (email_higiene_parada), que é
  -- "ao vivo" para qualquer p_agora no futuro e lê o cursor real: nas janelas de 2031 ele aparece sempre. D13, C02 e C06
  -- tiram só a chave email_higiene_parada (review MI3: um prefixo esconderia email_higiene_disparo e chave nova da higiene);
  -- o vigia tem a régua dele na suíte da 4.0 (bloco V).
  perform pg_temp._a03_fora('w2s', 1, 10000, w2 - interval '3 days');
  perform pg_temp._a03_bnc('w2b', 1, 299, 'inexistente', w2 - interval '1 day');
  perform pg_temp._a03_bnc('w2b', 300, 1, 'bloqueio', w2 - interval '1 day' + interval '1 hour');
  perform pg_temp._a03_bnc('w2b', 301, 1, 'dominio', w2 - interval '1 day' + interval '2 hours');
  perform pg_temp._a03_bnc('w2b', 302, 49, 'outro', w2 - interval '1 day' + interval '3 hours');
  perform pg_temp._a03_bnc('w2b', 351, 1, 'inexistente', w2 - interval '1 day' + interval '4 hours');
  select string_agg(coalesce((select a.severity from public.ob_email_health_alerts(w2 - interval '1 day' + h, '{}'::jsonb) a
                               where a.alert_key = 'resend_conta_bounce'), 'nada'), ',' order by h)
    into v_x
    from unnest(array[interval '30 minutes', interval '90 minutes', interval '150 minutes', interval '210 minutes', interval '270 minutes']) h;
  insert into _a03_r (id, ok, got) values ('C01 conta 2,99/3,00/3,01/3,50/3,51% = nada,nada,atencao,atencao,acao', v_x = 'nada,nada,warn,warn,error', v_x);
  select string_agg(a.alert_key, ' ') into v_x from public.ob_email_health_alerts(w2 - interval '1 day' + interval '270 minutes', '{}'::jsonb) a
   where a.alert_key not in ('email_higiene_parada', 'resend_webhook_parado');
  -- 11/11 (tarefa 10.0): estas fixtures gravam bounces só no email_events, sem o par do nosso cano — a chave
  -- resend_webhook_parado acusa isso de propósito; aqui só interessa a família de bounce.
  insert into _a03_r (id, ok, got) values ('C02 fora do motor so conta para a conta (nenhuma chave de campanha)', v_x = 'resend_conta_bounce', coalesce(v_x, '∅'));
  select detail into v_x from public.ob_email_health_alerts(w2 - interval '1 day' + interval '150 minutes', '{}'::jsonb) a where a.alert_key = 'resend_conta_bounce';
  insert into _a03_r (id, ok, got) values ('C03 detalhe da conta em atencao (sem campanhas: so a linha de fora)', v_x =
    'Bounce da conta: 3,01% em 7 dias (301 bounces em 10.000 envios). Atenção acima de 3%, ação acima de 3,5%; acima de 4% o Resend pode pausar todos os envios de e-mail da Luby.' || E'\n' ||
    'Por tipo: endereço inexistente 299 · domínio sem servidor 1 · bloqueio 1 · outro 0. Fora das campanhas: 301 bounce(s).' || E'\n' ||
    'O aviso fecha em 2,5% ou menos.' || E'\n' ||
    'O que fazer: ver os avisos das campanhas que mais contribuem e limpar a lista delas antes de a conta chegar a 4%.', coalesce(v_x, '∅'));
  select string_agg(coalesce((select a.severity from public.ob_email_health_alerts(w2 - interval '1 day' + interval '30 minutes', jsonb_build_object('resend_conta_bounce', s)) a
                               where a.alert_key = 'resend_conta_bounce'), 'nada'), ',' order by s)
    into v_x from unnest(array['error', 'warn']) s;
  insert into _a03_r (id, ok, got) values ('C04 conta a 2,99% ja aberta: atencao fica, acao desce para atencao', v_x = 'warn,warn', v_x);
  select string_agg(coalesce((select a.severity from public.ob_email_health_alerts(w2 - interval '1 day' + interval '210 minutes', jsonb_build_object('resend_conta_bounce', 'error')) a
                               where a.alert_key = 'resend_conta_bounce'), 'nada'), ',')
    into v_x;
  insert into _a03_r (id, ok, got) values ('C05 conta a 3,50% em acao fica em acao (acima de 3,0)', v_x = 'error', v_x);
  select count(*) into v_i from public.ob_email_health_alerts(w2 + interval '9 days', '{"resend_conta_bounce":"error"}'::jsonb) a
   where a.alert_key <> 'email_higiene_parada';
  insert into _a03_r (id, ok, got) values ('C06 conta sem envios na janela fecha mesmo aberta (minimo de 200)', v_i = 0, v_i::text);

  -- ── Y oscilação perto do limiar (W3), com o reconcile v2 de verdade ─────────
  v_e := pg_temp._a03_camp(c_osc, '[TESTE a03] Y01 oscila', 'active', v_lead);
  perform pg_temp._a03_env(v_e, v_s1, 'y01', 1, 199, w3 - interval '1 hour');
  perform pg_temp._a03_env(v_e, v_s1, 'y01', 200, 1, w3 - interval '7 days' + interval '30 minutes');
  perform pg_temp._a03_env(v_e, v_s1, 'y01', 201, 1, w3 - interval '7 days' + interval '3 hours');
  perform pg_temp._a03_env(v_e, v_s1, 'y01', 202, 1, w3 + interval '2 hours');
  perform pg_temp._a03_env(v_e, v_s1, 'y01', 203, 1, w3 + interval '4 hours');
  perform pg_temp._a03_bnc('y01', 1, 4, 'inexistente', w3 - interval '30 minutes');
  select string_agg(coalesce((select a.severity from public.ob_email_health_alerts(w3 + h, '{}'::jsonb) a
                               where a.alert_key = 'bounce_invalido:' || c_osc), 'nada'), ',' order by h)
    into v_x
    from unnest(array[interval '0', interval '1 hour', interval '150 minutes', interval '210 minutes', interval '270 minutes']) h;
  insert into _a03_r (id, ok, got) values ('Y01 a fixture oscila: sem estado, 1,99/2,00/1,99/2,00/1,99 = nada,atencao,nada,atencao,nada', v_x = 'nada,warn,nada,warn,nada', v_x);
  v_j := '[]'::jsonb;
  for v_ts in select w3 + h from unnest(array[interval '0', interval '1 hour', interval '150 minutes', interval '210 minutes', interval '270 minutes']) h loop
    select v_j || coalesce(jsonb_agg(jsonb_build_object('t', v_ts - w3, 'tr', t.transition, 'sev', t.severity, 'notify', t.notify)), '[]'::jsonb)
      into v_j
      from public.ob_alert_reconcile_v2_aplicar('email',
             (select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) from public.ob_email_health_alerts(v_ts) a)) t
     where t.alert_key = 'bounce_invalido:' || c_osc;
  end loop;
  insert into _a03_r (id, ok, got) values ('Y02 com a banda, 5 rodadas oscilando dao UMA abertura e nenhum fechamento', v_j =
    '[{"t": "01:00:00", "tr": "open", "sev": "warn", "notify": true}]'::jsonb, v_j::text);

  -- ── R reconcile: abrir, escalar, descer, reescalar e fechar (W4) ────────────
  v_e := pg_temp._a03_camp(c_esc, '[TESTE a03] R01 escala', 'active', v_lead);
  perform pg_temp._a03_env(v_e, v_s1, 'r01', 1, 200, w4 - interval '6 days');
  perform pg_temp._a03_bnc('r01', 1, 2, 'inexistente', w4 - interval '7 days' + interval '1 hour');
  perform pg_temp._a03_bnc('r01', 3, 2, 'inexistente', w4 - interval '2 hours');
  perform pg_temp._a03_bnc('r01', 5, 2, 'dominio', w4 + interval '30 minutes');
  perform pg_temp._a03_bnc('r01', 7, 2, 'dominio', w4 + interval '3 hours');
  v_k := '[]'::jsonb;
  for v_ts in select w4 + h from unnest(array[interval '0', interval '45 minutes', interval '90 minutes', interval '210 minutes']) h loop
    select v_k || coalesce(jsonb_agg(jsonb_build_object('tr', t.transition, 'sev', t.severity, 'antes', t.severity_antes, 'notify', t.notify)), '[]'::jsonb)
      into v_k
      from public.ob_alert_reconcile_v2_aplicar('email',
             (select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) from public.ob_email_health_alerts(v_ts) a)) t
     where t.alert_key = 'bounce_invalido:' || c_esc;
    v_k := v_k || jsonb_build_object('estado', (select s.severity || '/' || coalesce(s.nivel_avisado::text, '-') from ob_alert_state s where s.alert_key = 'bounce_invalido:' || c_esc));
  end loop;
  insert into _a03_r (id, ok, got) values ('R01 2,00% abre em atencao (com mensagem)', v_k -> 0 = '{"tr": "open", "sev": "warn", "antes": null, "notify": true}'::jsonb and v_k -> 1 = '{"estado": "warn/1"}'::jsonb, v_k::text);
  insert into _a03_r (id, ok, got) values ('R02 3,00% escala para acao (com mensagem)', v_k -> 2 = '{"tr": "escalate", "sev": "error", "antes": "warn", "notify": true}'::jsonb and v_k -> 3 = '{"estado": "error/2"}'::jsonb, v_k::text);
  insert into _a03_r (id, ok, got) values ('R03 2,00% em acao desce para atencao, sem mensagem (fora do retorno)', v_k -> 4 = '{"estado": "warn/2"}'::jsonb, v_k::text);
  insert into _a03_r (id, ok, got) values ('R04 3,00% de novo: volta a acao sem mensagem (ja avisado)', v_k -> 5 = '{"estado": "error/2"}'::jsonb and jsonb_array_length(v_k) = 6, v_k::text);
  select string_agg(l.transition, ',' order by l.id) into v_x from ob_alert_log l where l.alert_key = 'bounce_invalido:' || c_esc;
  insert into _a03_r (id, ok, got) values ('R05 o log guarda as 4 transicoes, inclusive as caladas', v_x = 'open,escalate,deescalate,reescalate', coalesce(v_x, '∅'));
  update ob_campaigns set status = 'paused' where id = c_esc;
  select jsonb_agg(jsonb_build_object('tr', t.transition, 'classe', t.motivo_classe, 'motivo', t.motivo, 'notify', t.notify)) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email',
           (select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) from public.ob_email_health_alerts(w4 + interval '210 minutes') a)) t
   where t.alert_key = 'bounce_invalido:' || c_esc;
  insert into _a03_r (id, ok, got) values ('R06 campanha pausada fecha como encerrado, com o motivo', v_j =
    '[{"tr": "recover", "classe": "encerrado", "motivo": "A campanha foi pausada; o bounce dela deixou de ser acompanhado.", "notify": true}]'::jsonb, coalesce(v_j::text, '∅'));

  -- ── R09 escalada recusada pelo Discord, desfeita e repetida, com a histerese (W5, review B4) ──
  -- 2,00% abre · 3,00% escala · desfazer (a edge v18/v19 chama em escalada recusada) · 3,00% escala DE NOVO, com
  -- mensagem · 2,00% desce (warn, nível avisado 2) · 2,50% fica em atenção: o detector lê o nível ATUAL do estado
  -- (severity), não o maior já avisado — senão a banda da ação (2,25%) seguraria a chave em ação sem mensagem.
  v_e := pg_temp._a03_camp(c_desf, '[TESTE a03] R09 desfaz', 'active', v_lead);
  perform pg_temp._a03_env(v_e, v_s1, 'r09', 1, 200, w5 - interval '6 days');
  perform pg_temp._a03_bnc('r09', 1, 2, 'inexistente', w5 - interval '7 days' + interval '1 hour');
  perform pg_temp._a03_bnc('r09', 3, 2, 'inexistente', w5 - interval '2 hours');
  perform pg_temp._a03_bnc('r09', 5, 2, 'dominio', w5 + interval '30 minutes');
  perform pg_temp._a03_bnc('r09', 7, 1, 'dominio', w5 + interval '2 hours');
  v_k := '[]'::jsonb;
  for v_ts, v_x in select w5 + h, a from (values (interval '0', 'rodada'), (interval '45 minutes', 'rodada'), (interval '45 minutes', 'desfazer'),
                                                (interval '45 minutes', 'rodada'), (interval '90 minutes', 'rodada'), (interval '150 minutes', 'rodada')) as s(h, a) loop
    if v_x = 'desfazer' then
      v_j := public.ob_alert_desfazer(jsonb_build_array(jsonb_build_object('transition', 'escalate', 'alert_key', 'bounce_invalido:' || c_desf)));
      v_k := v_k || jsonb_build_array('desfez:' || (v_j ->> 'escaladas'));
    else
      select v_k || jsonb_build_array(coalesce(string_agg(t.transition || '/' || t.severity || '/' || t.notify, ','), '-'))
        into v_k
        from public.ob_alert_reconcile_v2_aplicar('email',
               (select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) from public.ob_email_health_alerts(v_ts) a)) t
       where t.alert_key = 'bounce_invalido:' || c_desf;
    end if;
    v_k := v_k || jsonb_build_array((select s.severity || '/' || coalesce(s.nivel_avisado::text, '-') from ob_alert_state s
                                      where s.alert_key = 'bounce_invalido:' || c_desf));
  end loop;
  select string_agg(l.transition || case when l.discord_recusou_em is not null then '(recusada)' else '' end, ',' order by l.id)
    into v_x from ob_alert_log l where l.alert_key = 'bounce_invalido:' || c_desf;
  insert into _a03_r (id, ok, got) values ('R09 escalada recusada: desfazer volta a warn/1, escala de novo com mensagem; depois 2,5% fica em atencao', v_k =
    '["open/warn/true", "warn/1", "escalate/error/true", "error/2", "desfez:1", "warn/1", "escalate/error/true", "error/2", "-", "warn/2", "-", "warn/2"]'::jsonb
    and v_x = 'open,escalate(recusada),escalate,deescalate', v_k::text || ' / ' || coalesce(v_x, '∅'));

  -- ── fixtures no presente (os motivos medem em now()) ────────────────────────
  v_ts := now() - interval '1 day';
  v_e := pg_temp._a03_camp(c_mok,   '[TESTE a03] M01 abaixo do limite', 'active', v_lead);
  perform pg_temp._a03_env(v_e, v_s1, 'm01', 1, 250, v_ts);
  perform pg_temp._a03_bnc('m01', 1, 1, 'inexistente', v_ts + interval '1 hour');
  perform pg_temp._a03_bnc('m01', 2, 1, 'bloqueio', v_ts + interval '1 hour');
  v_e := pg_temp._a03_camp(c_mvol,  '[TESTE a03] M03 poucos envios', 'active', v_lead);   perform pg_temp._a03_env(v_e, v_s1, 'm03', 1, 150, v_ts);
  v_e := pg_temp._a03_camp(c_malto, '[TESTE a03] M10 ainda alto', 'active', v_lead);      perform pg_temp._a03_env(v_e, v_s1, 'm10', 1, 200, v_ts);
  perform pg_temp._a03_bnc('m10', 1, 6, 'inexistente', v_ts + interval '1 hour');
  perform pg_temp._a03_camp(c_mpau,  '[TESTE a03] M04 pausada', 'paused', v_lead);
  perform pg_temp._a03_camp(c_marq,  '[TESTE a03] M05 arquivada', 'archived', v_lead);
  perform pg_temp._a03_camp(c_mfim,  '[TESTE a03] M06 encerrada', 'completed', v_lead);
  perform pg_temp._a03_camp(c_mrasc, '[TESTE a03] M07 rascunho', 'draft', v_lead);

  -- ── M motivos ───────────────────────────────────────────────────────────────
  select m.classe || ' | ' || m.motivo into v_x from public.ob_alert_motivo('bounce_invalido:' || c_mok, 'email', now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M01 invalido abaixo do limite = resolvido, com a taxa medida', v_x =
    'resolvido | A taxa voltou para 0,40% em 7 dias (1 de 250 envios), abaixo do limite de atenção de 2%.', v_x);
  select m.classe || ' | ' || m.motivo into v_x from public.ob_alert_motivo('bounce_bloqueio:' || c_mok, 'email', now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M02 bloqueio abaixo do limite = resolvido', v_x =
    'resolvido | A taxa voltou para 0,40% em 7 dias (1 de 250 envios), abaixo do limite de atenção de 1%.', v_x);
  select m.classe || ' | ' || m.motivo into v_x from public.ob_alert_motivo('bounce_invalido:' || c_mvol, 'email', now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M03 menos de 200 envios = encerrado (nunca resolvido)', v_x =
    'encerrado | Menos de 200 envios nos últimos 7 dias (150): a taxa deixou de ser medida.', v_x);
  select m.classe || ' | ' || m.motivo into v_x from public.ob_alert_motivo('bounce_bloqueio:' || c_mpau, 'email', now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M04 pausada = encerrado', v_x = 'encerrado | A campanha foi pausada; o bounce dela deixou de ser acompanhado.', v_x);
  select m.classe || ' | ' || m.motivo into v_x from public.ob_alert_motivo('bounce_invalido:' || c_marq, 'email', now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M05 arquivada = encerrado', v_x = 'encerrado | A campanha foi arquivada; o bounce dela deixou de ser acompanhado.', v_x);
  select m.classe || ' | ' || m.motivo into v_x from public.ob_alert_motivo('bounce_invalido:' || c_mfim, 'email', now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M06 encerrada (completed) = encerrado', v_x = 'encerrado | A campanha foi encerrada; o bounce dela deixou de ser acompanhado.', v_x);
  select m.classe || ' | ' || m.motivo into v_x from public.ob_alert_motivo('bounce_bloqueio:' || c_mrasc, 'email', now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M07 rascunho = encerrado (deixou de estar ativa)', v_x = 'encerrado | A campanha deixou de estar ativa; o bounce dela deixou de ser acompanhado.', v_x);
  select m.classe || ' | ' || m.motivo into v_x from public.ob_alert_motivo('bounce_invalido:' || c_mfora, 'email', now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M08 campanha que nao existe = removida', v_x = 'encerrado | A campanha foi removida.', v_x);
  select m.classe || ' | ' || m.motivo into v_x from public.ob_alert_motivo('bounce_bloqueio:nao-e-uuid', 'email', now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M09 chave sem campanha valida = nao identificada', v_x = 'encerrado | A campanha do alerta não foi identificada.', v_x);
  select m.classe || ' | ' || m.motivo into v_x from public.ob_alert_motivo('bounce_invalido:' || c_malto, 'email', now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M10 taxa ainda acima do limite = encerrado sem prova (nunca resolvido)', v_x = 'encerrado | A condição deixou de aparecer, sem prova de solução.', v_x);
  -- conta: o esperado sai da contagem DIRETA de email_events (sem a junção da função)
  select count(*) filter (where e.event_type = 'email.sent'), count(*) filter (where e.event_type = 'email.bounced')
    into v_env, v_bnc
    from email_events e
   where e.event_type in ('email.sent', 'email.bounced') and e.created_at >= now() - interval '7 days' and e.created_at < now();
  v_y := case
           when v_env < 200 then 'encerrado | Menos de 200 envios nos últimos 7 dias (' || public.ob_alert_num_texto(v_env) || '): a taxa deixou de ser medida.'
           when v_bnc * 100.0 <= 3.0 * v_env then 'resolvido | A taxa voltou para ' || public.ob_alert_num_texto(100.0 * v_bnc / v_env, 2) || '% em 7 dias ('
                || public.ob_alert_num_texto(v_bnc) || ' de ' || public.ob_alert_num_texto(v_env) || ' envios), abaixo do limite de atenção de 3%.'
           else 'encerrado | A condição deixou de aparecer, sem prova de solução.'
         end;
  select m.classe || ' | ' || m.motivo into v_x from public.ob_alert_motivo('resend_conta_bounce', 'email', now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M11 conta: classe e texto batem com a contagem direta de email_events', v_x = v_y, v_x || ' <> ' || v_y);
  select string_agg(m.classe || ' | ' || m.motivo, ' || ' order by k) into v_x
    from (values (1, 'qualquer:coisa', 'engine'), (2, 'bounce_watch:' || c_mok, 'ob_bounce_watch')) as t(k, chave, fonte)
    cross join lateral public.ob_alert_motivo(t.chave, t.fonte, now() - interval '1 hour') m;
  insert into _a03_r (id, ok, got) values ('M12 as outras familias seguem iguais (demais e fonte aposentada)', v_x =
    'encerrado | A condição deixou de aparecer, sem prova de solução. || encerrado | O vigia antigo de bounce foi desligado. O bounce passa a ser acompanhado pelo aviso novo, por categoria.', v_x);

  -- ── R ponta a ponta: a RPC da edge (ob_alert_reconcile_email) com o detector em now() ──
  insert into ob_alert_state (alert_key, severity, title, detail, notify, source, opened_at, last_seen_at, nivel_avisado)
  values ('bounce_invalido:' || c_mok, 'warn', 'fixture a03', 'detalhe velho', true, 'email', now() - interval '2 hours', now() - interval '15 minutes', 1);
  select jsonb_object_agg(t.alert_key, jsonb_build_object('tr', t.transition, 'sev', t.severity, 'classe', t.motivo_classe, 'motivo', t.motivo, 'notify', t.notify))
    into v_j
    from public.ob_alert_reconcile_email() t
   where t.alert_key in ('bounce_invalido:' || c_mok, 'bounce_invalido:' || c_malto, 'bounce_invalido:' || c_mvol);
  insert into _a03_r (id, ok, got) values ('R07 RPC da edge: o aberto que caiu abaixo do limite fecha resolvido; o alto abre em acao; o de 150 envios nao abre', v_j = jsonb_build_object(
    'bounce_invalido:' || c_mok, jsonb_build_object('tr', 'recover', 'sev', 'warn', 'classe', 'resolvido', 'motivo', 'A taxa voltou para 0,40% em 7 dias (1 de 250 envios), abaixo do limite de atenção de 2%.', 'notify', true),
    'bounce_invalido:' || c_malto, jsonb_build_object('tr', 'open', 'sev', 'error', 'classe', null, 'motivo', null, 'notify', true)), coalesce(v_j::text, '∅'));
  -- (review M1: posted_at não prova "não postou" — o reconcile v2 só passou a gravá-lo com a edge v19, e a limpeza
  -- nunca passa pela edge. O "sem mensagem" é o notify=false do retorno, coberto pela R23 da suíte da 2.0.)
  select count(*), count(*) filter (where l.motivo_classe is distinct from 'encerrado'
                                        or l.motivo not like 'O vigia antigo de bounce foi desligado.%')
    into v_i, v_n
    from ob_alert_log l
   where l.source = 'ob_bounce_watch' and l.transition = 'recover';
  insert into _a03_r (id, ok, got) values ('R08 limpeza do vigia: pelo menos as 12 linhas de 06/11 fechadas como encerrado, com o motivo do vigia', v_i >= 12 and v_n = 0, v_modo || ' ' || v_i || ' / ' || v_n);

  -- ── G gravação de posted_at (ob_alert_marcar_postado, review M2) ────────────
  -- 4 linhas da mesma chave e transição: L1 e L2 elegíveis, L3 recusada pelo Discord (a mais nova), L4 de outra fonte.
  insert into ob_alert_log (ts, transition, alert_key, severity, title, detail, source, discord_recusou_em)
  values (now() - interval '3 hours', 'open', 'zzt_a03:g', 'warn', 'G1', 'd', 'email', null),
         (now() - interval '2 hours', 'open', 'zzt_a03:g', 'warn', 'G2', 'd', 'email', null),
         (now() - interval '1 hour',  'open', 'zzt_a03:g', 'warn', 'G3', 'd', 'email', now() - interval '1 hour'),
         (now() - interval '1 hour',  'open', 'zzt_a03:h', 'warn', 'H1', 'd', 'engine', null);
  v_j := public.ob_alert_marcar_postado('email', '[{"transition": "open", "alert_key": "zzt_a03:g"}]'::jsonb);
  select string_agg(l.title || '=' || (l.posted_at is not null)::text, ',' order by l.title) into v_x
    from ob_alert_log l where l.alert_key = 'zzt_a03:g';
  insert into _a03_r (id, ok, got) values ('G01 marca a ULTIMA linha elegivel (nunca a recusada pelo Discord)',
    v_j = '{"falhas": [], "marcadas": 1}'::jsonb and v_x = 'G1=false,G2=true,G3=false', v_j::text || ' / ' || v_x);
  v_j := public.ob_alert_marcar_postado('email', '[{"transition": "open", "alert_key": "zzt_a03:h"}, {"transition": "fired", "alert_key": "zzt_a03:g"}]'::jsonb);
  select string_agg(l.title || '=' || (l.posted_at is not null)::text, ',' order by l.title) into v_x
    from ob_alert_log l where l.alert_key in ('zzt_a03:g', 'zzt_a03:h');
  insert into _a03_r (id, ok, got) values ('G02 outra fonte e transicao que nao se marca viram falha, sem marcar nada',
    v_j = '{"falhas": [{"erro": "linha do log não encontrada", "alert_key": "zzt_a03:h", "transition": "open"}, {"erro": "transição que não se marca", "alert_key": "zzt_a03:g", "transition": "fired"}], "marcadas": 0}'::jsonb
    and v_x = 'G1=false,G2=true,G3=false,H1=false', v_j::text || ' / ' || v_x);
  begin perform public.ob_alert_marcar_postado('warmup', '[]'::jsonb); v_x := 'sem erro'; exception when others then v_x := sqlstate; end;
  begin perform public.ob_alert_marcar_postado('email', '{}'::jsonb); v_y := 'sem erro'; exception when others then v_y := sqlstate; end;
  insert into _a03_r (id, ok, got) values ('G03 fonte fora do reconcile ou lista invalida = 22023', v_x = '22023' and v_y = '22023', v_x || ' / ' || v_y);

  -- ── placar ─────────────────────────────────────────────────────────────────
  select count(*), coalesce(array_agg(a.id || ' => ' || coalesce(a.got, '∅') order by a.n) filter (where not coalesce(a.ok, false)), '{}')
    into v_tot, v_falhas
    from _a03_r a;
  raise exception 'PLACAR %', jsonb_build_object(
    'ok', v_tot = c_esperadas and cardinality(v_falhas) = 0,
    'modo', v_modo,
    'asserts', v_tot, 'esperadas', c_esperadas,
    'passaram', v_tot - cardinality(v_falhas),
    'falhas', to_jsonb(v_falhas),
    'ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
end
$suite$;
