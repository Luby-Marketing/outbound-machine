-- =============================================================================
-- Suíte da tarefa 4.0 de prd-alertas-acionaveis — higiene de 10 min: supressão de domínio morto (com as exceções
-- do RF-13 e a regra por região de envio), reclamação de spam como disparo único, cursor idempotente, carga
-- inicial, desfazer com memória e o vigia da rotina. Cobre os três trechos de motor/alertas_04_higiene_email.sql.
--
-- Padrão do repo: um único `do $suite$ … $suite$;` que termina SEMPRE em raise exception 'PLACAR {...}' — a
-- transação inteira volta, sem resíduo (fixtures, supressões, cursor, ob_alert_log, o cron de teste e a fila do
-- pg_net, que é transacional: nada é enviado). Rodar pelo envelope que prova "rodou este arquivo" (md5 do texto LF).
-- O texto não usa as palavras que o execute_sql do MCP recusa: o desfazer é chamado, nunca escrito.
--
-- Quando rodar: fora dos minutos 00/15/30/45, dos minutos x0 (o cron ob_email_higiene) e de 12:00–12:10 UTC. A suíte
-- não toca ob_tick nem campanha viva. Desde o go-live (06/11 16:24) a P06 confere o cron e o cursor no ar e a suíte
-- os ESTACIONA dentro da transação (cursor renomeado, cron desagendado): o raise final devolve os dois intactos.
--
-- Fixtures: eventos de email_events numa janela de 2 s, 10 min atrás (a suíte confere antes que não há evento real
-- de bounce/reclamação nela e anda 1 s para trás até achar uma limpa), mais um bounce "de histórico" 1 dia antes; ids
-- a1e0a004-0000-4000-8000-0000000000NN, provider_message_id 'zzt-a04-…', destinatários 'zzt-a04-N@<domínio>-a04.invalid'
-- (e dois endereços fictícios em gmail.com e luby.com.br para as exceções). A região do envio vem de linhas de
-- email_outbox da fixture, com uma caixa real de cada região (lubysoftware.com = sa-east-1, nearsmarter.com =
-- us-east-1; só referência, nada nelas muda). Uma campanha "[TESTE a04] higiene" PAUSADA com 1 matrícula. A
-- reclamação "do motor" aponta para um email_outbox real (só leitura: o nome da campanha e a caixa entram no texto;
-- o endereço do lead NÃO pode entrar — asserção L01). O vigia é testado com um cron ob_email_higiene criado dentro
-- da transação (volta no raise final; o pg_cron não vê linha não commitada).
-- Blocos: P estrutura · U funções puras · S sem cursor · C carga · D ensaio da rotina · E erros do disparo ·
--         T rodada real · B trava · I idempotência · Q empate do cursor · X desfazer · V vigia · L LGPD.
--
-- Desde a 9.0 (09/11, K4) esta suíte NÃO basta sozinha para mudança na higiene: aqui a exceção entrega_recente só é
-- vista no 1º bounce (C07, D01, D03, T01, T02, T04 e I02 provam que ela é CLASSIFICADA e que o endereço AGUARDA o 2º).
-- O caminho "entrega_recente → suprime o endereço no 2º bounce" (a contagem, a janela, a releitura) vive na
-- motor/alertas_09_endereco_2o_bounce.test.sql. Toda mudança na rotina, nas cargas ou na regra do domínio roda as
-- DUAS, cada uma do arquivo.
-- =============================================================================
do $suite$
declare
  c_esperadas constant integer := 59;
  v_t0     timestamptz := clock_timestamp();
  v_b      timestamptz;
  v_ate    timestamptz;
  v_tent   integer := 0;
  v_j      jsonb;
  v_k      jsonb;
  v_x      text;
  v_y      text;
  v_n      integer;
  v_m      integer;
  v_i      integer;
  v_tot    integer;
  v_falhas text[];
  v_pmid   text;
  v_camp   text;
  v_caixa  text;
  v_lead   text;
  v_src    text;
  v_cid    uuid := 'a1e0a004-0000-4000-8000-00000000c001';
  v_sid    uuid := 'a1e0a004-0000-4000-8000-00000000c002';
  v_lid    uuid := 'a1e0a004-0000-4000-8000-00000000c003';
  v_stid   uuid := 'a1e0a004-0000-4000-8000-00000000c004';
  v_eid    uuid;
  v_snd_sa uuid;
  v_snd_us uuid;
  v_q0     bigint;
  v_d      jsonb;
  v_r1     timestamptz;
  v_lk     integer;
  c_nil    constant uuid := '00000000-0000-0000-0000-000000000000';
begin
  create temp table _a04_r (n serial, id text, ok boolean, got text);
  -- chamadas à edge {mode:event} enfileiradas no pg_net depois do início da suíte (as nossas não são commitadas:
  -- só esta transação as vê, e nada sai)
  select coalesce(max(q.id), 0) into v_q0 from net.http_request_queue q;
  create function pg_temp._a04_chamadas(p_q0 bigint) returns bigint language sql as $f$
    select count(*) from net.http_request_queue q
     where q.id > p_q0 and q.url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-engine-alert'
       and convert_from(q.body, 'UTF8')::jsonb ->> 'mode' = 'event' and q.headers ? 'x-li-secret' $f$;

  -- ── P estrutura ──────────────────────────────────────────────────────────
  -- 06/11 (tarefa 7.0): a fonte email da P01 é o corpo final 83fc5bdf (6.0: a sonda de respostas)
