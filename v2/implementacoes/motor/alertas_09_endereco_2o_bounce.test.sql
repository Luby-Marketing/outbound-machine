-- =============================================================================
-- Suíte da tarefa 9.0 de prd-alertas-acionaveis (decisão K4 da Karime, 09/11): na exceção entrega_recente da higiene
-- de e-mail, o endereço só é suprimido no 2º envio com bounce invalido_dominio dentro de 30 dias. Cobre
-- motor/alertas_09_endereco_2o_bounce.sql: as funções puras, a rotina (ensaio e duas rodadas reais, com o 1º bounce
-- encontrado depois de o cursor passar por ele), a releitura, as duas sobrecargas da carga e a LGPD.
--
-- Padrão do repo: um único `do $suite$ … $suite$;` que termina SEMPRE em raise exception 'PLACAR {...}' — a
-- transação inteira volta, sem resíduo (fixtures, supressões, cursor). Rodar pelo envelope que prova "rodou este
-- arquivo" (md5 do texto LF). O texto não usa as palavras que o execute_sql do MCP recusa.
--
-- Quando rodar: fora dos minutos x0 (o cron ob_email_higiene, 127) e de 00/15/30/45 (o cron 38). A suíte ESTACIONA o
-- cursor vivo da higiene dentro da transação (renomeado; volta no raise final) e usa um cursor 'principal' próprio.
-- Não toca ob_tick, campanha, matrícula nem remetente; nenhuma reclamação, então nenhuma chamada à edge.
--
-- Fixtures: eventos de email_events numa janela de 2 s, 10 min atrás (a suíte confere que não há bounce/reclamação real
-- nela e anda 1 s para trás até achar uma limpa), mais bounces "de histórico" 2, 3, 10 e 30 dias antes (antes do
-- cursor: só a releitura os encontra) e uma entrega 5 dias antes que põe k4-a09.invalid na exceção entrega_recente.
-- ids a1e0a009-0000-4000-8000-0000000000NN, provider_message_id 'zzt-a09-…', destinatários
-- 'zzt-a09-N@k4-a09.invalid' / '@sosa-a09.invalid' (sem entrega nem envio do motor: so_regiao_sa) e um fictício em
-- gmail.com (provedor_publico). Os endereços:
--   a1  1 bounce                                            → aguarda
--   a2  1 de histórico (10 dias) + 1 na rodada              → suprime no 2º
--   a3  1 na rodada; outro endereço do domínio (a3b) teve 1 → aguarda (o do outro endereço não conta)
--   a4  1 exatamente 30 dias antes + 1 na rodada            → suprime (borda inclusiva)
--   a5  1 a 30 dias e 1 ms antes + 1 na rodada              → aguarda (fora da janela)
--   a6  2 eventos do MESMO envio                            → aguarda (envio repetido conta 1)
--   a7  2 envios na mesma rodada                            → o 1º aguarda, o 2º suprime
--   a8  1 na rodada 1 + 1 na rodada 2                       → aguarda na 1ª; suprime na 2ª (o cursor já passou o 1º)
--   a10 1 bounce de outra categoria + 1 invalido_dominio    → aguarda (só invalido_dominio conta)
--   a15 já suprimido à mão                                  → "já suprimido", sem contar
--   gmail / sosa: 1 bounce                                  → suprimem no 1º (só a exceção entrega_recente mudou)
-- Blocos: P estrutura · U funções puras · C carga · D ensaio · T rodadas reais · I releitura · L LGPD.
-- =============================================================================
do $suite$
declare
  c_esperadas constant integer := 23;
  v_t0     timestamptz := clock_timestamp();
  v_b      timestamptz;
  v_ate    timestamptz;
  v_r1     timestamptz;
  v_tent   integer := 0;
  v_j      jsonb;
  v_k      jsonb;
  v_d      jsonb;
  v_t1     jsonb;
  v_t2     jsonb;
  v_i1     jsonb;
  v_c2     jsonb;
  v_cr     text := '';
  v_base   integer;
  v_x      text;
  v_y      text;
  v_n      integer;
  v_m      integer;
  v_tot    integer;
  v_falhas text[];
  c_nil    constant uuid := '00000000-0000-0000-0000-000000000000';
  c_dns_k4 constant text := 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for k4-a09.invalid>';
begin
  create temp table _a09_r (n serial, id text, ok boolean, got text);

  -- ── P estrutura ──────────────────────────────────────────────────────────
  select string_agg(p.oid::regprocedure::text || '=' || md5(p.prosrc), ',' order by p.oid::regprocedure::text collate "C") into v_x
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('ob_email_endereco_limites', 'ob_email_endereco_decisao', 'ob_email_higiene_tick', 'ob_email_higiene_carga');
  insert into _a09_r (id, ok, got) values ('P01 md5 das 2 funções novas e dos 3 corpos com o patch = alertas_09_endereco_2o_bounce.sql', v_x =
    'ob_email_endereco_decisao(text,integer)=d4efedc13fd96fe755ee7dfb30adb2ec,'
    || 'ob_email_endereco_limites()=3e66b5324b3ac08b286cea00316edd08,'
    || 'ob_email_higiene_carga(timestamp with time zone,boolean)=14722782d1a2901f782906ce88cdd868,'
    || 'ob_email_higiene_carga(timestamp with time zone,boolean,text[])=94458aa89f0c9cf6633d1499246a29cc,'
    || 'ob_email_higiene_tick(boolean,timestamp with time zone,timestamp with time zone)=8a16d92034aca0baaa772a962f2591c2', v_x);

  select string_agg(p.proname || ':' || p.provolatile::text || ':' || p.prosecdef::text || ':' || coalesce(array_to_string(p.proconfig, ';'), '-')
                    || ':' || coalesce(p.proacl::text, '-'), ',' order by p.oid::regprocedure::text collate "C") into v_x
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('ob_email_endereco_limites', 'ob_email_endereco_decisao', 'ob_email_higiene_tick', 'ob_email_higiene_carga');
  select count(*) filter (where has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute')),
         count(*) filter (where not has_function_privilege('service_role', p.oid, 'execute'))
    into v_n, v_m
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('ob_email_endereco_limites', 'ob_email_endereco_decisao', 'ob_email_higiene_tick', 'ob_email_higiene_carga');
  insert into _a09_r (id, ok, got) values ('P02 as novas immutable com search_path vazio; os 3 corpos com o patch seguem security definer; só service_role executa',
    v_x = 'ob_email_endereco_decisao:i:false:search_path="":{postgres=X/postgres,service_role=X/postgres},'
       || 'ob_email_endereco_limites:i:false:search_path="":{postgres=X/postgres,service_role=X/postgres},'
       || 'ob_email_higiene_carga:v:true:search_path=public, extensions, pg_temp:{postgres=X/postgres,service_role=X/postgres},'
       || 'ob_email_higiene_carga:v:true:search_path=public, extensions, pg_temp:{postgres=X/postgres,service_role=X/postgres},'
       || 'ob_email_higiene_tick:v:true:search_path=public, extensions, pg_temp:{postgres=X/postgres,service_role=X/postgres}'
    and v_n = 0 and v_m = 0,
    coalesce(v_x, '∅') || ' / ' || v_n || '/' || v_m);

  select count(*), count(*) filter (where md5(p.prosrc) = v.m) into v_n, v_m
    from (values
      ('public.ob_email_excecao_dominio(text, timestamptz, timestamptz, boolean)', '4d8c726e020952a36e24cdb5c9747880'),
      ('public.ob_email_excecao_dominio(text, timestamptz, timestamptz)', '16416f151f99ad9dccbdc29b75eefd37'),
      ('public.ob_email_higiene_eventos_v2(timestamptz, uuid, timestamptz, integer)', '8da6fbf1823db37a688ace50bbb7252f'),
      ('public.ob_email_higiene_vigia(timestamptz)', 'c0c5cbecffaf41efcd1dd750d9a0b0e0'),
      ('public.ob_email_ultima_entrega(text[], timestamptz, timestamptz)', 'dcafc4bc78dc2d53b51a9eedb23a0af9'),
      ('public.ob_desfazer_supressao_dominio(text)', '3a75f47022bf85855602e01f35b251d7'),
      -- 11/11 (tarefa 10.0): fonte email 0ad45f1c e motivo 30d968d5 (chave resend_webhook_parado, 10 + 10b)
      -- 12/11 (tarefa 11.0): motivo 87741e39 (lado C e fechamento N de M; a fonte email não muda)
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '0ad45f1cb9d9aec5e61c1c594a46f8ca'),
      ('public.ob_email_events_parado(timestamptz, boolean)', '252f5a92d85d73dbb2e41be766fd5ae2'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '87741e39937b6609fecb35706c893bfd'),
      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c')) v(f, m)
    join pg_proc p on p.oid = v.f::regprocedure;
  insert into _a09_r (id, ok, got) values ('P03 intocados: a regra do domínio, a leitura de eventos, o vigia, o desfazer, a fonte email, o motivo, o detector e o ob_tick',
    v_n = 11 and v_m = 11, v_n || '/' || v_m);

  select count(*) into v_n from ob_email_higiene_cursor where nome = 'principal';
  insert into _a09_r (id, ok, got) values ('P04 a higiene está no ar (cursor principal); a suíte o estaciona na transação', v_n = 1, v_n::text);
  update ob_email_higiene_cursor set nome = 'zzt-a09-estacionado' where nome = 'principal';

  -- ── U funções puras ──────────────────────────────────────────────────────
  select to_jsonb(l) into v_j from public.ob_email_endereco_limites() l;
  insert into _a09_r (id, ok, got) values ('U01 limites: 2 envios em 30 dias', v_j = '{"bounces_minimos": 2, "janela": "30 days"}'::jsonb, v_j::text);

  v_j := jsonb_build_object(
    'er0',   public.ob_email_endereco_decisao('entrega_recente', 0),
    'er1',   public.ob_email_endereco_decisao('entrega_recente', 1),
    'er2',   public.ob_email_endereco_decisao('entrega_recente', 2),
    'er3',   public.ob_email_endereco_decisao('entrega_recente', 3),
    'ernul', public.ob_email_endereco_decisao('entrega_recente', null),
    'pp1',   public.ob_email_endereco_decisao('provedor_publico', 1),
    'lb1',   public.ob_email_endereco_decisao('dominio_luby', 1),
    'rv1',   public.ob_email_endereco_decisao('revisado_manual', 1),
    'sa1',   public.ob_email_endereco_decisao('so_regiao_sa', 1),
    'sa0',   public.ob_email_endereco_decisao('so_regiao_sa', 0),
    'nul1',  public.ob_email_endereco_decisao(null, 1));
  insert into _a09_r (id, ok, got) values ('U02 decisão: entrega_recente aguarda abaixo de 2 (nulo = 0) e suprime de 2 em diante; as outras exceções suprimem no 1º',
    v_j = '{"er0": "aguardar_2o_bounce", "er1": "aguardar_2o_bounce", "er2": "suprimir_endereco", "er3": "suprimir_endereco",
            "ernul": "aguardar_2o_bounce", "pp1": "suprimir_endereco", "lb1": "suprimir_endereco", "rv1": "suprimir_endereco",
            "sa1": "suprimir_endereco", "sa0": "suprimir_endereco", "nul1": "suprimir_endereco"}'::jsonb,
    v_j::text);

  -- ── fixtures ─────────────────────────────────────────────────────────────
  v_b := date_trunc('second', now()) - interval '10 minutes';
  loop
    select count(*) into v_n from email_events e
     where e.event_type in ('email.bounced', 'email.complained') and e.created_at >= v_b - interval '1 second'
       and e.created_at < v_b + interval '3 seconds';
    exit when v_n = 0;
    v_tent := v_tent + 1;
    if v_tent > 60 then raise exception 'a09: nenhuma janela de 4 s sem evento real nos últimos 11 min'; end if;
    v_b := v_b - interval '1 second';
  end loop;
  v_ate := v_b + interval '2 seconds';
  -- o resumo da carga é GLOBAL (conta os endereços reais da janela também): a base, antes das fixtures, para a C01
  v_base := (public.ob_email_higiene_carga(v_b - interval '31 days', true) -> 'resumo' ->> 'enderecos_aguardando_2o_bounce')::int;

  insert into email_events (id, provider, event_type, provider_message_id, email_to, payload, created_at, dedupe_key)
  select f.id::uuid, 'resend', 'email.bounced', f.pmid, f.para,
         jsonb_build_object('type', 'email.bounced', 'data', jsonb_build_object('to', jsonb_build_array(f.para),
           'bounce', jsonb_build_object('type', f.btype, 'subType', 'General', 'diagnosticCode', jsonb_build_array(f.diag)))),
         f.ts, 'zzt-a09-' || f.id
    from (values
      ('a1e0a009-0000-4000-8000-0000000000a2', v_b - interval '10 days', 'zzt-a09-ph02', 'zzt-a09-2@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-0000000000a3', v_b - interval '2 days', 'zzt-a09-ph03', 'zzt-a09-3b@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-0000000000a4', v_b + interval '4 milliseconds' - interval '30 days', 'zzt-a09-ph04', 'zzt-a09-4@k4-a09.invalid', 'Transient', c_dns_k4),
      -- a5: o de histórico fica 30 dias e 1 ms antes do bounce dele (o da rodada, em 5 ms): 4 ms − 30 dias
      ('a1e0a009-0000-4000-8000-0000000000a5', v_b + interval '4 milliseconds' - interval '30 days', 'zzt-a09-ph05', 'zzt-a09-5@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-0000000000aa', v_b - interval '3 days', 'zzt-a09-ph10', 'zzt-a09-10@k4-a09.invalid', 'Permanent', 'smtp; 550 5.1.1 user unknown'),
      ('a1e0a009-0000-4000-8000-000000000001', v_b + interval '1 millisecond',  'zzt-a09-p01', 'zzt-a09-1@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-000000000002', v_b + interval '2 milliseconds', 'zzt-a09-p02', 'Fulano <ZZT-A09-2@K4-a09.invalid>', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-000000000003', v_b + interval '3 milliseconds', 'zzt-a09-p03', 'zzt-a09-3@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-000000000004', v_b + interval '4 milliseconds', 'zzt-a09-p04', 'zzt-a09-4@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-000000000005', v_b + interval '5 milliseconds', 'zzt-a09-p05', 'zzt-a09-5@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-000000000006', v_b + interval '6 milliseconds', 'zzt-a09-p06', 'zzt-a09-6@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-000000000007', v_b + interval '7 milliseconds', 'zzt-a09-p06', 'zzt-a09-6@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-000000000008', v_b + interval '8 milliseconds', 'zzt-a09-p08', 'zzt-a09-7@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-000000000009', v_b + interval '9 milliseconds', 'zzt-a09-p09', 'zzt-a09-7@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-00000000000a', v_b + interval '10 milliseconds', 'zzt-a09-p10', 'zzt-a09-10@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-00000000000b', v_b + interval '11 milliseconds', 'zzt-a09-p11', 'zzt-a09-8@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-00000000000c', v_b + interval '12 milliseconds', 'zzt-a09-p12', 'zzt-a09-8@k4-a09.invalid', 'Transient', c_dns_k4),
      ('a1e0a009-0000-4000-8000-00000000000d', v_b + interval '13 milliseconds', 'zzt-a09-p13', 'zzt-a09-13@gmail.com', 'Transient',
       'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.1 Failed to establish connection>'),
      ('a1e0a009-0000-4000-8000-00000000000e', v_b + interval '14 milliseconds', 'zzt-a09-p14', 'zzt-a09-14@sosa-a09.invalid', 'Transient',
       'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for sosa-a09.invalid>'),
      ('a1e0a009-0000-4000-8000-00000000000f', v_b + interval '15 milliseconds', 'zzt-a09-p15', 'zzt-a09-15@k4-a09.invalid', 'Transient', c_dns_k4)
    ) as f(id, ts, pmid, para, btype, diag);
  insert into email_events (id, provider, event_type, provider_message_id, email_to, payload, created_at, dedupe_key)
  values ('a1e0a009-0000-4000-8000-0000000000d1', 'resend', 'email.delivered', 'zzt-a09-d1', 'zzt-a09-x@k4-a09.invalid', '{}'::jsonb,
          v_b - interval '5 days', 'zzt-a09-d1');
  insert into ob_suppression (type, value, reason) values ('email', 'zzt-a09-15@k4-a09.invalid', 'manual');

  select string_agg(right(e.event_id::text, 2) || '=' || coalesce(e.categoria, '∅') || '=' || coalesce(e.endereco, '∅'), ',' order by e.ts, e.event_id) into v_x
    from public.ob_email_higiene_eventos_v2(v_b - interval '31 days', null, v_ate, 1000000) e
   where e.event_id::text like 'a1e0a009-%' and e.event_id::text in ('a1e0a009-0000-4000-8000-0000000000a5', 'a1e0a009-0000-4000-8000-0000000000a4',
                                                                     'a1e0a009-0000-4000-8000-0000000000aa', 'a1e0a009-0000-4000-8000-000000000002');
  insert into _a09_r (id, ok, got) values ('R01 fixture: os de histórico na ordem (a4 e a5 no mesmo instante, 30 dias antes de 4 ms) e o de outra categoria fora de invalido_dominio; endereço normalizado',
    v_x = 'a4=invalido_dominio=zzt-a09-4@k4-a09.invalid,a5=invalido_dominio=zzt-a09-5@k4-a09.invalid,'
       || 'aa=' || coalesce(public.ob_bounce_categoria('Permanent', 'General', 'smtp; 550 5.1.1 user unknown'), '∅') || '=zzt-a09-10@k4-a09.invalid,'
       || '02=invalido_dominio=zzt-a09-2@k4-a09.invalid'
    and public.ob_bounce_categoria('Permanent', 'General', 'smtp; 550 5.1.1 user unknown') is distinct from 'invalido_dominio',
    coalesce(v_x, '∅'));

  -- ── C carga (antes das rodadas: elas gravariam o que a carga tem de gravar) ──
  -- O resumo da carga conta como "aguardando" TODO endereço de 1 envio na exceção, inclusive o que já está suprimido
  -- (a15, o manual): a carga não lê ob_suppression para contar. Na rotina, o já suprimido cai em endereco_ja_suprimido
  -- antes da contagem. Os dois contadores têm o mesmo nome e não querem dizer o mesmo (review 9.0, MI1); a função
  -- publicada fica como está. E o resumo é de TODOS os domínios da janela, os reais inclusive (em 09/11 21:41, 8 reais:
  -- mt.gov 6, bitsofstock.com, conceptcompany.com): o exato é a diferença para a base medida antes das fixtures,
  -- 7 = a1, a3, a3b, a5, a6, a10 e a15.
  v_j := public.ob_email_higiene_carga(v_b - interval '31 days', true);
  select d into v_k from jsonb_array_elements(v_j -> 'dominios') d where d ->> 'dominio' = 'k4-a09.invalid';
  insert into _a09_r (id, ok, got) values ('C01 carga (ensaio): o domínio fica na exceção entrega_recente, com 11 endereços; o resumo conta 7 aguardando a mais que a base (a1, a3, a3b, a5, a6, a10 e o a15 já suprimido)',
    v_k ->> 'decisao' = 'so_endereco:entrega_recente' and (v_k ->> 'enderecos')::int = 11
    and (v_j -> 'resumo' ->> 'enderecos_aguardando_2o_bounce')::int - v_base = 7 and v_j -> 'gravado' = 'null'::jsonb,
    coalesce((v_k - 'ultimo_diag')::text, '∅') || ' / ' || coalesce(v_j -> 'resumo' ->> 'enderecos_aguardando_2o_bounce', '∅') || ' − base ' || coalesce(v_base::text, '∅'));
  select count(*) into v_n from jsonb_array_elements(v_j -> 'dominios') d where d ? 'bounces_endereco' or d ? 'ends';
  select count(*) into v_m from jsonb_array_elements(v_j -> 'dominios') d
   where d ->> 'dominio' in ('k4-a09.invalid', 'sosa-a09.invalid', 'gmail.com') and position('@' in d::text) > 0;
  insert into _a09_r (id, ok, got) values ('C02 LGPD: o mapa por endereço e a lista de endereços não saem no retorno da carga', v_n = 0 and v_m = 0, v_n || '/' || v_m);

  for v_tot in 2 .. 3 loop
    begin
      if v_tot = 2 then
        v_c2 := public.ob_email_higiene_carga(v_b - interval '31 days', false);
      else
        v_c2 := public.ob_email_higiene_carga(v_b - interval '31 days', false, '{}'::text[]);
      end if;
      v_cr := v_cr || v_c2::text;
      select string_agg(split_part(s.value, '@', 1) || ':' || coalesce(s.detalhe ->> 'excecao', '-') || ':' || coalesce(s.detalhe ->> 'bounces_endereco', '-')
                        || ':' || coalesce(s.detalhe ->> 'fonte', '-') || ':' || s.reason, ',' order by s.value collate "C")
        into v_x
        from ob_suppression s where s.value like 'zzt-a09-%';
      raise exception using errcode = 'ZA901', message = coalesce(v_x, '∅');
    exception
      when sqlstate 'ZA901' then
        get stacked diagnostics v_x = message_text;
      when others then
        v_x := 'ERRO ' || sqlstate || ' ' || left(sqlerrm, 300);
    end;
    insert into _a09_r (id, ok, got) values ('C0' || (v_tot + 1) || ' carga real (' || v_tot || ' argumentos): grava a2, a4, a7, a8 (2 envios) e gmail/sosa (1º); não grava a1, a3, a3b, a5, a6, a10; a15 manual fica',
      v_x = 'zzt-a09-13:provedor_publico:1:carga:bounce,zzt-a09-14:so_regiao_sa:1:carga:bounce,zzt-a09-15:-:-:-:manual,'
         || 'zzt-a09-2:entrega_recente:2:carga:bounce,zzt-a09-4:entrega_recente:2:carga:bounce,'
         || 'zzt-a09-7:entrega_recente:2:carga:bounce,zzt-a09-8:entrega_recente:2:carga:bounce',
      coalesce(v_x, '∅'));
  end loop;

  -- ── D ensaio da rotina (cursor próprio) ──────────────────────────────────
  insert into ob_email_higiene_cursor (nome, ultimo_created_at, ultimo_id) values ('principal', v_b, c_nil);
  v_d := public.ob_email_higiene_tick(true, null, v_b + interval '12 milliseconds');
  insert into _a09_r (id, ok, got) values ('D01 ensaio da 1ª rodada: 11 eventos, 3 endereços suprimidos, 8 aguardando o 2º bounce',
    (v_d - 'lista' - 'de' - 'ate' - 'cursor') = '{"ok": true, "dry_run": true, "eventos": 11, "dominios": 0, "dominios_ja_suprimidos": 0,
      "enderecos": 3, "enderecos_ja_suprimidos": 0, "enderecos_aguardando_2o_bounce": 8, "excecoes": {"entrega_recente": 11},
      "sem_dominio": 0, "outros_bounces": 0, "reclamacoes": 0, "reclamacoes_ja_registradas": 0, "restante": false, "disparo": null}'::jsonb,
    (v_d - 'lista')::text);
  select string_agg(right(x ->> 'event_id', 2) || '=' || (x ->> 'acao') || ':' || coalesce(x ->> 'bounces_endereco', '-'), ',' order by o.n) into v_x
    from jsonb_array_elements(v_d -> 'lista') with ordinality o(x, n);
  insert into _a09_r (id, ok, got) values ('D02 ensaio: a decisão de cada evento, com a contagem do endereço',
    v_x = '01=aguardar_2o_bounce:1,02=suprimir_endereco:2,03=aguardar_2o_bounce:1,04=suprimir_endereco:2,05=aguardar_2o_bounce:1,'
       || '06=aguardar_2o_bounce:1,07=aguardar_2o_bounce:1,08=aguardar_2o_bounce:1,09=suprimir_endereco:2,0a=aguardar_2o_bounce:1,'
       || '0b=aguardar_2o_bounce:1',
    coalesce(v_x, '∅'));
  select count(*) into v_n from ob_suppression s where s.value like 'zzt-a09-%' and s.reason = 'bounce';
  select to_jsonb(c.ultimo_created_at = v_b and c.ultimo_id = c_nil and c.ultima_rodada_em is null) into v_k from ob_email_higiene_cursor c where c.nome = 'principal';
  insert into _a09_r (id, ok, got) values ('D03 ensaio não grava supressão nem move o cursor', v_n = 0 and v_k = 'true'::jsonb, v_n || '/' || coalesce(v_k::text, '∅'));

  -- ── T rodadas reais ──────────────────────────────────────────────────────
  v_t1 := public.ob_email_higiene_tick(false, null, v_b + interval '12 milliseconds');
  insert into _a09_r (id, ok, got) values ('T01 1ª rodada real: as mesmas contagens e a mesma lista do ensaio',
    (v_t1 - 'lista' - 'de' - 'ate' - 'cursor' - 'dry_run') = (v_d - 'lista' - 'de' - 'ate' - 'cursor' - 'dry_run')
    and v_t1 -> 'lista' = v_d -> 'lista' and (v_t1 ->> 'dry_run')::boolean = false,
    (v_t1 - 'lista')::text);
  select string_agg(split_part(s.value, '@', 1) || ':' || (s.detalhe ->> 'excecao') || ':' || (s.detalhe ->> 'bounces_endereco') || ':'
                    || right(s.detalhe ->> 'event_id', 2) || ':' || (s.detalhe ->> 'fonte') || ':' || s.origem, ',' order by s.value collate "C") into v_x
    from ob_suppression s where s.value like 'zzt-a09-%' and s.reason = 'bounce';
  insert into _a09_r (id, ok, got) values ('T02 1ª rodada: suprime a2, a4 (borda de 30 dias inclusiva) e a7 no 2º envio, com a contagem e o evento do 2º',
    v_x = 'zzt-a09-2:entrega_recente:2:02:higiene:dominio_morto_endereco,zzt-a09-4:entrega_recente:2:04:higiene:dominio_morto_endereco,'
       || 'zzt-a09-7:entrega_recente:2:09:higiene:dominio_morto_endereco',
    coalesce(v_x, '∅'));
  insert into _a09_r (id, ok, got) values ('T03 1 bounce não suprime: a1; outro endereço do domínio não conta (a3); fora da janela (a5); mesmo envio (a6); outra categoria (a10); a8 ainda não',
    not public.ob_is_suppressed('zzt-a09-1@k4-a09.invalid', 'email')
    and not public.ob_is_suppressed('zzt-a09-3@k4-a09.invalid', 'email')
    and not public.ob_is_suppressed('zzt-a09-3b@k4-a09.invalid', 'email')
    and not public.ob_is_suppressed('zzt-a09-5@k4-a09.invalid', 'email')
    and not public.ob_is_suppressed('zzt-a09-6@k4-a09.invalid', 'email')
    and not public.ob_is_suppressed('zzt-a09-10@k4-a09.invalid', 'email')
    and not public.ob_is_suppressed('zzt-a09-8@k4-a09.invalid', 'email')
    and not public.ob_is_suppressed('outra.pessoa@k4-a09.invalid', 'email')
    and public.ob_is_suppressed('zzt-a09-2@k4-a09.invalid', 'email')
    and public.ob_is_suppressed('zzt-a09-4@k4-a09.invalid', 'email')
    and public.ob_is_suppressed('zzt-a09-7@k4-a09.invalid', 'email'),
    'ver a expressão');
  select c.ultimo_created_at::text || '|' || c.ultimo_id::text, c.ultima_rodada_em into v_x, v_r1 from ob_email_higiene_cursor c where c.nome = 'principal';
  insert into _a09_r (id, ok, got) values ('T04 o cursor andou até o 1º bounce de a8 (11 ms): a 2ª rodada não o relê pelo cursor',
    v_x = (v_b + interval '11 milliseconds')::text || '|a1e0a009-0000-4000-8000-00000000000b' and v_r1 is not null
    and (select (c.ultimo_resultado ->> 'enderecos_aguardando_2o_bounce')::int from ob_email_higiene_cursor c where c.nome = 'principal') = 8,
    coalesce(v_x, '∅'));

  v_t2 := public.ob_email_higiene_tick(false, null, v_ate);
  select string_agg(right(x ->> 'event_id', 2) || '=' || (x ->> 'acao') || ':' || coalesce(x ->> 'excecao', '-') || ':' || coalesce(x ->> 'bounces_endereco', '-'),
                    ',' order by o.n) into v_x
    from jsonb_array_elements(v_t2 -> 'lista') with ordinality o(x, n);
  insert into _a09_r (id, ok, got) values ('T05 2ª rodada: a8 suprimido no 2º (o 1º veio da rodada anterior, pela releitura); gmail e sosa no 1º; a15 já suprimido',
    v_x = '0c=suprimir_endereco:entrega_recente:2,0d=suprimir_endereco:provedor_publico:1,0e=suprimir_endereco:so_regiao_sa:1,'
       || '0f=endereco_ja_suprimido:entrega_recente:-'
    and (v_t2 ->> 'eventos')::int = 4 and (v_t2 ->> 'enderecos')::int = 3 and (v_t2 ->> 'enderecos_aguardando_2o_bounce')::int = 0
    and (v_t2 ->> 'enderecos_ja_suprimidos')::int = 1
    and v_t2 -> 'excecoes' = '{"entrega_recente": 2, "provedor_publico": 1, "so_regiao_sa": 1}'::jsonb,
    coalesce(v_x, '∅') || ' / ' || (v_t2 - 'lista')::text);
  select string_agg(split_part(s.value, '@', 1) || ':' || (s.detalhe ->> 'excecao') || ':' || (s.detalhe ->> 'bounces_endereco') || ':'
                    || right(s.detalhe ->> 'event_id', 2), ',' order by s.value collate "C") into v_x
    from ob_suppression s where s.value like 'zzt-a09-%' and s.reason = 'bounce';
  insert into _a09_r (id, ok, got) values ('T06 depois das duas rodadas: 6 endereços suprimidos (a2, a4, a7, a8, gmail, sosa), o manual intacto',
    v_x = 'zzt-a09-13:provedor_publico:1:0d,zzt-a09-14:so_regiao_sa:1:0e,zzt-a09-2:entrega_recente:2:02,zzt-a09-4:entrega_recente:2:04,'
       || 'zzt-a09-7:entrega_recente:2:09,zzt-a09-8:entrega_recente:2:0c'
    and exists (select 1 from ob_suppression s where s.type = 'email' and s.value = 'zzt-a09-15@k4-a09.invalid' and s.reason = 'manual' and s.origem is null),
    coalesce(v_x, '∅'));
  insert into _a09_r (id, ok, got) values ('T07 o domínio da exceção nunca é suprimido inteiro',
    not exists (select 1 from ob_suppression s where s.type = 'domain' and s.value in ('k4-a09.invalid', 'sosa-a09.invalid')), '');

  -- ── I releitura (cursor voltado) ─────────────────────────────────────────
  select count(*) into v_m from ob_suppression s where s.value like 'zzt-a09-%';
  update ob_email_higiene_cursor set ultimo_created_at = v_b, ultimo_id = c_nil where nome = 'principal';
  v_i1 := public.ob_email_higiene_tick(false, null, v_ate);
  select count(*) into v_n from ob_suppression s where s.value like 'zzt-a09-%';
  select string_agg(right(x ->> 'event_id', 2), ',' order by o.n) filter (where x ->> 'acao' = 'aguardar_2o_bounce') into v_x
    from jsonb_array_elements(v_i1 -> 'lista') with ordinality o(x, n);
  insert into _a09_r (id, ok, got) values ('I01 releitura dos mesmos eventos: os suprimidos viram "já", os de 1 bounce seguem aguardando com 1, nada novo',
    (v_i1 ->> 'eventos')::int = 15 and (v_i1 ->> 'enderecos')::int = 0 and (v_i1 ->> 'enderecos_ja_suprimidos')::int = 9
    and (v_i1 ->> 'enderecos_aguardando_2o_bounce')::int = 6 and v_x = '01,03,05,06,07,0a' and v_n = v_m
    and not exists (select 1 from jsonb_array_elements(v_i1 -> 'lista') x where x ->> 'acao' = 'aguardar_2o_bounce' and (x ->> 'bounces_endereco')::int <> 1),
    coalesce(v_x, '∅') || ' / ' || (v_i1 - 'lista')::text);

  -- ── L LGPD ───────────────────────────────────────────────────────────────
  select count(*) into v_n from ob_suppression s
   where s.value like 'zzt-a09-%' and position('@' in coalesce(s.detalhe::text, '')) > 0;
  insert into _a09_r (id, ok, got) values ('L01 nenhum endereço no retorno das rodadas (ensaio, reais, releitura), no das duas cargas reais nem no detalhe das supressões',
    position('@' in v_d::text) = 0 and length(v_cr) > 0 and position('@' in v_cr) = 0 and position('@' in v_t1::text) = 0 and position('@' in v_t2::text) = 0 and position('@' in v_i1::text) = 0
    and position('@' in coalesce((select c.ultimo_resultado::text from ob_email_higiene_cursor c where c.nome = 'principal'), '')) = 0
    and v_n = 0,
    v_n::text);

  -- ── placar ───────────────────────────────────────────────────────────────
  select count(*), coalesce(array_agg(a.id || ' => ' || coalesce(a.got, '∅') order by a.n) filter (where not coalesce(a.ok, false)), '{}')
    into v_tot, v_falhas
    from _a09_r a;
  raise exception 'PLACAR alertas_09: %', jsonb_build_object(
    'ok', v_tot = c_esperadas and cardinality(v_falhas) = 0,
    'asserts', v_tot, 'esperadas', c_esperadas,
    'passaram', v_tot - cardinality(v_falhas),
    'falhas', to_jsonb(v_falhas),
    'janela', v_b, 'tentativas', v_tent,
    'ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
end
$suite$;