-- 11/11 (tarefa 10.0): fonte email 0ad45f1c e motivo 30d968d5 (chave resend_webhook_parado, 10 + 10b)
  -- 09/11 (tarefa 8.0): fonte email 561c2823 (chave email_events_parado)
  -- 09/11 (tarefa 9.0, K4): rotina 8a16d920 e cargas 14722782/94458aa8 (endereço da exceção entrega_recente só no 2º bounce)
  select string_agg(p.oid::regprocedure::text || '=' || left(md5(p.prosrc), 8), ',' order by p.oid::regprocedure::text collate "C") into v_x
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('ob_email_endereco', 'ob_email_higiene_eventos', 'ob_email_higiene_eventos_v2', 'ob_email_ultima_entrega',
                       'ob_email_excecao_dominio', 'ob_email_reclamacao_texto', 'ob_email_higiene_tick', 'ob_email_higiene_carga',
                       'ob_desfazer_supressao_dominio', 'ob_email_higiene_vigia', 'ob_email_health_alerts');
  insert into _a04_r (id, ok, got) values ('P01 md5 dos 13 corpos = os quatro trechos de alertas_04_higiene_email.sql (e o detector com o vigia)', v_x =
    'ob_desfazer_supressao_dominio(text)=3a75f470,'
    || 'ob_email_endereco(text)=eba54698,'
    || 'ob_email_excecao_dominio(text,timestamp with time zone,timestamp with time zone)=16416f15,'
    || 'ob_email_excecao_dominio(text,timestamp with time zone,timestamp with time zone,boolean)=4d8c726e,'
    || 'ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)=0ad45f1c,'
    || 'ob_email_higiene_carga(timestamp with time zone,boolean)=14722782,'
    || 'ob_email_higiene_carga(timestamp with time zone,boolean,text[])=94458aa8,'
    || 'ob_email_higiene_eventos(timestamp with time zone,uuid,timestamp with time zone,integer)=c9fb3a9d,'
    || 'ob_email_higiene_eventos_v2(timestamp with time zone,uuid,timestamp with time zone,integer)=8da6fbf1,'
    || 'ob_email_higiene_tick(boolean,timestamp with time zone,timestamp with time zone)=8a16d920,'
    || 'ob_email_higiene_vigia(timestamp with time zone)=c0c5cbec,'
    || 'ob_email_reclamacao_texto(text,timestamp with time zone)=3e50bc4e,'
    || 'ob_email_ultima_entrega(text[],timestamp with time zone,timestamp with time zone)=dcafc4bc', v_x);

  select count(*) filter (where has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute')),
         count(*) filter (where not has_function_privilege('service_role', p.oid, 'execute'))
    into v_n, v_m
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('ob_email_endereco', 'ob_email_higiene_eventos', 'ob_email_higiene_eventos_v2', 'ob_email_ultima_entrega',
                       'ob_email_excecao_dominio', 'ob_email_reclamacao_texto', 'ob_email_higiene_tick', 'ob_email_higiene_carga',
                       'ob_desfazer_supressao_dominio', 'ob_email_higiene_vigia');
  select count(*) into v_i
    from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
   where c.oid in ('public.ob_dominios_publicos'::regclass, 'public.ob_email_higiene_cursor'::regclass, 'public.ob_email_regiao_envio'::regclass)
     and a.grantee in (0, 'anon'::regrole::oid, 'authenticated'::regrole::oid);
  select count(*) into v_tot from pg_class c
   where c.oid in ('public.ob_dominios_publicos'::regclass, 'public.ob_email_higiene_cursor'::regclass, 'public.ob_email_regiao_envio'::regclass)
     and c.relrowsecurity;
  insert into _a04_r (id, ok, got) values ('P02 funções só para service_role; as 3 tabelas novas com RLS e sem privilégio para public/anon/authenticated',
    v_n = 0 and v_m = 0 and v_i = 0 and v_tot = 3, v_n || '/' || v_m || '/' || v_i || '/' || v_tot);

  select string_agg(c.column_name || ':' || c.data_type || ':' || c.is_nullable, ',' order by c.column_name) into v_x
    from information_schema.columns c
   where c.table_schema = 'public' and c.table_name = 'ob_suppression' and c.column_name in ('origem', 'detalhe');
  select pg_get_constraintdef(oid) into v_y from pg_constraint where conname = 'ob_suppression_reason_check';
  insert into _a04_r (id, ok, got) values ('P03 ob_suppression ganhou origem/detalhe anuláveis e o CHECK de reason não mudou',
    v_x = 'detalhe:jsonb:YES,origem:text:YES'
    and v_y = 'CHECK ((reason = ANY (ARRAY[''unsubscribe''::text, ''bounce''::text, ''complaint''::text, ''manual''::text, ''concorrente''::text])))',
    v_x || ' / ' || v_y);

  -- os 'revisado' crescem com a operação (21 da carga de 06/11 + cada desfazer): fora da conta da semente
  select count(*) filter (where grupo <> 'revisado'), count(*) filter (where grupo = 'brasil'), count(*) filter (where grupo = 'luby') into v_n, v_m, v_i
    from ob_dominios_publicos;
  select count(*) into v_tot from ob_dominios_publicos
   where dominio in ('gmail.com', 'googlemail.com', 'outlook.com', 'hotmail.com', 'live.com', 'yahoo.com', 'icloud.com', 'aol.com',
                     'proton.me', 'protonmail.com', 'gmx.com', 'zoho.com', 'yandex.com', 'mail.com',
                     'uol.com.br', 'bol.com.br', 'terra.com.br', 'ig.com.br', 'globo.com', 'r7.com', 'hotmail.com.br',
                     'outlook.com.br', 'yahoo.com.br', 'oi.com.br', 'zipmail.com.br', 'yahoo.co.in');
  select pg_get_constraintdef(oid) into v_y from pg_constraint where conname = 'ob_dominios_publicos_grupo_check';
  insert into _a04_r (id, ok, got) values ('P04 semente: 135 domínios (yahoo.co.in incluído), 22 brasileiros, 7 da Luby; grupo aceita revisado',
    v_n = 135 and v_tot = 26 and v_m = 22 and v_i = 7
    and v_y = 'CHECK ((grupo = ANY (ARRAY[''global''::text, ''regional''::text, ''brasil''::text, ''luby''::text, ''revisado''::text])))',
    v_n || '/' || v_tot || '/' || v_m || '/' || v_i || ' ' || v_y);

  select count(*) into v_n from ob_suppression s join ob_dominios_publicos p on p.dominio = s.value where s.type = 'domain';
  insert into _a04_r (id, ok, got) values ('P05 RF-13 no banco real: nenhum domínio de ob_dominios_publicos suprimido inteiro', v_n = 0, v_n::text);

  select count(*) into v_n from ob_email_higiene_cursor where nome = 'principal';
  select count(*) into v_m from cron.job
   where jobname = 'ob_email_higiene' and schedule = '*/10 * * * *' and command = 'select public.ob_email_higiene_tick(false)' and active;
  insert into _a04_r (id, ok, got) values ('P06 no ar (4.5): cursor principal e cron ob_email_higiene */10 ativo; a suíte os estaciona na transação',
    v_n = 1 and v_m = 1, v_n || '/' || v_m);
  -- estaciona o estado vivo: tudo volta no raise final (o pg_cron não vê o que não foi commitado)
  update ob_email_higiene_cursor set nome = 'zzt-a04-estacionado' where nome = 'principal';
  if v_m = 1 then perform cron.unschedule('ob_email_higiene'); end if;

  select string_agg(r.dominio_envio || '=' || r.regiao, ',' order by r.dominio_envio collate "C") into v_x from ob_email_regiao_envio r;
  insert into _a04_r (id, ok, got) values ('P07 região de envio: os 6 domínios lubysoftware/luby na sa-east-1, nearsmarter.com na us-east-1',
    v_x = 'luby.co=sa-east-1,luby.com.br=sa-east-1,lubysoftware.co=sa-east-1,lubysoftware.com=sa-east-1,lubysoftware.com.br=sa-east-1,'
       || 'lubysoftware.tech=sa-east-1,nearsmarter.com=us-east-1', coalesce(v_x, '∅'));

  select count(*) into v_n
    from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
   where c.oid in ('public.ob_dominios_publicos'::regclass, 'public.ob_email_higiene_cursor'::regclass, 'public.ob_email_regiao_envio'::regclass)
     and a.grantee = 'service_role'::regrole::oid and a.privilege_type not in ('SELECT', 'INSERT', 'UPDATE');
  -- B2 mexe só nos 4 privilégios fora de RLS; os outros 4 (ler, inserir, alterar e o quarto de escrita) ficam
  select count(*) filter (where a.privilege_type in ('TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN')),
         count(*) filter (where a.privilege_type in ('SELECT', 'INSERT', 'UPDATE')),
         count(*)
    into v_m, v_i, v_tot
    from pg_class c, aclexplode(c.relacl) a
   where c.oid = 'public.ob_suppression'::regclass and a.grantee in ('anon'::regrole::oid, 'authenticated'::regrole::oid);
  insert into _a04_r (id, ok, got) values ('P08 B1: service_role só lê/insere/altera nas tabelas novas; B2: ob_suppression sem TRUNCATE/REFERENCES/TRIGGER/MAINTAIN para anon/authenticated',
    v_n = 0 and v_m = 0 and v_i = 6 and v_tot = 8, v_n || ' / ' || v_m || ' / ' || v_i || ' / ' || v_tot);

  -- ── U funções puras ──────────────────────────────────────────────────────
  insert into _a04_r (id, ok, got) values ('U01 ob_email_endereco: nome <…>, lista json, sem arroba, ponto final',
    public.ob_email_endereco('Fulano de Tal <Zzt.A04@Exemplo-A04.invalid>') = 'zzt.a04@exemplo-a04.invalid'
    and public.ob_email_endereco('["zzt@b-a04.invalid"]') = 'zzt@b-a04.invalid'
    and public.ob_email_endereco('sem arroba') is null
    and public.ob_email_endereco(null) is null
    and public.ob_email_endereco('zzt@c-a04.invalid.') = 'zzt@c-a04.invalid',
    coalesce(public.ob_email_endereco('Fulano de Tal <Zzt.A04@Exemplo-A04.invalid>'), '∅'));

  v_j := jsonb_build_object(
    'borda30',   public.ob_email_excecao_dominio(null, timestamptz '2031-01-31 12:00' - interval '30 days', timestamptz '2031-01-31 12:00', true),
    'fora30',    public.ob_email_excecao_dominio(null, timestamptz '2031-01-31 12:00' - interval '30 days' - interval '1 microsecond', timestamptz '2031-01-31 12:00', true),
    'depois',    public.ob_email_excecao_dominio(null, timestamptz '2031-02-05 12:00', timestamptz '2031-01-31 12:00', true),
    'nunca',     public.ob_email_excecao_dominio(null, null, timestamptz '2031-01-31 12:00', true),
    'brasil',    public.ob_email_excecao_dominio('brasil', null, timestamptz '2031-01-31 12:00', true),
    'global',    public.ob_email_excecao_dominio('global', timestamptz '2031-01-31 12:00', timestamptz '2031-01-31 12:00', true),
    'luby',      public.ob_email_excecao_dominio('luby', null, timestamptz '2031-01-31 12:00', true));
  insert into _a04_r (id, ok, got) values ('U02 regra do RF-13: borda de 30 dias inclusive, entrega depois, grupo antes da entrega',
    v_j = '{"borda30": "entrega_recente", "fora30": null, "depois": "entrega_recente", "nunca": null, "brasil": "provedor_publico", "global": "provedor_publico", "luby": "dominio_luby"}'::jsonb,
    v_j::text);

  select count(*) into v_n from public.ob_email_ultima_entrega('{}'::text[], null, null);
  select count(*) into v_m from public.ob_email_ultima_entrega(null, null, null);
  begin perform public.ob_email_ultima_entrega(array['x-a04.invalid'], null, now()); v_x := 'sem erro'; exception when others then v_x := sqlstate; end;
  begin perform public.ob_email_higiene_eventos_v2(null, null, now()); v_y := 'sem erro'; exception when others then v_y := sqlstate; end;
  insert into _a04_r (id, ok, got) values ('U03 lista vazia = nada a ler; janela nula com domínio = 22023 (as duas leituras)',
    v_n = 0 and v_m = 0 and v_x = '22023' and v_y = '22023', v_n || '/' || v_m || '/' || v_x || '/' || v_y);

  v_j := jsonb_build_object(
    'so_sa',       public.ob_email_excecao_dominio(null, null, timestamptz '2031-01-31 12:00', false),
    'so_sa_nulo',  public.ob_email_excecao_dominio(null, null, timestamptz '2031-01-31 12:00', null),
    'us_falhou',   public.ob_email_excecao_dominio(null, null, timestamptz '2031-01-31 12:00', true),
    'revisado',    public.ob_email_excecao_dominio('revisado', null, timestamptz '2031-01-31 12:00', true),
    'entrega_sa',  public.ob_email_excecao_dominio(null, timestamptz '2031-01-30 12:00', timestamptz '2031-01-31 12:00', false),
    'publico_sa',  public.ob_email_excecao_dominio('brasil', null, timestamptz '2031-01-31 12:00', false));
  insert into _a04_r (id, ok, got) values ('U04 região (A1) e revisado (M1): só sa-east-1 = so_regiao_sa; us-east-1 falhou = domínio; revisado nunca vira provedor_publico',
    v_j = '{"so_sa": "so_regiao_sa", "so_sa_nulo": "so_regiao_sa", "us_falhou": null, "revisado": "revisado_manual", "entrega_sa": "entrega_recente", "publico_sa": "provedor_publico"}'::jsonb,
    v_j::text);

  -- ── fixtures ─────────────────────────────────────────────────────────────
  v_b := date_trunc('second', now()) - interval '10 minutes';
  loop
    select count(*) into v_n from email_events e
     where e.event_type in ('email.bounced', 'email.complained') and e.created_at >= v_b - interval '1 second'
       and e.created_at < v_b + interval '3 seconds';
    exit when v_n = 0;
    v_tent := v_tent + 1;
    if v_tent > 60 then raise exception 'a04: nenhuma janela de 4 s sem evento real nos últimos 11 min'; end if;
    v_b := v_b - interval '1 second';
  end loop;
  v_ate := v_b + interval '2 seconds';

  select o.resend_email_id, c.name, s.from_email, lower(o.lead_email) into v_pmid, v_camp, v_caixa, v_lead
    from email_outbox o
    join ob_enrollments en on en.id = o.ob_enrollment_id
    join ob_campaigns c on c.id = en.campaign_id
    join email_senders s on s.id = o.sender_id
   where o.resend_email_id is not null and o.lead_email like '%@%'
   limit 1;
  select s.id into v_snd_sa from email_senders s where split_part(lower(s.from_email), '@', 2) = 'lubysoftware.com' order by s.created_at limit 1;
  select s.id into v_snd_us from email_senders s where split_part(lower(s.from_email), '@', 2) = 'nearsmarter.com' order by s.created_at limit 1;

  insert into email_events (id, provider, event_type, provider_message_id, email_to, payload, created_at, dedupe_key)
  select f.id::uuid, 'resend', f.tipo, f.pmid, f.para,
         case when f.tipo = 'email.bounced'
              then jsonb_build_object('type', f.tipo, 'data', jsonb_build_object('to', jsonb_build_array(f.para),
                     'bounce', jsonb_build_object('type', f.btype, 'subType', 'General', 'diagnosticCode', jsonb_build_array(f.diag))))
              else jsonb_build_object('type', f.tipo, 'data', jsonb_build_object('to', jsonb_build_array(f.para))) end,
         v_b + f.ms * interval '1 millisecond', 'zzt-a04-' || f.id
    from (values
      ('a1e0a004-0000-4000-8000-000000000001', 1,  'email.bounced', 'zzt-a04-p01', 'zzt-a04-1@morto-a04.invalid', 'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for zzt-a04-9@morto-a04.invalid>'),
      ('a1e0a004-0000-4000-8000-000000000002', 2,  'email.bounced', 'zzt-a04-p02', 'zzt-a04-2@morto-a04.invalid', 'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for morto-a04.invalid>'),
      ('a1e0a004-0000-4000-8000-000000000003', 3,  'email.bounced', 'zzt-a04-p03', 'zzt-a04-3@gmail.com',         'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.1 Failed to establish connection>'),
      ('a1e0a004-0000-4000-8000-000000000004', 4,  'email.bounced', 'zzt-a04-p04', 'zzt-a04-4@luby.com.br',       'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.2 Connection timed out>'),
      ('a1e0a004-0000-4000-8000-000000000005', 5,  'email.bounced', 'zzt-a04-p05', 'Fulano <ZZT-A04-5@Entrega-A04.invalid>', 'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for entrega-a04.invalid>'),
      ('a1e0a004-0000-4000-8000-000000000006', 6,  'email.bounced', 'zzt-a04-p06', 'zzt-a04-6@velha-a04.invalid', 'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for velha-a04.invalid>'),
      ('a1e0a004-0000-4000-8000-000000000007', 7,  'email.bounced', 'zzt-a04-p07', 'zzt-a04-7@depois-a04.invalid', 'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.1 Failed to establish connection>'),
      ('a1e0a004-0000-4000-8000-000000000008', 8,  'email.bounced', 'zzt-a04-p08', 'zzt-a04-8@ja-a04.invalid',    'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for ja-a04.invalid>'),
      ('a1e0a004-0000-4000-8000-000000000009', 9,  'email.bounced', 'zzt-a04-p09', 'zzt-a04-9@outro-a04.invalid', 'Permanent', 'smtp; 550 5.1.1 user unknown'),
      ('a1e0a004-0000-4000-8000-00000000000a', 10, 'email.bounced', 'zzt-a04-p10', 'zzt-a04-10@exo-a04.invalid', 'Transient', 'smtp; 550 5.4.316 Message expired, unable to deliver in 840 minutes. Failed to establish connection'),
      ('a1e0a004-0000-4000-8000-00000000000b', 11, 'email.bounced', 'zzt-a04-p11', 'sem-arroba-a04',              'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for x-a04.invalid>'),
      ('a1e0a004-0000-4000-8000-00000000000c', 12, 'email.bounced', 'zzt-a04-p12', 'zzt-a04-12@empate1-a04.invalid', 'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for empate1-a04.invalid>'),
      ('a1e0a004-0000-4000-8000-00000000000d', 12, 'email.bounced', 'zzt-a04-p13', 'zzt-a04-13@empate2-a04.invalid', 'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for empate2-a04.invalid>'),
      ('a1e0a004-0000-4000-8000-00000000000e', 14, 'email.complained', v_pmid,     'zzt-a04-14@reclama-a04.invalid', null, null),
      ('a1e0a004-0000-4000-8000-00000000000f', 15, 'email.complained', 'zzt-a04-fora', 'zzt-a04-15@reclama-a04.invalid', null, null),
      ('a1e0a004-0000-4000-8000-000000000010', 16, 'email.bounced', 'zzt-a04-p16', 'zzt-a04-16@gmail.com',        'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.1 Failed to establish connection>'),
      ('a1e0a004-0000-4000-8000-000000000011', 17, 'email.bounced', 'zzt-a04-p17', 'zzt-a04-17@sosa-a04.invalid', 'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for sosa-a04.invalid>'),
      ('a1e0a004-0000-4000-8000-000000000012', 18, 'email.bounced', 'zzt-a04-p18', 'zzt-a04-18@revisado-a04.invalid', 'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for revisado-a04.invalid>'),
      ('a1e0a004-0000-4000-8000-000000000013', 19, 'email.bounced', 'zzt-a04-p19', 'zzt-a04-19@semregiao-a04.invalid', 'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for semregiao-a04.invalid>'),
      -- histórico: empate2 já falhou pela us-east-1 um dia antes (antes do cursor; só conta para a regra da região)
      ('a1e0a004-0000-4000-8000-0000000000a1', -86400000, 'email.bounced', 'zzt-a04-ph1', 'zzt-a04-h1@empate2-a04.invalid', 'Transient', 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for empate2-a04.invalid>')
    ) as f(id, ms, tipo, pmid, para, btype, diag);

  -- entregas: entrega-a04 10 dias antes; velha-a04 31 dias antes (fora da regra); depois-a04 1 s depois do bounce
  insert into email_events (id, provider, event_type, provider_message_id, email_to, payload, created_at, dedupe_key)
  values ('a1e0a004-0000-4000-8000-0000000000d1', 'resend', 'email.delivered', 'zzt-a04-d1', 'zzt-a04-x@entrega-a04.invalid', '{}'::jsonb, v_b - interval '10 days', 'zzt-a04-d1'),
         ('a1e0a004-0000-4000-8000-0000000000d2', 'resend', 'email.delivered', 'zzt-a04-d2', 'zzt-a04-y@velha-a04.invalid', '{}'::jsonb, v_b + interval '6 milliseconds' - interval '31 days', 'zzt-a04-d2'),
         ('a1e0a004-0000-4000-8000-0000000000d3', 'resend', 'email.delivered', 'zzt-a04-d3', 'zzt-a04-z@depois-a04.invalid', '{}'::jsonb, v_b + interval '1 second', 'zzt-a04-d3');

  insert into ob_suppression (type, value, reason) values ('domain', 'ja-a04.invalid', 'manual'), ('email', 'zzt-a04-16@gmail.com', 'manual');
  insert into ob_dominios_publicos (dominio, grupo) values ('revisado-a04.invalid', 'revisado');

  insert into ob_campaigns (id, name, status) values (v_cid, '[TESTE a04] higiene', 'paused');
  insert into ob_sequences (id, campaign_id, name, version) values (v_sid, v_cid, '[TESTE a04]', 'A');
  insert into ob_steps (id, sequence_id, sort_order, type) values (v_stid, v_sid, 1, 'email');
  insert into ob_leads (id, email) values (v_lid, 'zzt-a04-m@velha-a04.invalid');
  insert into ob_enrollments (lead_id, campaign_id, sequence_id, status) values (v_lid, v_cid, v_sid, 'active') returning id into v_eid;
  -- a região de cada bounce: us = caixa nearsmarter.com, sa = caixa lubysoftware.com; sem linha = região desconhecida
  insert into email_outbox (ob_enrollment_id, ob_step_id, sender_id, lead_email, resend_email_id, status)
  select v_eid, v_stid, case r.reg when 'us' then v_snd_us else v_snd_sa end, 'zzt-a04-outbox@fixture-a04.invalid', r.pmid, 'sent'
    from (values ('zzt-a04-p01', 'us'), ('zzt-a04-p02', 'sa'), ('zzt-a04-p03', 'sa'), ('zzt-a04-p04', 'sa'), ('zzt-a04-p05', 'sa'),
                 ('zzt-a04-p06', 'us'), ('zzt-a04-p07', 'sa'), ('zzt-a04-p08', 'sa'), ('zzt-a04-p12', 'us'), ('zzt-a04-p13', 'sa'),
                 ('zzt-a04-p16', 'sa'), ('zzt-a04-p17', 'sa'), ('zzt-a04-p18', 'us'), ('zzt-a04-ph1', 'us')) as r(pmid, reg);

  select string_agg(e.dominio || '=' || coalesce(e.regiao, '∅'), ',' order by e.ts, e.event_id) into v_x
    from public.ob_email_higiene_eventos_v2(v_b - interval '2 days', null, v_ate, 1000) e
   where e.event_id::text like 'a1e0a004-%' and e.dominio in ('morto-a04.invalid', 'empate2-a04.invalid', 'semregiao-a04.invalid', 'revisado-a04.invalid');
  insert into _a04_r (id, ok, got) values ('R01 região do envio pela caixa da fixture (us, sa) e nula sem envio do motor',
    v_x = 'empate2-a04.invalid=us-east-1,morto-a04.invalid=us-east-1,morto-a04.invalid=sa-east-1,empate2-a04.invalid=sa-east-1,'
       || 'revisado-a04.invalid=us-east-1,semregiao-a04.invalid=∅', coalesce(v_x, '∅'));

  -- ── S sem cursor ─────────────────────────────────────────────────────────
  begin perform public.ob_email_higiene_tick(false); v_x := 'sem erro'; exception when others then v_x := sqlstate; end;
  begin perform public.ob_email_higiene_tick(true); v_y := 'sem erro'; exception when others then v_y := sqlstate; end;
  insert into _a04_r (id, ok, got) values ('S01 sem cursor a rotina não roda (real nem ensaio sem p_desde): 55000', v_x = '55000' and v_y = '55000', v_x || '/' || v_y);
  begin perform public.ob_email_higiene_tick(false, v_b); v_x := 'sem erro'; exception when others then v_x := sqlstate; end;
  begin perform public.ob_email_higiene_tick(true, v_b, now()); v_y := 'sem erro'; exception when others then v_y := sqlstate; end;
  begin perform public.ob_email_higiene_carga(now() - interval '181 days'); v_tot := 0; exception when others then v_tot := case when sqlstate = '22023' then 1 else -1 end; end;
  insert into _a04_r (id, ok, got) values ('S02 p_desde no modo real, p_ate depois de now()-1min e carga além de 180 dias = 22023',
    v_x = '22023' and v_y = '22023' and v_tot = 1, v_x || '/' || v_y || '/' || v_tot);
  v_j := public.ob_email_higiene_tick(true, now() - interval '5 minutes');
  insert into _a04_r (id, ok, got) values ('S03 sem p_ate a leitura para em now() - 1 min (margem do webhook)',
    (v_j ->> 'ate')::timestamptz <= now() - interval '1 minute' and (v_j ->> 'ate')::timestamptz > now() - interval '61 seconds',
    coalesce(v_j ->> 'ate', '∅'));

  -- ── C carga ──────────────────────────────────────────────────────────────
  v_j := public.ob_email_higiene_carga(v_b - interval '2 days', true);
  select jsonb_object_agg(d ->> 'dominio', d ->> 'decisao') into v_k
    from jsonb_array_elements(v_j -> 'dominios') d where d ->> 'dominio' like '%a04.invalid' or d ->> 'dominio' in ('gmail.com', 'luby.com.br');
  insert into _a04_r (id, ok, got) values ('C01 carga (ensaio): a decisão de cada domínio da fixture, com a região',
    v_k = '{"morto-a04.invalid": "suprimir_dominio", "velha-a04.invalid": "suprimir_dominio", "empate1-a04.invalid": "suprimir_dominio",
            "empate2-a04.invalid": "suprimir_dominio", "entrega-a04.invalid": "so_endereco:entrega_recente",
            "depois-a04.invalid": "so_endereco:entrega_recente", "ja-a04.invalid": "ja_suprimido",
            "gmail.com": "so_endereco:provedor_publico", "luby.com.br": "so_endereco:dominio_luby",
            "sosa-a04.invalid": "so_endereco:so_regiao_sa", "revisado-a04.invalid": "so_endereco:revisado_manual",
            "semregiao-a04.invalid": "so_endereco:so_regiao_sa"}'::jsonb,
    coalesce(v_k::text, '∅'));
  select d into v_k from jsonb_array_elements(v_j -> 'dominios') d where d ->> 'dominio' = 'morto-a04.invalid';
  insert into _a04_r (id, ok, got) values ('C02 carga: bounces por região, endereços, último evento e falha do domínio morto',
    (v_k ->> 'bounces')::int = 2 and (v_k ->> 'bounces_us')::int = 1 and (v_k ->> 'bounces_sa')::int = 1 and (v_k ->> 'bounces_sem_regiao')::int = 0
    and (v_k ->> 'enderecos')::int = 2 and v_k ->> 'ultimo_event_id' = 'a1e0a004-0000-4000-8000-000000000002'
    and v_k ->> 'falha' = 'dns' and (v_k ->> 'entregas_depois')::int = 0 and v_k ->> 'ultima_entrega_antes' is null,
    coalesce(v_k::text, '∅'));
  select d into v_k from jsonb_array_elements(v_j -> 'dominios') d where d ->> 'dominio' = 'velha-a04.invalid';
  insert into _a04_r (id, ok, got) values ('C03 carga: matrículas vivas por campanha (inclusive de campanha pausada) e entrega antiga',
    (v_k ->> 'matriculas_vivas')::int = 1
    and v_k -> 'matriculas_por_campanha' = '[{"campanha": "[TESTE a04] higiene", "status": "paused", "n": 1}]'::jsonb
    and (v_k ->> 'ultima_entrega_antes')::timestamptz = v_b + interval '6 milliseconds' - interval '31 days'
    and (v_k ->> 'entregas_30d_antes_ou_depois')::int = 0,
    coalesce(v_k::text, '∅'));
  select d into v_k from jsonb_array_elements(v_j -> 'dominios') d where d ->> 'dominio' = 'depois-a04.invalid';
  insert into _a04_r (id, ok, got) values ('C04 carga: entrega posterior ao último bounce contada',
    (v_k ->> 'entregas_depois')::int = 1 and v_k ->> 'falha' = 'conexao', coalesce(v_k::text, '∅'));
  select count(*) into v_n from jsonb_array_elements(v_j -> 'dominios') d
   where (d ->> 'dominio' like '%a04.invalid' or d ->> 'dominio' in ('gmail.com', 'luby.com.br')) and position('@' in d::text) > 0;
  insert into _a04_r (id, ok, got) values ('C05 LGPD: nenhuma linha da carga traz endereço (nem no diagnóstico)', v_n = 0 and v_j -> 'gravado' = 'null'::jsonb, v_n::text);
  select count(*) into v_n from ob_suppression s where s.value like '%a04%' and s.origem is not null;
  select count(*) into v_m from ob_email_higiene_cursor where nome = 'principal';
  insert into _a04_r (id, ok, got) values ('C06 carga em ensaio não grava supressão nem cursor (o vivo está estacionado)', v_n = 0 and v_m = 0, v_n || '/' || v_m);

  begin
    v_j := public.ob_email_higiene_carga(v_b - interval '2 days', false);
    select string_agg(s.type || ':' || s.value || ':' || s.origem || ':' || coalesce(s.detalhe ->> 'excecao', '-') || ':' || (s.detalhe ->> 'fonte'), ',' order by s.type collate "C", s.value collate "C")
      into v_x
      from ob_suppression s where s.origem is not null and (s.value like '%a04.invalid' or s.value like 'zzt-a04-%');
    select c.ultimo_created_at::text || '|' || c.ultimo_id::text into v_y from ob_email_higiene_cursor c where c.nome = 'principal';
    select count(*) into v_lk from pg_locks l
     where l.locktype = 'advisory' and l.pid = pg_backend_pid() and l.granted and l.objsubid = 1
       and l.objid = ((hashtext('ob_email_higiene')::bigint) & 4294967295)::oid;
    raise exception using errcode = 'ZA401', message = coalesce(v_x, '∅'),
                          detail = coalesce(v_y, '∅') || '|' || coalesce(v_j ->> 'ate', '∅') || '|' || coalesce(v_j -> 'gravado' ->> 'cursor_criado', '∅');
  exception
    when sqlstate 'ZA401' then
      get stacked diagnostics v_x = message_text, v_y = pg_exception_detail;
    when others then
      v_x := 'ERRO ' || sqlstate || ' ' || left(sqlerrm, 300);
      v_y := '';
  end;
  insert into _a04_r (id, ok, got) values ('C07 carga real: domínios e endereços da fixture com origem e fonte carga',
    v_x = 'domain:empate1-a04.invalid:dominio_morto:-:carga,domain:empate2-a04.invalid:dominio_morto:-:carga,'
       || 'domain:morto-a04.invalid:dominio_morto:-:carga,domain:velha-a04.invalid:dominio_morto:-:carga,'
       || 'email:zzt-a04-17@sosa-a04.invalid:dominio_morto_endereco:so_regiao_sa:carga,'
       || 'email:zzt-a04-18@revisado-a04.invalid:dominio_morto_endereco:revisado_manual:carga,'
       || 'email:zzt-a04-19@semregiao-a04.invalid:dominio_morto_endereco:so_regiao_sa:carga,'
       || 'email:zzt-a04-3@gmail.com:dominio_morto_endereco:provedor_publico:carga,'
       || 'email:zzt-a04-4@luby.com.br:dominio_morto_endereco:dominio_luby:carga',
    -- 09/11 (tarefa 9.0, K4): os de entrega_recente (zzt-a04-5, zzt-a04-7) têm 1 bounce cada: a carga não os grava
    coalesce(v_x, '∅'));
  insert into _a04_r (id, ok, got) values ('C08 carga real cria o cursor no fim da janela dela (a rotina continua de onde a carga parou)',
    case when split_part(v_y, '|', 1) ~ '^[0-9]{4}-' and split_part(v_y, '|', 3) ~ '^[0-9]{4}-'
         then split_part(v_y, '|', 1)::timestamptz = split_part(v_y, '|', 3)::timestamptz and split_part(v_y, '|', 2) = c_nil::text
              and split_part(v_y, '|', 4) = 'true'
         else false end, coalesce(v_y, '∅'));
  insert into _a04_r (id, ok, got) values ('C09 B5: a carga real segura a trava única da higiene (a mesma da rotina)', v_lk = 1, coalesce(v_lk::text, '∅'));
  -- C10 a sobrecarga da 4.5 (lista aprovada): só converte so_regiao_sa; o resto fica e é dito em nao_aplicados
  v_j := public.ob_email_higiene_carga(v_b - interval '2 days', true,
           array['sosa-a04.invalid', ' SOSA-a04.invalid ', 'revisado-a04.invalid', 'gmail.com', 'fora-a04.invalid', '']);
  select jsonb_object_agg(d ->> 'dominio', (d ->> 'decisao') || '|' || (d ->> 'decisao_regra') || '|' || (d ->> 'aprovado')) into v_k
    from jsonb_array_elements(v_j -> 'dominios') d
   where d ->> 'dominio' in ('sosa-a04.invalid', 'revisado-a04.invalid', 'gmail.com', 'semregiao-a04.invalid', 'morto-a04.invalid');
  insert into _a04_r (id, ok, got) values ('C10 4.5: lista aprovada vira domínio só onde a regra daria so_regiao_sa; público, revisado e fora da janela não',
    v_k = '{"sosa-a04.invalid": "suprimir_dominio|so_endereco:so_regiao_sa|true",
            "revisado-a04.invalid": "so_endereco:revisado_manual|so_endereco:revisado_manual|false",
            "gmail.com": "so_endereco:provedor_publico|so_endereco:provedor_publico|false",
            "semregiao-a04.invalid": "so_endereco:so_regiao_sa|so_endereco:so_regiao_sa|false",
            "morto-a04.invalid": "suprimir_dominio|suprimir_dominio|false"}'::jsonb
    and v_j -> 'aprovados' = '{"pedidos": 4, "aplicados": 1, "nao_aplicados": [
            {"dominio": "fora-a04.invalid", "decisao_regra": "fora_da_janela"},
            {"dominio": "gmail.com", "decisao_regra": "so_endereco:provedor_publico"},
            {"dominio": "revisado-a04.invalid", "decisao_regra": "so_endereco:revisado_manual"}]}'::jsonb
    and v_j -> 'gravado' = 'null'::jsonb
    and not exists (select 1 from ob_suppression s where s.value like '%a04%' and s.origem is not null),
    coalesce(v_k::text, '∅') || ' / ' || coalesce((v_j -> 'aprovados')::text, '∅'));

  -- ── D ensaio da rotina (com cursor) ──────────────────────────────────────
  insert into ob_email_higiene_cursor (nome, ultimo_created_at, ultimo_id) values ('principal', v_b, c_nil);
  v_j := public.ob_email_higiene_tick(true, null, v_ate);
  v_d := v_j;
  insert into _a04_r (id, ok, got) values ('D01 ensaio: contagens da fixture',
    -- 09/11 (tarefa 9.0, K4): enderecos 7 → 5 e 2 aguardando o 2º bounce (entrega-a04 e depois-a04, 1 bounce cada)
    (v_j - 'lista' - 'de' - 'ate' - 'cursor') = '{"ok": true, "dry_run": true, "eventos": 19, "dominios": 4, "dominios_ja_suprimidos": 2,
      "enderecos": 5, "enderecos_ja_suprimidos": 1, "enderecos_aguardando_2o_bounce": 2,
      "excecoes": {"provedor_publico": 2, "dominio_luby": 1, "entrega_recente": 2, "so_regiao_sa": 2, "revisado_manual": 1},
      "sem_dominio": 1, "outros_bounces": 2, "reclamacoes": 2, "reclamacoes_ja_registradas": 0, "restante": false, "disparo": null}'::jsonb,
    (v_j - 'lista')::text);
  select count(*) into v_n from ob_suppression s where s.origem is not null and (s.value like '%a04.invalid' or s.value like 'zzt-a04-%');
  select count(*) into v_m from ob_alert_log l where l.alert_key like 'spam_complaint:a1e0a004-%';
  v_i := pg_temp._a04_chamadas(v_q0);
  select to_jsonb(c.ultimo_created_at = v_b and c.ultimo_id = c_nil and c.ultima_rodada_em is null) into v_k from ob_email_higiene_cursor c where c.nome = 'principal';
  insert into _a04_r (id, ok, got) values ('D02 ensaio não grava supressão, aviso, cursor, rastro do vigia nem chamada à edge',
    v_n = 0 and v_m = 0 and v_i = 0 and (v_j -> 'cursor' ->> 'movido')::boolean = false and v_k = 'true'::jsonb,
    v_n || '/' || v_m || '/' || v_i || '/' || coalesce(v_k::text, '∅'));
  select string_agg(coalesce(x ->> 'dominio', '-') || '=' || (x ->> 'acao') || coalesce(':' || (x ->> 'excecao'), ''), ',' order by o.n) into v_x
    from jsonb_array_elements(v_j -> 'lista') with ordinality o(x, n);
  insert into _a04_r (id, ok, got) values ('D03 ensaio: ação de cada evento, em ordem (empate desfeito pelo id; empate2 suprimido pelo histórico da us-east-1)',
    v_x = 'morto-a04.invalid=suprimir_dominio,morto-a04.invalid=dominio_ja_suprimido,gmail.com=suprimir_endereco:provedor_publico,'
       || 'luby.com.br=suprimir_endereco:dominio_luby,entrega-a04.invalid=aguardar_2o_bounce:entrega_recente,'
       || 'velha-a04.invalid=suprimir_dominio,depois-a04.invalid=aguardar_2o_bounce:entrega_recente,ja-a04.invalid=dominio_ja_suprimido,'
       || '-=sem_dominio,empate1-a04.invalid=suprimir_dominio,empate2-a04.invalid=suprimir_dominio,-=reclamacao,-=reclamacao,'
       || 'gmail.com=endereco_ja_suprimido:provedor_publico,sosa-a04.invalid=suprimir_endereco:so_regiao_sa,'
       || 'revisado-a04.invalid=suprimir_endereco:revisado_manual,semregiao-a04.invalid=suprimir_endereco:so_regiao_sa',
    coalesce(v_x, '∅'));

  -- ── E erros do disparo (cópias do corpo vivo, em subtransação desfeita) ──
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.ob_email_higiene_tick(boolean,timestamptz,timestamptz)'::regprocedure;
  -- E01 segredo ausente: o nome procurado não existe
  begin
    execute format('create function pg_temp._a04_tick_e1(p_dry_run boolean, p_desde timestamptz, p_ate timestamptz) returns jsonb language plpgsql set search_path = public, extensions, pg_temp as %L',
                   replace(v_src, 's.name = ''LI_PUSH_SECRET''', 's.name = ''zzt_a04_inexistente'''));
    v_j := pg_temp._a04_tick_e1(false, null, v_ate);
    raise exception using errcode = 'ZA402', message = coalesce((v_j -> 'disparo')::text, '∅'),
                          detail = coalesce(v_j ->> 'reclamacoes', '∅') || '|' || pg_temp._a04_chamadas(v_q0)::text
                                   || '|' || coalesce((select c.ultimo_resultado -> 'disparo' ->> 'status' from ob_email_higiene_cursor c where c.nome = 'principal'), '∅');
  exception
    when sqlstate 'ZA402' then
      get stacked diagnostics v_x = message_text, v_y = pg_exception_detail;
    when others then
      v_x := 'ERRO ' || sqlstate || ' ' || left(sqlerrm, 300);
      v_y := '';
  end;
  insert into _a04_r (id, ok, got) values ('E01 segredo ausente = secret_ausente (configuração), sem chamada à edge, e fica no rastro do vigia',
    case when v_x like '{%' then v_x::jsonb = '{"status": "secret_ausente", "transitorio": false}'::jsonb and v_y = '2|0|secret_ausente' else false end,
    v_x || ' ' || v_y);
  -- E02 falha ao LER o Vault: a leitura do segredo passa por uma visão temporária que erra no filtro
  begin
    create function pg_temp._a04_falha() returns text language plpgsql volatile as $f$
    begin raise exception 'zzt a04 leitura do vault indisponivel' using errcode = '58000'; end $f$;
    create temp view _a04_vault as select pg_temp._a04_falha() as name, null::text as decrypted_secret;
    execute format('create function pg_temp._a04_tick_e2(p_dry_run boolean, p_desde timestamptz, p_ate timestamptz) returns jsonb language plpgsql set search_path = public, extensions, pg_temp as %L',
                   replace(v_src, 'from vault.decrypted_secrets s where', 'from pg_temp._a04_vault s where'));
    v_j := pg_temp._a04_tick_e2(false, null, v_ate);
    raise exception using errcode = 'ZA403', message = coalesce((v_j -> 'disparo')::text, '∅'),
                          detail = pg_temp._a04_chamadas(v_q0)::text;
  exception
    when sqlstate 'ZA403' then
      get stacked diagnostics v_x = message_text, v_y = pg_exception_detail;
    when others then
      v_x := 'ERRO ' || sqlstate || ' ' || left(sqlerrm, 300);
      v_y := '';
  end;
  insert into _a04_r (id, ok, got) values ('E02 falha de leitura do Vault = secret_lookup_failed (transitório), com o SQLSTATE, sem chamada',
    case when v_x like '{%' then v_x::jsonb - 'erro' = '{"status": "secret_lookup_failed", "transitorio": true, "sqlstate": "58000"}'::jsonb and v_y = '0' else false end,
    v_x || ' ' || v_y);
  -- E03 o net.http_post falha
  begin
    create function pg_temp._a04_post(text, jsonb, jsonb, jsonb, integer) returns bigint language plpgsql as $f$
    begin raise exception 'zzt a04 fila do pg_net indisponivel' using errcode = '08006'; end $f$;
    execute format('create function pg_temp._a04_tick_e3(p_dry_run boolean, p_desde timestamptz, p_ate timestamptz) returns jsonb language plpgsql set search_path = public, extensions, pg_temp as %L',
                   replace(v_src, 'perform net.http_post(', 'perform pg_temp._a04_post('));
    v_j := pg_temp._a04_tick_e3(false, null, v_ate);
    raise exception using errcode = 'ZA404', message = coalesce((v_j -> 'disparo')::text, '∅'),
                          detail = coalesce(v_j ->> 'reclamacoes', '∅') || '|' || (select count(*) from ob_alert_log l where l.alert_key like 'spam_complaint:a1e0a004-%')::text;
  exception
    when sqlstate 'ZA404' then
      get stacked diagnostics v_x = message_text, v_y = pg_exception_detail;
    when others then
      v_x := 'ERRO ' || sqlstate || ' ' || left(sqlerrm, 300);
      v_y := '';
  end;
  insert into _a04_r (id, ok, got) values ('E03 falha do net.http_post = http_post_falhou (transitório); os avisos ficam gravados para a varredura',
    case when v_x like '{%' then v_x::jsonb - 'erro' = '{"status": "http_post_falhou", "transitorio": true, "sqlstate": "08006"}'::jsonb and v_y = '2|2' else false end,
    v_x || ' ' || v_y);

  -- ── T rodada real ────────────────────────────────────────────────────────
  v_j := public.ob_email_higiene_tick(false, null, v_ate);
  insert into _a04_r (id, ok, got) values ('T01 rodada real: as mesmas contagens do ensaio e o disparo enfileirado',
    (v_j - 'lista' - 'de' - 'ate' - 'cursor') = '{"ok": true, "dry_run": false, "eventos": 19, "dominios": 4, "dominios_ja_suprimidos": 2,
      "enderecos": 5, "enderecos_ja_suprimidos": 1, "enderecos_aguardando_2o_bounce": 2,
      "excecoes": {"provedor_publico": 2, "dominio_luby": 1, "entrega_recente": 2, "so_regiao_sa": 2, "revisado_manual": 1},
      "sem_dominio": 1, "outros_bounces": 2, "reclamacoes": 2, "reclamacoes_ja_registradas": 0, "restante": false,
      "disparo": {"status": "enfileirado"}}'::jsonb,
    (v_j - 'lista')::text);
  select count(*) into v_n from pg_locks l
   where l.locktype = 'advisory' and l.pid = pg_backend_pid() and l.granted and l.objsubid = 1
     and l.objid = ((hashtext('ob_email_higiene')::bigint) & 4294967295)::oid;
  insert into _a04_r (id, ok, got) values ('B01 B5: a rodada real segura a trava única da higiene até o fim da transação', v_n = 1, v_n::text);
  select string_agg(s.type || ':' || s.value || ':' || s.reason || ':' || coalesce(s.origem, '-') || ':' || coalesce(s.detalhe ->> 'excecao', '-'), ',' order by s.type collate "C", s.value collate "C")
    into v_x
    from ob_suppression s where s.value like '%a04.invalid' or s.value like 'zzt-a04-%';
  insert into _a04_r (id, ok, got) values ('T02 supressões: 4 domínios mortos, 5 endereços por exceção (9.0: os 2 de entrega_recente aguardam o 2º bounce), as manuais intactas',
    v_x = 'domain:empate1-a04.invalid:bounce:dominio_morto:-,domain:empate2-a04.invalid:bounce:dominio_morto:-,'
       || 'domain:ja-a04.invalid:manual:-:-,domain:morto-a04.invalid:bounce:dominio_morto:-,domain:velha-a04.invalid:bounce:dominio_morto:-,'
       || 'email:zzt-a04-16@gmail.com:manual:-:-,'
       || 'email:zzt-a04-17@sosa-a04.invalid:bounce:dominio_morto_endereco:so_regiao_sa,'
       || 'email:zzt-a04-18@revisado-a04.invalid:bounce:dominio_morto_endereco:revisado_manual,'
       || 'email:zzt-a04-19@semregiao-a04.invalid:bounce:dominio_morto_endereco:so_regiao_sa,'
       || 'email:zzt-a04-3@gmail.com:bounce:dominio_morto_endereco:provedor_publico,'
       || 'email:zzt-a04-4@luby.com.br:bounce:dominio_morto_endereco:dominio_luby',
    coalesce(v_x, '∅'));
  select s.detalhe into v_k from ob_suppression s where s.type = 'domain' and s.value = 'morto-a04.invalid';
  insert into _a04_r (id, ok, got) values ('T03 detalhe do domínio: event_id, ts, categoria, região, fonte e diagnóstico sem e-mail',
    v_k ->> 'event_id' = 'a1e0a004-0000-4000-8000-000000000001' and (v_k ->> 'ts')::timestamptz = v_b + interval '1 millisecond'
    and v_k ->> 'categoria' = 'invalido_dominio' and v_k ->> 'fonte' = 'higiene' and v_k ->> 'regiao' = 'us-east-1'
    and v_k ->> 'diag' = 'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for <email>>',
    coalesce(v_k::text, '∅'));
  insert into _a04_r (id, ok, got) values ('T04 ob_is_suppressed: outro endereço do domínio morto bloqueado; exceções e só-sa-east-1 só no endereço',
    public.ob_is_suppressed('outra.pessoa@morto-a04.invalid', 'email')
    and public.ob_is_suppressed('Outra.Pessoa@VELHA-a04.invalid', 'email')
    and not public.ob_is_suppressed('outra.pessoa@entrega-a04.invalid', 'email')
    and not public.ob_is_suppressed('zzt-a04-5@entrega-a04.invalid', 'email')  -- 9.0 (K4): 1 bounce em entrega_recente não suprime
    and not public.ob_is_suppressed('zzt-a04-outra@gmail.com', 'email')
    and public.ob_is_suppressed('zzt-a04-3@gmail.com', 'email')
    and not public.ob_is_suppressed('outra.pessoa@sosa-a04.invalid', 'email')
    and public.ob_is_suppressed('zzt-a04-17@sosa-a04.invalid', 'email')
    and not public.ob_is_suppressed('outra.pessoa@revisado-a04.invalid', 'email')
    and not public.ob_is_suppressed('zzt-a04-9@outro-a04.invalid', 'email')
    and not public.ob_is_suppressed('zzt-a04-10@exo-a04.invalid', 'email'),
    'ver a expressão');
  select count(*) into v_n from ob_suppression s join ob_dominios_publicos p on p.dominio = s.value where s.type = 'domain';
  insert into _a04_r (id, ok, got) values ('T05 RF-13 depois da rodada: nenhum domínio público nem revisado suprimido inteiro', v_n = 0, v_n::text);

  select l.title, l.detail into v_x, v_y from ob_alert_log l where l.alert_key = 'spam_complaint:a1e0a004-0000-4000-8000-00000000000e';
  insert into _a04_r (id, ok, got) values ('T06 reclamação do motor: título com a campanha, detalhe com a caixa e a taxa de 7 dias',
    v_x = 'Reclamação de spam — ' || v_camp
    and v_y like 'Uma pessoa marcou como spam um e-mail da campanha ' || v_camp || ', enviado pela caixa ' || v_caixa || '.%'
    and v_y ~ E'\nReclamações da conta nos últimos 7 dias: [0-9.]+ de [0-9.]+ envios \\([0-9]+,[0-9]{3}%\\)\\. O Google tolera no máximo 0,3%\\.\n'
    and v_y like '%O que fazer: %',
    coalesce(v_x, '∅') || ' / ' || coalesce(v_y, '∅'));
  select count(*), min(l.severity), min(l.transition), min(l.source), count(*) filter (where l.posted_at is null)
    into v_n, v_x, v_y, v_camp, v_m
    from ob_alert_log l where l.alert_key like 'spam_complaint:a1e0a004-%';
  select l.title into v_caixa from ob_alert_log l where l.alert_key = 'spam_complaint:a1e0a004-0000-4000-8000-00000000000f';
  insert into _a04_r (id, ok, got) values ('T07 duas linhas fired/error/ob_email_higiene pendentes; a de fora do motor diz isso',
    v_n = 2 and v_x = 'error' and v_y = 'fired' and v_camp = 'ob_email_higiene' and v_m = 2
    and v_caixa = 'Reclamação de spam — e-mail fora das campanhas do motor',
    v_n || '/' || v_x || '/' || v_y || '/' || v_camp || '/' || v_m || '/' || coalesce(v_caixa, '∅'));
  v_n := pg_temp._a04_chamadas(v_q0);
  insert into _a04_r (id, ok, got) values ('T08 exatamente uma chamada {mode:event} para a edge, com o cabeçalho do segredo', v_n = 1, v_n::text);
  select c.ultimo_created_at::text || '|' || c.ultimo_id::text into v_x from ob_email_higiene_cursor c where c.nome = 'principal';
  insert into _a04_r (id, ok, got) values ('T09 o cursor andou até o último evento lido (o de 19 ms)',
    v_x = (v_b + interval '19 milliseconds')::text || '|a1e0a004-0000-4000-8000-000000000013', v_x);
  -- a faixa de disparo único da 2.0 enxerga os dois avisos (e os devolve: nada é postado dentro da suíte)
  select count(*) into v_n from public.ob_alert_oneshot_claim(50) c where c.alert_key like 'spam_complaint:a1e0a004-%' and c.prefixo = 'spam_complaint';
  insert into _a04_r (id, ok, got) values ('T10 ob_alert_oneshot_claim (2.0) reivindica os dois avisos de reclamação', v_n = 2, v_n::text);
  select c.ultima_rodada_em, c.ultimo_resultado into v_r1, v_k from ob_email_higiene_cursor c where c.nome = 'principal';
  insert into _a04_r (id, ok, got) values ('V01 M3: a rodada real grava ultima_rodada_em e o resultado sem a lista, com o disparo',
    v_r1 is not null and not (v_k ? 'lista') and (v_k ->> 'eventos')::int = 19 and v_k -> 'disparo' ->> 'status' = 'enfileirado',
    coalesce(v_r1::text, '∅') || ' ' || coalesce((v_k - 'excecoes')::text, '∅'));

  -- ── I idempotência ───────────────────────────────────────────────────────
  select count(*) into v_m from ob_suppression s where s.value like '%a04.invalid' or s.value like 'zzt-a04-%';
  v_j := public.ob_email_higiene_tick(false, null, v_ate);
  select count(*) into v_n from ob_suppression s where s.value like '%a04.invalid' or s.value like 'zzt-a04-%';
  insert into _a04_r (id, ok, got) values ('I01 segunda rodada seguida: nada a ler, nada gravado, nenhuma chamada',
    (v_j ->> 'eventos')::int = 0 and v_j -> 'disparo' = 'null'::jsonb and v_j -> 'cursor' = 'null'::jsonb and v_n = v_m
    and pg_temp._a04_chamadas(v_q0) = 1, (v_j - 'lista')::text);
  select to_jsonb(c.ultima_rodada_em > v_r1 and (c.ultimo_resultado ->> 'eventos')::int = 0
                  and c.ultimo_created_at = v_b + interval '19 milliseconds') into v_k
    from ob_email_higiene_cursor c where c.nome = 'principal';
  insert into _a04_r (id, ok, got) values ('V02 M3: a rodada sem evento também deixa o rastro (e não move o cursor)', v_k = 'true'::jsonb, coalesce(v_k::text, '∅'));
  update ob_email_higiene_cursor set ultimo_created_at = v_b, ultimo_id = c_nil where nome = 'principal';
  v_j := public.ob_email_higiene_tick(false, null, v_ate);
  select count(*) into v_n from ob_suppression s where s.value like '%a04.invalid' or s.value like 'zzt-a04-%';
  insert into _a04_r (id, ok, got) values ('I02 releitura dos mesmos eventos (cursor voltado): só "já", nada novo, sem chamada',
    (v_j ->> 'eventos')::int = 19 and (v_j ->> 'dominios')::int = 0 and (v_j ->> 'enderecos')::int = 0
    and (v_j ->> 'dominios_ja_suprimidos')::int = 6 and (v_j ->> 'enderecos_ja_suprimidos')::int = 6  -- 9.0: 8 → 6 (os 2 de entrega_recente seguem aguardando)
    and (v_j ->> 'reclamacoes')::int = 0 and (v_j ->> 'reclamacoes_ja_registradas')::int = 2 and v_j -> 'disparo' = 'null'::jsonb
    and v_n = v_m and (select count(*) from ob_alert_log l where l.alert_key like 'spam_complaint:a1e0a004-%') = 2
    and pg_temp._a04_chamadas(v_q0) = 1,
    (v_j - 'lista')::text);

  -- ── Q empate de created_at no cursor ─────────────────────────────────────
  select string_agg(e.event_id::text, ',' order by e.ts, e.event_id) into v_x
    from public.ob_email_higiene_eventos_v2(v_b + interval '12 milliseconds', 'a1e0a004-0000-4000-8000-00000000000c', v_ate) e
   where e.event_id::text like 'a1e0a004-%';
  insert into _a04_r (id, ok, got) values ('Q01 cursor parado no 1º de dois eventos com o mesmo created_at: o 2º ainda é lido, o 1º não',
    v_x = 'a1e0a004-0000-4000-8000-00000000000d,a1e0a004-0000-4000-8000-00000000000e,a1e0a004-0000-4000-8000-00000000000f,'
       || 'a1e0a004-0000-4000-8000-000000000010,a1e0a004-0000-4000-8000-000000000011,a1e0a004-0000-4000-8000-000000000012,'
       || 'a1e0a004-0000-4000-8000-000000000013',
    coalesce(v_x, '∅'));
  select count(*) into v_n from public.ob_email_higiene_eventos_v2(v_b, c_nil, v_ate, 3) e;
  insert into _a04_r (id, ok, got) values ('Q02 o limite corta a leitura', v_n = 3, v_n::text);

  -- ── X desfazer ───────────────────────────────────────────────────────────
  v_j := public.ob_desfazer_supressao_dominio('  MORTO-A04.invalid ');
  insert into _a04_r (id, ok, got) values ('X01 desfazer domínio morto: removido, com a linha devolvida, e o domínio volta a receber',
    (v_j ->> 'removido')::boolean and v_j ->> 'dominio' = 'morto-a04.invalid' and v_j -> 'detalhe' ->> 'fonte' = 'higiene'
    and not public.ob_is_suppressed('outra.pessoa@morto-a04.invalid', 'email')
    and not exists (select 1 from ob_suppression s where s.type = 'domain' and s.value = 'morto-a04.invalid'),
    v_j::text);
  insert into _a04_r (id, ok, got) values ('X04 M1: o desfazer grava o domínio como revisado na mesma transação',
    (v_j ->> 'revisado')::boolean and (v_j ->> 'revisado_novo')::boolean
    and exists (select 1 from ob_dominios_publicos p where p.dominio = 'morto-a04.invalid' and p.grupo = 'revisado'),
    v_j::text);
  v_j := public.ob_desfazer_supressao_dominio('ja-a04.invalid');
  v_k := public.ob_desfazer_supressao_dominio('nada-a04.invalid');
  insert into _a04_r (id, ok, got) values ('X02 supressão de outra origem fica (e não vira revisado); domínio não suprimido diz isso',
    not (v_j ->> 'removido')::boolean and v_j ->> 'motivo' like '%não foi feita pela higiene (origem não registrada)%'
    and exists (select 1 from ob_suppression s where s.type = 'domain' and s.value = 'ja-a04.invalid')
    and not exists (select 1 from ob_dominios_publicos p where p.dominio in ('ja-a04.invalid', 'nada-a04.invalid'))
    and not (v_k ->> 'removido')::boolean and v_k ->> 'motivo' = 'o domínio não está suprimido',
    v_j::text || ' / ' || v_k::text);
  begin perform public.ob_desfazer_supressao_dominio('  '); v_x := 'sem erro'; exception when others then v_x := sqlstate; end;
  v_j := public.ob_desfazer_supressao_dominio('zzt-a04-3@gmail.com');
  insert into _a04_r (id, ok, got) values ('X03 domínio vazio = 22023; endereço não é domínio (nada removido)',
    v_x = '22023' and not (v_j ->> 'removido')::boolean
    and exists (select 1 from ob_suppression s where s.type = 'email' and s.value = 'zzt-a04-3@gmail.com'),
    v_x || ' / ' || v_j::text);
  update ob_email_higiene_cursor set ultimo_created_at = v_b, ultimo_id = c_nil where nome = 'principal';
  v_j := public.ob_email_higiene_tick(true, null, v_ate);
  select x ->> 'acao' || ':' || coalesce(x ->> 'excecao', '-') into v_x
    from jsonb_array_elements(v_j -> 'lista') x where x ->> 'event_id' = 'a1e0a004-0000-4000-8000-000000000001';
  insert into _a04_r (id, ok, got) values ('X05 M1: depois do desfazer, o bounce do mesmo domínio (pela us-east-1) só suprime o endereço',
    v_x = 'suprimir_endereco:revisado_manual', coalesce(v_x, '∅'));

  -- ── V vigia (com um cron ob_email_higiene criado só dentro da transação) ─
  update ob_email_higiene_cursor set ultima_rodada_em = now() - interval '31 minutes',
                                     ultimo_resultado = '{"disparo": null}'::jsonb where nome = 'principal';
  select count(*) into v_n from public.ob_email_higiene_vigia(now());
  perform cron.schedule('ob_email_higiene', '*/10 * * * *', 'select 1');
  select string_agg(v.alert_key, ',' order by v.alert_key) into v_x from public.ob_email_higiene_vigia(now()) v;
  -- reprodução no passado: com a última rodada 2 h atrás, avaliar "1 h atrás" acusaria parada se o vigia não fosse só ao vivo
  update ob_email_higiene_cursor set ultima_rodada_em = now() - interval '2 hours' where nome = 'principal';
  select count(*) into v_m from public.ob_email_higiene_vigia(now() - interval '1 hour');
  insert into _a04_r (id, ok, got) values ('V03 M3: sem cron não avisa; com cron e 31 min sem rodada avisa "parada"; reprodução no passado não avisa',
    v_n = 0 and v_x = 'email_higiene_parada' and v_m = 0, v_n || '/' || coalesce(v_x, '∅') || '/' || v_m);
  update ob_email_higiene_cursor set ultima_rodada_em = now(),
                                     ultimo_resultado = '{"disparo": {"status": "secret_ausente", "transitorio": false}}'::jsonb where nome = 'principal';
  select string_agg(a.alert_key || '=' || a.severity || '=' || a.notify::text, ',' order by a.alert_key) into v_x
    from public.ob_email_health_alerts(now()) a where a.alert_key like 'email_higiene%';
  select count(*) into v_n from public.ob_email_health_alerts(now()) a
   where a.alert_key like 'email_higiene%' and (position('@' in a.detail) > 0 or a.detail ~* '(ob_|li_push|cron|vault)');
  insert into _a04_r (id, ok, got) values ('V04 M3: credencial ausente vira "disparo" 🟡 no detector da fonte email, em texto sem código',
    v_x = 'email_higiene_disparo=warn=true' and v_n = 0, coalesce(v_x, '∅') || ' / ' || v_n);
  update ob_email_higiene_cursor set ultimo_resultado = '{"disparo": {"status": "secret_lookup_failed", "transitorio": true}}'::jsonb where nome = 'principal';
  select count(*) into v_n from public.ob_email_higiene_vigia(now());
  insert into _a04_r (id, ok, got) values ('V05 M3: falha transitória de leitura (a varredura de 15 min resolve) não avisa', v_n = 0, v_n::text);

  -- ── L LGPD ───────────────────────────────────────────────────────────────
  update ob_email_higiene_cursor set ultimo_created_at = v_b, ultimo_id = c_nil where nome = 'principal';
  v_j := public.ob_email_higiene_tick(true, null, v_ate);
  select count(*) into v_n from ob_alert_log l
   where l.alert_key like 'spam_complaint:a1e0a004-%'
     and (position('zzt-a04-14@' in l.detail) > 0 or position('zzt-a04-15@' in l.detail) > 0
          or (v_lead is not null and position(v_lead in lower(l.title || l.detail)) > 0));
  insert into _a04_r (id, ok, got) values ('L01 nenhum endereço de lead no retorno da rotina (ensaio do bloco D e releitura) nem no texto do aviso',
    position('@' in v_j::text) = 0 and position('@' in v_d::text) = 0 and v_n = 0, v_n::text || ' / ' || left(v_j::text, 200));
  select count(*) into v_n from ob_suppression s
   where s.origem is not null and (s.value like '%a04.invalid' or s.value like 'zzt-a04-%') and position('@' in coalesce(s.detalhe::text, '')) > 0;
  insert into _a04_r (id, ok, got) values ('L02 o detalhe das supressões não traz endereço (o value da supressão por endereço é o único)', v_n = 0, v_n::text);

  -- ── placar ───────────────────────────────────────────────────────────────
  select count(*), coalesce(array_agg(a.id || ' => ' || coalesce(a.got, '∅') order by a.n) filter (where not coalesce(a.ok, false)), '{}')
    into v_tot, v_falhas
    from _a04_r a;
  raise exception 'PLACAR %', jsonb_build_object(
    'ok', v_tot = c_esperadas and cardinality(v_falhas) = 0,
    'asserts', v_tot, 'esperadas', c_esperadas,
    'passaram', v_tot - cardinality(v_falhas),
    'falhas', to_jsonb(v_falhas),
    'janela', v_b, 'tentativas', v_tent,
    'ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
end
$suite$;
