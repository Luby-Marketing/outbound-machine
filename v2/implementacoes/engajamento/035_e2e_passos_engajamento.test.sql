-- =============================================================================
-- 035_e2e_passos_engajamento.test.sql - Tarefa 10.0 (prd-comentarios-linkedin)
-- O SISTEMA INTEIRO, numa transacao que aborta: montagem -> chave -> leads ->
-- ativacao -> ticks -> visita, curtida e comentario -> resposta lida -> status ->
-- pausa. E o molde e a 014_e2e_engajamento.test.sql do v1.
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48); `ok` NULL conta como falha.
--
-- >>> COSTURADA PELO CORPO QUE O TICK ENFILEIRA (#77, #108). Os dois saltos HTTP
-- (ob_tick -> ob-li-engage -> ob_li_record_engagement) sao os unicos pontos simulados,
-- e o que eles gravam NAO e inventado aqui: cada patch e recortado de
-- `ob-li-engage.ledger-bodies.json`, que a suite Node captura do `index.ts` de producao.
-- Cenarios reusados: visit_done, visit_perfil_inexistente, like_prepare_ready, like_done,
-- comment_prepare_ready, comment_prepare_tres_descartes_e_pula, comment_done,
-- comment_timeout_uncertain. Se o tick parar de mandar `engagement_id`, ou a edge parar de
-- mandar `post_url`/`comment_id`, quem quebra e uma asercao daqui - nao a producao.
--
-- >>> O ob_tick RODA EM MODO REAL (#51), como na 027. Por isso:
--   * a asercao 01 prova, ANTES de tudo, que um net.http_post desfeito nao deixa pedido
--     na fila; se falhar, a suite para ali;
--   * o tick roda com lote 1 e so LinkedIn, e `_t35_so(enr)` poe SO a matricula do
--     cenario com next_run_at em 2000 e empurra todas as outras `_t35` para amanha.
--     Sem isso o round-robin por campanha escolheria outra.
--   NAO RODE JUNTO de outra suite que chame o ob_tick (026, 027, 014, 009, 010).
--
-- >>> RELOGIO: mercado sintetico `_t35_aberto` com hour_start 0, hour_end 24 e
-- days_mon_fri = false. A janela esta aberta a QUALQUER hora e em QUALQUER dia, entao o
-- resultado nao depende de quando a suite roda. O mercado `_t35_fechado` (active = false)
-- e o contraponto.
--
-- >>> ESPACAMENTO: ob_li_reserve_engagement exige 3 min entre visitas, 5 entre curtidas e
-- 15 entre comentarios NA MESMA CONTA. Numa transacao que faz tudo em segundos isso barra
-- o segundo passo, entao `_t35_solta()` recua `last_reserved_at`. A asercao 15 roda ANTES
-- de soltar, de proposito: e ela que prova que o espacamento existe.
--
-- >>> NADA DE PRODUCAO E LIDO COMO ENTRADA nem alterado: mercado, contas, campanhas, leads
-- e matriculas sao sinteticos com prefixo `_t35`. NENHUMA CHAMADA EXTERNA SAI DAQUI.
--
-- >>> ELA DISPUTA LINHAS DE PRODUCAO. O `ob_tick(false, 1, ...)` e chamado ~25 vezes em modo
-- REAL, e o tick e GLOBAL: quando a matricula sintetica nao e a cabeca da fila, ele pega uma
-- matricula de verdade, toma `FOR UPDATE` nela e faz um despacho real - tudo desfeito no
-- rollback (a asercao 01 prova que o `net.http_post` some). Nada escapa, mas enquanto a suite
-- roda, o `ob_tick_linkedin` vivo - hoje a cada 2 min - vai `SKIP LOCKED` nessas linhas.
-- Prefira rodar FORA da janela de envio, e nunca junto de 026, 027, 009, 010 ou 014.
--
-- PLACAR DE FECHAMENTO: 50/50.
-- =============================================================================
do $suite$
declare
  c_total  constant int  := 50;
  c_url    constant text := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage';
  c_mkt    constant text := '_t35_aberto';
  c_mkt_f  constant text := '_t35_fechado';
  c_a      constant text := '_t35_a';
  c_teto   constant text := '_t35_teto';
  c_fora   constant text := '_t35_fora';
  c_velho  constant timestamptz := '2000-01-01 00:00:00+00';
  -- RF-19: o corte da feature. Campanha criada ANTES disto nao pode ter chave, passo novo
  -- nem linha no registro. E a data do PRD desta feature (prd-comentarios-linkedin, 13/09).
  c_corte_feature constant timestamptz := '2026-09-13 00:00:00+00';
  -- o texto do comentario vem do cenario comment_prepare_ready (corpo real da edge)
  c_text   constant text := 'Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.';
  c_post_c constant text := 'urn:li:activity:7498558229036331009';
  c_url_c  constant text := 'https://www.linkedin.com/posts/lead-teste_activity-7498558229036331009';

  v_camp uuid; v_seq uuid; v_camp2 uuid; v_seq2 uuid; v_camp3 uuid; v_seq3 uuid;
  v_s_vis uuid; v_s_lik uuid; v_s_com uuid; v_s_end uuid; v_s_com2 uuid; v_s_off uuid; v_s_um uuid;
  v_e_ok uuid; v_e_opt uuid; v_e_blk uuid; v_e_sp uuid; v_e_ne uuid; v_e_pf uuid;
  v_e_cap uuid; v_e_unc uuid; v_e_rec uuid; v_e_off uuid; v_e_esp uuid;
  v_e_fora uuid; v_e_lik uuid;
  v_lead_opt uuid; v_lead_unc uuid;
  v_tick jsonb; v_body jsonb; v_j jsonb; v_st jsonb;
  v_row public.ob_li_engagements%rowtype;
  v_enr public.ob_enrollments%rowtype;
  v_id uuid; v_id2 uuid;
  v_txt text; v_n int; v_n2 int; v_n3 int; v_n4 int; v_q0 int; v_md5 text;
  v_ts timestamptz; v_ts2 timestamptz; v_ts3 timestamptz;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t35_res(name text, ok boolean, detail text) on commit drop;
  delete from _t35_res;

  -- ---------------------------------------------------------------- helpers
  create or replace function pg_temp._t35_fila()
  returns int language sql as $h$
    select count(*)::int from net.http_request_queue
     where url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage'
  $h$;

  create or replace function pg_temp._t35_corpo()
  returns jsonb language sql as $h$
    select convert_from(q.body, 'UTF8')::jsonb from net.http_request_queue q
     where q.url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage'
     order by q.id desc limit 1
  $h$;

  -- o tick como o cron do LinkedIn chama, com lote 1
  create or replace function pg_temp._t35_tick(p_dry boolean)
  returns jsonb language sql as $h$
    select public.ob_tick(p_dry, 1, false, array['linkedin']) - 'ts'
  $h$;

  -- SO esta matricula fica devida; as outras `_t35` vao para amanha. Em DOIS statements de
  -- proposito: numa CTE que escreve, o UPDATE de fora nao enxerga o da CTE e a linha alvo
  -- ficaria com o valor errado.
  create or replace function pg_temp._t35_so(p_enr uuid)
  returns void language plpgsql as $h$
  begin
    update public.ob_enrollments e set next_run_at = now() + interval '1 day'
      from public.ob_leads l
     where l.id = e.lead_id and l.first_name = '_t35' and e.status in ('active','waiting');
    update public.ob_enrollments set next_run_at = '2000-01-01 00:00:00+00' where id = p_enr;
  end $h$;

  -- recua o relogio da reserva: sem isso o espacamento (3/5/15 min) barra o passo seguinte
  create or replace function pg_temp._t35_solta()
  returns void language sql as $h$
    update public.li_sender_engagement_usage set last_reserved_at = now() - interval '2 hours'
     where unipile_account_id like '\_t35%'
  $h$;

  -- lead + matricula. Sem li_outbox: quem cria e o preludio do tick.
  create or replace function pg_temp._t35_nova(p_nome text, p_step uuid, p_conta text,
                                               p_empresa text default '_T35 Corp')
  returns uuid language plpgsql as $h$
  declare v_lead uuid; v_enr uuid; v_c uuid; v_q uuid;
  begin
    select q.id, q.campaign_id into v_q, v_c
      from public.ob_steps s join public.ob_sequences q on q.id = s.sequence_id where s.id = p_step;
    insert into public.ob_leads (first_name, last_name, company, linkedin_url, email)
    values ('_t35', p_nome, p_empresa,
            'https://www.linkedin.com/in/t35-' || p_nome, 't35-' || p_nome || '@exemplo.invalid')
    returning id into v_lead;
    insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status,
                                       assigned_linkedin_account, next_step_id, next_run_at)
    values (v_lead, v_c, v_q, 'active', p_conta, p_step, '2000-01-01 00:00:00+00')
    returning id into v_enr;
    return v_enr;
  end $h$;

  -- o "base" da edge (loadStepContext): tudo lido do banco a partir da matricula e do passo
  create or replace function pg_temp._t35_base(p_enr uuid, p_step uuid)
  returns jsonb language sql as $h$
    select jsonb_build_object(
      'action', case s.type when 'linkedin_visit' then 'visit'
                            when 'linkedin_react_post' then 'like' else 'comment' end,
      'campaign_id', e.campaign_id, 'enrollment_id', e.id, 'step_id', s.id,
      'lead_id', e.lead_id, 'unipile_account_id', e.assigned_linkedin_account)
      from public.ob_enrollments e, public.ob_steps s where e.id = p_enr and s.id = p_step
  $h$;

  -- Captura SQLSTATE + o NOME da constraint (#109): so o codigo nao distingue QUAL CHECK
  -- disparou. Em `raise exception ... using errcode` o `constraint_name` vem vazio, e ai o
  -- que vale e a frase - por isso o fallback para o texto, largo o bastante para a frase
  -- inteira do trigger da chave.
  create or replace function pg_temp._t35_falha(p_sql text)
  returns text language plpgsql as $h$
  declare v_c text;
  begin
    execute p_sql;
    return 'NAO FALHOU';
  exception when others then
    get stacked diagnostics v_c = constraint_name;
    return sqlstate || '/' || coalesce(nullif(v_c, ''), left(sqlerrm, 140));
  end $h$;

  -- ============================ 01: #51 antes de tudo ========================
  v_q0 := pg_temp._t35_fila();
  begin
    perform net.http_post(url := c_url, body := '{"action":"_t35_canario"}'::jsonb);
    v_n := pg_temp._t35_fila();
    raise exception '_t35_desfaz';
  exception when raise_exception then
    null;
  end;
  insert into _t35_res values ('01 #51: net.http_post dentro de subtransacao desfeita some da fila (rodar o ob_tick real aqui e seguro)',
    v_n = v_q0 + 1 and pg_temp._t35_fila() = v_q0, format('dentro=%s depois=%s', v_n, pg_temp._t35_fila()));
  if not (v_n = v_q0 + 1 and pg_temp._t35_fila() = v_q0) then
    raise exception 'SETUP: net.http_post nao e transacional (#51); a suite nao roda o ob_tick em modo real';
  end if;

  -- ============================ CENARIO SINTETICO ============================
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values (c_mkt,   'UTC', 0, 24, false, true),
         (c_mkt_f, 'UTC', 0, 24, false, false);

  insert into public.li_senders (unipile_account_id, display_name, market, active, provider_id,
                                 read_tokens, read_tokens_max, read_refill_per_hour, read_tokens_refilled_at,
                                 daily_visit_cap, daily_step_like_cap, daily_comment_cap, daily_react_cap)
  -- Tetos DELIBERADAMENTE improvaveis (23/11/6) e nao os 30/15/8 de producao: e o que faz a
  -- asercao 45 provar que o status LE o teto da conta em vez de imprimir um numero fixo.
  values (c_a,    '_t35 conta A',  c_mkt,   true, 'ACoT35A', 50, 50, 60, now(), 23, 11,  6, 80),
         (c_teto, '_t35 no teto',  c_mkt,   true, 'ACoT35T', 50, 50, 60, now(), 23, 11,  0, 80),
         (c_fora, '_t35 fora',     c_mkt_f, true, 'ACoT35F', 50, 50, 60, now(), 23, 11,  6, 80);

  -- ==================== 02-08: a montagem, e o que o banco NAO confere =======
  insert into public.ob_campaigns (name, status) values ('_t35 piloto', 'paused') returning id into v_camp;
  insert into public.ob_sequences (campaign_id, name, version, is_active)
  values (v_camp, '_t35 seq', 'A', true) returning id into v_seq;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 1, 'linkedin_visit', '{}') returning id into v_s_vis;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 2, 'linkedin_react_post', '{"reaction_type":"linkedin_like"}') returning id into v_s_lik;
  -- de proposito SEM idioma: a primeira tentativa de ligar a chave tem de ser recusada
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 3, 'linkedin_comment_post', '{}') returning id into v_s_com;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 4, 'end', '{}') returning id into v_s_end;

  v_txt := pg_temp._t35_falha(format('update public.ob_campaigns set li_engagement_steps = true where id = %L', v_camp));
  insert into _t35_res values ('02 RF-38: com passo de comentario SEM idioma, ligar a chave e recusado, e a frase diz por que',
    v_txt like '22023/li_engagement_steps: 1 passo(s) de comentario sem idioma%', v_txt);

  update public.ob_steps set content = '{"language":"pt-BR","tone_hint":"leve"}'::jsonb where id = v_s_com;
  update public.ob_campaigns set li_engagement_steps = true where id = v_camp;
  select li_engagement_steps into v_txt from public.ob_campaigns where id = v_camp;
  insert into _t35_res values ('03 com idioma, campanha pausada e zero matricula: a chave liga',
    (select li_engagement_steps from public.ob_campaigns where id = v_camp), coalesce(v_txt,'(null)'));

  -- uma segunda campanha, para provar as outras duas recusas sem sujar a piloto
  insert into public.ob_campaigns (name, status) values ('_t35 recusas', 'active') returning id into v_camp2;
  insert into public.ob_sequences (campaign_id, name, version, is_active)
  values (v_camp2, '_t35 seq2', 'A', true) returning id into v_seq2;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq2, 1, 'linkedin_visit', '{}') returning id into v_s_off;
  v_txt := pg_temp._t35_falha(format('update public.ob_campaigns set li_engagement_steps = true where id = %L', v_camp2));
  insert into _t35_res values ('04 RF-19: ligar a chave em campanha no ar e recusado (status = active)',
    v_txt like '22023/li_engagement_steps: so pode ser ligada com a campanha pausada%', v_txt);

  -- a piloto ganha as pessoas: a partir daqui a chave e de MAO UNICA nela
  v_e_ok  := pg_temp._t35_nova('feliz',   v_s_vis, c_a);
  v_e_opt := pg_temp._t35_nova('optout',  v_s_vis, c_a);
  v_e_blk := pg_temp._t35_nova('cliente', v_s_vis, c_a, '_T35 Cliente Ativo SA');
  v_e_sp  := pg_temp._t35_nova('sempub',  v_s_com, c_a);
  v_e_ne  := pg_temp._t35_nova('naoelig', v_s_com, c_a);
  v_e_pf  := pg_temp._t35_nova('semperf', v_s_vis, c_a);
  v_e_cap := pg_temp._t35_nova('noteto',  v_s_com, c_teto);
  v_e_unc := pg_temp._t35_nova('incerto', v_s_com, c_a);
  v_e_rec := pg_temp._t35_nova('reconc',  v_s_com, c_a);
  v_e_esp := pg_temp._t35_nova('espaco',  v_s_vis, c_a);
  v_e_fora:= pg_temp._t35_nova('forajan', v_s_vis, c_fora);
  v_e_lik := pg_temp._t35_nova('curtpul', v_s_lik, c_a);

  -- 05 A MAO UNICA, numa campanha descartavel: a da piloto NAO pode ser usada aqui, porque
  -- desligar a chave dela seria irreversivel (e o proprio ponto da asercao) e derrubaria todo
  -- o resto da suite. Aqui o ciclo inteiro acontece numa campanha de 1 lead.
  insert into public.ob_campaigns (name, status) values ('_t35 mao unica', 'paused') returning id into v_camp3;
  insert into public.ob_sequences (campaign_id, name, version, is_active)
  values (v_camp3, '_t35 seq3', 'A', true) returning id into v_seq3;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq3, 1, 'linkedin_visit', '{}') returning id into v_s_um;
  update public.ob_campaigns set li_engagement_steps = true where id = v_camp3;   -- pausada e sem gente: passa
  perform pg_temp._t35_nova('maounica', v_s_um, c_a);
  update public.ob_campaigns set li_engagement_steps = false where id = v_camp3;  -- desligar sempre passa
  v_txt := pg_temp._t35_falha(format('update public.ob_campaigns set li_engagement_steps = true where id = %L', v_camp3));
  insert into _t35_res values ('05 MAO UNICA: depois de carregar gente a chave NAO volta mais - desligar passa, religar e recusado',
    v_txt like '22023/li_engagement_steps: so pode ser ligada em campanha sem leads carregados (1 matricula(s))%', v_txt);

  -- A campanha da piloto tem 12 matriculas daqui em diante (a 13a, a da asercao 40, nasce depois
  -- das asercoes de status, para nao mexer no numero que a 47 confere).

  -- #128: o trigger confere o INSTANTE do update, nao uma ordem. Passo criado depois escapa.
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 5, 'linkedin_comment_post', '{}') returning id into v_s_com2;
  v_st := public.ob_li_engagement_status(v_camp);
  insert into _t35_res values ('06 #128: passo de comentario criado DEPOIS da chave escapa do trigger, e quem acusa e o status',
    (v_st#>>'{resumo_ativacao,comentarios_sem_idioma}')::int = 1,
    coalesce(v_st#>>'{resumo_ativacao,comentarios_sem_idioma}','(null)'));

  update public.ob_steps set content = '{"language":"pt-BR"}'::jsonb where id = v_s_com2;
  v_st := public.ob_li_engagement_status(v_camp);
  insert into _t35_res values ('07 corrigido o idioma, o status libera: sem idioma = 0, campanha pausada e chave ligada',
    (v_st#>>'{resumo_ativacao,comentarios_sem_idioma}')::int = 0
    and (v_st#>>'{resumo_ativacao,campanha_pausada}')::boolean
    and (v_st#>>'{resumo_ativacao,chave_ligada}')::boolean
    and (v_st#>>'{resumo_ativacao,leads_carregados}')::int = 12,
    v_st->'resumo_ativacao'#>>'{}');

  select count(*) into v_n from public.ob_li_engagements where campaign_id = v_camp;
  select count(*) into v_n2 from public.ob_activities where campaign_id = v_camp;
  insert into _t35_res values ('08 ate aqui NADA saiu: montar, ligar a chave e carregar leads nao publica nem um ato',
    v_n = 0 and v_n2 = 0, format('ledger=%s atividades=%s', v_n, v_n2));

  -- a campanha entra no ar (e so agora o tick a enxerga)
  update public.ob_campaigns set status = 'active' where id = v_camp;

  -- ==================== 09-16: os casos de borda do PRD ======================
  -- 09 opt-out (fonte: ob_leads.unsubscribed)
  select lead_id into v_lead_opt from public.ob_enrollments where id = v_e_opt;
  update public.ob_leads set unsubscribed = true, unsubscribed_at = now() where id = v_lead_opt;
  perform pg_temp._t35_so(v_e_opt);
  v_tick := pg_temp._t35_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e_opt;
  insert into _t35_res values ('09 opt-out: o passo e pulado com li_engage:opt_out e a cadencia SEGUE (RF-22/RF-32)',
    (v_tick->>'skipped')::int = 1
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e_opt
                   and a.event_type = 'step_skipped' and a.payload->>'reason' = 'li_engage:opt_out')
    and v_enr.next_step_id = v_s_lik
    and not exists (select 1 from public.ob_li_engagements g where g.enrollment_id = v_e_opt and g.status <> 'skipped'),
    v_tick::text);

  -- 10 cliente ativo mantido na entrada: empresa bloqueada NAO barra passo (RF-32)
  -- `name_norm` e coluna GENERATED (o banco a calcula e recusa valor explicito, 428C9) e
  -- `motivo` tem CHECK: so cliente | empresa do grupo | parceiro | concorrente | ex-cliente |
  -- opt-out. "Cliente ativo mantido na entrada" e `cliente`.
  insert into public.block_company (company_name, motivo, blocked)
  values ('_T35 Cliente Ativo SA', 'cliente', true);
  perform pg_temp._t35_so(v_e_blk);
  v_tick := pg_temp._t35_tick(false);
  -- PREMISSA, no espirito da asercao 01: "o bloqueio nao barra" so significa alguma coisa se o
  -- bloqueio de fato ALCANCA esta empresa. `name_norm` e GENERATED e derruba o sufixo societario,
  -- entao a fixture poderia nao casar e a asercao passaria pelo motivo errado. Se nao casar, a
  -- suite para aqui em vez de registrar um verde falso.
  if not public.is_blocked(null, '_T35 Cliente Ativo SA') then
    raise exception 'SETUP: a fixture de empresa bloqueada nao casa com is_blocked(); a asercao 10 nao teria sentido';
  end if;
  insert into _t35_res values ('10 cliente ativo mantido na entrada: a empresa ESTA bloqueada (is_blocked true) e mesmo assim o passo acontece (RF-32)',
    (v_tick->>'dispatched')::int = 1
    and exists (select 1 from public.ob_li_engagements g where g.enrollment_id = v_e_blk and g.status = 'queued')
    and position('block_company' in (select prosrc from pg_proc
          where oid = 'public.ob_li_engage_step(ob_enrollments,ob_steps,ob_leads,li_outbox,boolean)'::regprocedure)) = 0,
    v_tick::text);

  perform pg_temp._t35_solta();

  -- 11 sem publicacao (corpo real: prepare devolve skipped)
  perform pg_temp._t35_so(v_e_sp);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  v_j := public.ob_li_record_engagement(null, 'skipped',
    pg_temp._t35_base((v_body->>'enrollment_id')::uuid, (v_body->>'step_id')::uuid) || jsonb_build_object(
      'family','contexto_post', 'reason','li_engage:sem_publicacao',
      'payload', jsonb_build_object('posts_listados', 0)));
  perform pg_temp._t35_so(v_e_sp);
  v_tick := pg_temp._t35_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e_sp;
  -- O contador do tick para uma linha `skipped` e `skipped` (quem devolve `advanced` e a linha
  -- `done`). E o `ob_tick` e GLOBAL: com lote 1 ele pode estar contando matricula de fora do
  -- cenario, entao o que prova o caso e o estado da NOSSA matricula, nao o contador.
  insert into _t35_res values ('11 lead sem publicacao: prepare grava skipped e a cadencia SEGUE para o proximo passo (RF-22)',
    v_enr.next_step_id = v_s_end and (v_tick->>'skipped')::int >= 1
    and exists (select 1 from public.ob_li_engagements g where g.enrollment_id = v_e_sp
                   and g.status = 'skipped' and g.reason = 'li_engage:sem_publicacao'),
    format('proximo_passo=%s tick=%s', coalesce(v_enr.next_step_id::text,'(fim)'), v_tick::text));

  -- 12 nenhum post elegivel (cenario comment_prepare_tres_descartes_e_pula, corpo real)
  perform pg_temp._t35_so(v_e_ne);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  for v_n in 1..3 loop
    perform public.ob_li_record_engagement(null, 'discarded',
      pg_temp._t35_base((v_body->>'enrollment_id')::uuid, (v_body->>'step_id')::uuid) || jsonb_build_object(
        'post_id', 'urn:li:activity:' || v_n::text,
        'post_url', 'https://www.linkedin.com/posts/t35_activity-' || v_n::text,
        'posted_at', '2026-09-16T14:00:00.000Z',
        'family','tema_sensivel', 'reason','li_engage:triagem_comentario:duro',
        'payload', jsonb_build_object('confianca', 0.9)));
  end loop;
  perform public.ob_li_record_engagement(null, 'skipped',
    pg_temp._t35_base((v_body->>'enrollment_id')::uuid, (v_body->>'step_id')::uuid) || jsonb_build_object(
      'family','contexto_post', 'reason','li_engage:sem_post_elegivel',
      'payload', jsonb_build_object('tentados', 3)));
  select count(*) into v_n from public.ob_li_engagements
   where enrollment_id = v_e_ne and status = 'discarded' and family = 'tema_sensivel';
  perform pg_temp._t35_so(v_e_ne);
  v_tick := pg_temp._t35_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e_ne;
  insert into _t35_res values ('12 nenhum post elegivel: 3 descartes por familia + skipped sem_post_elegivel, e a cadencia segue',
    v_n = 3 and v_enr.next_step_id = v_s_end and (v_tick->>'skipped')::int >= 1
    and exists (select 1 from public.ob_li_engagements g where g.enrollment_id = v_e_ne
                   and g.status = 'skipped' and g.reason = 'li_engage:sem_post_elegivel'),
    format('descartes=%s proximo_passo=%s tick=%s', v_n, coalesce(v_enr.next_step_id::text,'(fim)'), v_tick::text));

  -- 13 perfil nao encontrado na visita (cenario visit_perfil_inexistente)
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_pf);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'skipped',
    '{"family":"nao_avaliavel","reason":"li_engage:perfil_nao_encontrado","payload":{"http":404,"type":"errors/resource_not_found"}}'::jsonb);
  perform pg_temp._t35_so(v_e_pf);
  v_tick := pg_temp._t35_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e_pf;
  insert into _t35_res values ('13 perfil nao encontrado: a visita e pulada com o motivo e o passo ENCERRA - a matricula vai para o passo seguinte, nao volta a tentar (M1 da 5.0)',
    v_enr.next_step_id = v_s_lik and (v_tick->>'skipped')::int >= 1
    and exists (select 1 from public.ob_li_engagements g where g.enrollment_id = v_e_pf
                   and g.status = 'skipped' and g.reason = 'li_engage:perfil_nao_encontrado'),
    format('proximo_passo=%s tick=%s', coalesce(v_enr.next_step_id::text,'(fim)'), v_tick::text));

  -- 14 conta no teto (daily_comment_cap = 0, que e a parada de emergencia manual).
  -- O teto so e consultado quando JA existe um `ready`: sem ele o passo dispara `prepare` e
  -- reserva LEITURA, que e outra cota. Por isso o preparo vem antes.
  perform pg_temp._t35_so(v_e_cap);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  perform public.ob_li_record_engagement(null, 'ready',
    pg_temp._t35_base((v_body->>'enrollment_id')::uuid, (v_body->>'step_id')::uuid) || jsonb_build_object(
      'post_id','urn:li:activity:7522000000000000001',
      'post_url','https://www.linkedin.com/posts/t35_activity-7522000000000000001',
      'posted_at','2026-09-11T15:00:00.000Z','post_language','pt','comment_language','pt-BR',
      'comment_text', c_text,
      'payload', jsonb_build_object('triagem_comentario','ok','confianca',0.95,'validador','ok','juiz','ok')));
  perform pg_temp._t35_so(v_e_cap);
  v_q0 := pg_temp._t35_fila();
  v_tick := pg_temp._t35_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e_cap;
  insert into _t35_res values ('14 conta no teto: com o texto ja pronto, o passo devolve skipped_cap, ADIA (nunca troca de conta) e NAO enfileira nada',
    (v_tick->>'skipped_cap')::int = 1 and pg_temp._t35_fila() = v_q0
    and v_enr.next_run_at > now() and v_enr.assigned_linkedin_account = c_teto
    and not exists (select 1 from public.ob_li_engagements g where g.enrollment_id = v_e_cap
                      and g.status in ('queued','in_flight','done')),
    v_tick::text);

  -- 15 espacamento: as reservas acima sao recentes; a proxima na MESMA conta e barrada.
  -- Uma chamada por verdito, guardada em variavel: chamar de novo dentro do detalhe mudaria
  -- o estado que a propria asercao esta medindo.
  v_txt := public.ob_li_reserve_engagement(c_a, 'visit');
  v_md5 := public.ob_li_reserve_engagement(c_teto, 'comment');
  insert into _t35_res values ('15 as duas guardas se distinguem: espacamento na conta A devolve spacing (adia minutos), teto zero devolve cap (adia para a janela seguinte)',
    v_txt = 'spacing' and v_md5 = 'cap', format('a=%s teto=%s', v_txt, v_md5));

  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_esp);
  v_tick := pg_temp._t35_tick(false);
  select count(*) into v_n from public.ob_li_engagements g
    join public.ob_enrollments e on e.id = g.enrollment_id
    join public.ob_leads l on l.id = e.lead_id
   where l.first_name = '_t35' and g.unipile_account_id is distinct from e.assigned_linkedin_account;
  -- O caso que importa e o da conta no teto: havendo outra conta COM folga no mesmo mercado
  -- (`c_a`), o passo poderia ser tentado a migrar o trabalho para la. Ele nao migra - adia.
  insert into _t35_res values ('16 a conta NUNCA troca (RF-21): a matricula no teto nao teve o trabalho passado para a conta com folga, e nenhuma linha do ledger saiu da conta fixada',
    v_n = 0 and (v_tick->>'dispatched')::int = 1
    and not exists (select 1 from public.ob_li_engagements g
                     where g.enrollment_id = v_e_cap and g.unipile_account_id is distinct from c_teto),
    format('trocadas=%s', v_n));

  -- 49 a JANELA da conta: mercado fechado nao deixa o passo acontecer. E criterio de seguir da
  -- piloto ("100% dentro da janela da conta"), entao o E2E tem de exercita-lo, e nao so declarar
  -- o mercado fechado na fixture.
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_fora);
  v_q0 := pg_temp._t35_fila();
  v_tick := pg_temp._t35_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e_fora;
  insert into _t35_res values ('49 RF-20: fora da janela DA CONTA o passo nao acontece - a matricula adia, nada e enfileirado e nenhuma linha entra no ledger',
    (v_tick->>'out_of_window')::int >= 1 and v_enr.next_run_at > now()
    and pg_temp._t35_fila() = v_q0
    and not exists (select 1 from public.ob_li_engagements g where g.enrollment_id = v_e_fora),
    format('devida_em=%s tick=%s', v_enr.next_run_at, v_tick::text));

  -- 50 CURTIDA PULADA: o veredito `duro` da triagem de comentario barra tambem a curtida
  -- (RF-33 + decisao 7), e o passo e pulado com o motivo, como o de comentario.
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_lik);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  perform public.ob_li_record_engagement(null, 'discarded',
    pg_temp._t35_base((v_body->>'enrollment_id')::uuid, (v_body->>'step_id')::uuid) || jsonb_build_object(
      'post_id','urn:li:activity:7533000000000000001',
      'post_url','https://www.linkedin.com/posts/t35_activity-7533000000000000001',
      'posted_at','2026-09-16T14:00:00.000Z',
      'family','tema_sensivel', 'reason','li_engage:triagem_comentario:duro',
      'payload', jsonb_build_object('confianca', 0.9)));
  perform public.ob_li_record_engagement(null, 'skipped',
    pg_temp._t35_base((v_body->>'enrollment_id')::uuid, (v_body->>'step_id')::uuid) || jsonb_build_object(
      'family','contexto_post', 'reason','li_engage:sem_post_elegivel',
      'payload', jsonb_build_object('tentados', 1)));
  perform pg_temp._t35_so(v_e_lik);
  v_tick := pg_temp._t35_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e_lik;
  insert into _t35_res values ('50 RF-33: a CURTIDA tambem e pulada quando a triagem reprova o post - descarte por tema_sensivel, passo pulado com motivo e cadencia segue',
    v_enr.next_step_id = v_s_com and (v_tick->>'skipped')::int >= 1
    and exists (select 1 from public.ob_li_engagements g where g.enrollment_id = v_e_lik
                   and g.action = 'like' and g.status = 'discarded' and g.family = 'tema_sensivel')
    and exists (select 1 from public.ob_li_engagements g where g.enrollment_id = v_e_lik
                   and g.action = 'like' and g.status = 'skipped'),
    format('proximo_passo=%s tick=%s', coalesce(v_enr.next_step_id::text,'(fim)'), v_tick::text));

  -- ==================== 17-26: o caminho feliz, pelo corpo enfileirado =======
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_ok);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  select * into v_row from public.ob_li_engagements where enrollment_id = v_e_ok and step_id = v_s_vis;
  insert into _t35_res values ('17 visita: o preludio cria o li_outbox, a funcao reserva e enfileira {action:visit, engagement_id} da linha queued',
    (v_tick->>'dispatched')::int = 1 and v_row.status = 'queued' and v_row.unipile_account_id = c_a
    and v_body = jsonb_build_object('action','visit','engagement_id',v_row.id)
    and exists (select 1 from public.li_outbox where ob_enrollment_id = v_e_ok),
    coalesce(v_body::text,'(sem corpo)'));

  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'in_flight', '{}'::jsonb);
  update public.li_outbox set provider_id = 'ACoT35Lead', network_distance = 'DISTANCE_2', updated_at = now()
   where ob_enrollment_id = v_e_ok;
  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'done', '{"payload":{"http":200}}'::jsonb);
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_ok);
  v_tick := pg_temp._t35_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e_ok;
  select * into v_row from public.ob_li_engagements where enrollment_id = v_e_ok and step_id = v_s_vis;
  insert into _t35_res values ('18 visita done: avanca para a curtida, ledger done com conta e done_at, evento li_profile_visited',
    (v_tick->>'advanced')::int = 1 and v_enr.next_step_id = v_s_lik
    and v_row.status = 'done' and v_row.done_at is not null and v_row.unipile_account_id = c_a
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e_ok and a.event_type = 'li_profile_visited'),
    v_tick::text);

  perform pg_temp._t35_so(v_e_ok);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  insert into _t35_res values ('19 curtida sem ready: o tick enfileira {action:prepare, enrollment_id, step_id} - preparo antes de agir',
    (v_tick->>'dispatched')::int = 1
    and v_body = jsonb_build_object('action','prepare','enrollment_id',v_e_ok,'step_id',v_s_lik),
    coalesce(v_body::text,'(sem corpo)'));

  v_j := public.ob_li_record_engagement(null, 'ready',
    pg_temp._t35_base((v_body->>'enrollment_id')::uuid, (v_body->>'step_id')::uuid) || jsonb_build_object(
      'post_id', c_post_c, 'post_url', c_url_c, 'posted_at','2026-09-11T15:00:00.000Z',
      'reaction_type','linkedin_like',
      'payload', jsonb_build_object('triagem_curtida','ok','triagem_comentario','ok')));
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_ok);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  insert into _t35_res values ('20 curtida pronta: o tick reserva e enfileira {action:like, engagement_id} da linha ready',
    (v_tick->>'dispatched')::int = 1
    and v_body = jsonb_build_object('action','like','engagement_id',(v_j->>'engagement_id')::uuid),
    coalesce(v_body::text,'(sem corpo)'));

  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'done',
    '{"reaction_type":"linkedin_like","payload":{"http":201}}'::jsonb);
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_ok);
  v_tick := pg_temp._t35_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e_ok;
  select * into v_row from public.ob_li_engagements where id = (v_body->>'engagement_id')::uuid;
  insert into _t35_res values ('21 curtida done: avanca para o comentario, ledger done com post_id e post_url, evento li_post_liked',
    (v_tick->>'advanced')::int = 1 and v_enr.next_step_id = v_s_com
    and v_row.status = 'done' and v_row.post_id = c_post_c and v_row.post_url is not null
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e_ok and a.event_type = 'li_post_liked'),
    v_tick::text);

  perform pg_temp._t35_so(v_e_ok);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  v_j := public.ob_li_record_engagement(null, 'ready',
    pg_temp._t35_base((v_body->>'enrollment_id')::uuid, (v_body->>'step_id')::uuid) || jsonb_build_object(
      'post_id', c_post_c, 'post_url', c_url_c, 'posted_at','2026-09-11T15:00:00.000Z',
      'post_language','en', 'comment_language','pt-BR', 'comment_text', c_text,
      'payload', jsonb_build_object('triagem_comentario','ok','confianca',0.95,'validador','ok','juiz','ok')));
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_ok);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  v_id := (v_body->>'engagement_id')::uuid;
  insert into _t35_res values ('22 comentario: prepare grava o ready com o texto ja validado, e so entao o tick enfileira {action:comment}',
    (v_tick->>'dispatched')::int = 1 and v_body = jsonb_build_object('action','comment','engagement_id', v_id)
    and (select comment_text from public.ob_li_engagements where id = v_id) = c_text,
    coalesce(v_body::text,'(sem corpo)'));

  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'done',
    '{"comment_id":"7505999999999999999","payload":{"http":201}}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  -- O idioma e lido do PROPRIO passo, nao de um literal: assim uma divergencia entre o que a
  -- sequencia define e o que o ledger guardou reprova aqui. (Quem DECIDE o idioma e a edge, e
  -- isso esta na suite Node; o que esta suite prova e que passo e ledger nao se separam.)
  insert into _t35_res values ('23 comentario done: ledger com comment_id, texto exato, post_url e o idioma DO PASSO da sequencia; evento li_post_commented',
    v_row.status = 'done' and v_row.comment_id = '7505999999999999999'
    and v_row.comment_text = c_text
    and v_row.comment_language = (select content->>'language' from public.ob_steps where id = v_s_com)
    and v_row.post_url = c_url_c and v_row.done_at is not null
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e_ok and a.event_type = 'li_post_commented'),
    format('status=%s id=%s', v_row.status, coalesce(v_row.comment_id,'(null)')));

  v_txt := pg_temp._t35_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,'
    || 'post_id,post_url,comment_text,comment_language,status,done_at) values (''comment'',%L,%L,%L,%L,%L,'
    || '''urn:li:activity:999'',''https://x/9'',''t'',''pt-BR'',''done'',now())',
    v_camp, v_e_ok, v_s_com, (select lead_id from public.ob_enrollments where id = v_e_ok), c_a));
  insert into _t35_res values ('24 100% de rastreabilidade: o ledger RECUSA comentario done sem comment_id, e pelo CHECK certo',
    v_txt = '23514/ob_li_engagements_comment_done_check', v_txt);

  -- Dois ticks: o primeiro AVANCA do comentario `done` para o passo `end`; o segundo executa o
  -- `end` e encerra a matricula.
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_ok);
  v_tick := pg_temp._t35_tick(false);
  perform pg_temp._t35_so(v_e_ok);
  v_tick := pg_temp._t35_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e_ok;
  insert into _t35_res values ('25 a cadencia so de engajamento chega ao fim sozinha: 3 passos executados e matricula completed',
    v_enr.steps_executed = 3 and v_enr.status = 'completed', format('passos=%s status=%s', v_enr.steps_executed, v_enr.status));

  select jsonb_object_agg(action, reserved_count) into v_j
    from public.li_sender_engagement_usage where unipile_account_id = c_a;
  select react_reserved_count into v_n from public.li_senders where unipile_account_id = c_a;
  insert into _t35_res values ('26 RF-21: os passos novos gastam COTA PROPRIA por tipo e nao tocam a cota de reacao da rotina do v1',
    (v_j->>'visit')::int >= 1 and (v_j->>'like')::int >= 1 and (v_j->>'comment')::int >= 1
    and coalesce(v_n, 0) = 0, format('uso=%s react_v1=%s', v_j::text, coalesce(v_n,0)));

  -- ==================== 27-31: uncertain, reconcile e a vaga =================
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_unc);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  v_j := public.ob_li_record_engagement(null, 'ready',
    pg_temp._t35_base((v_body->>'enrollment_id')::uuid, (v_body->>'step_id')::uuid) || jsonb_build_object(
      'post_id','urn:li:activity:7511000000000000001',
      'post_url','https://www.linkedin.com/posts/t35_activity-7511000000000000001',
      'posted_at','2026-09-11T15:00:00.000Z','post_language','pt','comment_language','pt-BR',
      'comment_text', c_text,
      'payload', jsonb_build_object('triagem_comentario','ok','confianca',0.95,'validador','ok','juiz','ok')));
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_unc);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  v_id := (v_body->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'uncertain',
    '{"reason":"li_engage:incerto:rede_ou_timeout","payload":{"http":0,"type":null}}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t35_res values ('27 timeout depois do envio: a linha vira uncertain (nunca um segundo POST) e sai o evento li_comment_uncertain',
    v_row.status = 'uncertain'
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e_unc and a.event_type = 'li_comment_uncertain'),
    v_row.status);

  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_unc);
  v_tick := pg_temp._t35_tick(false);
  v_body := pg_temp._t35_corpo();
  insert into _t35_res values ('28 uncertain: o tick seguinte dispara {action:reconcile} da MESMA linha, e nao um comentario novo',
    v_body = jsonb_build_object('action','reconcile','engagement_id', v_id),
    coalesce(v_body::text,'(sem corpo)'));

  perform public.ob_li_record_engagement(v_id, 'done',
    '{"comment_id":"7511999999999999999","payload":{"http":200,"via":"reconcile"}}'::jsonb);
  select count(*) into v_n from net.http_request_queue q
   where q.url = c_url and convert_from(q.body,'UTF8')::jsonb = jsonb_build_object('action','comment','engagement_id', v_id);
  insert into _t35_res values ('29 reconcile achou: a linha fecha done com o comment_id do provedor, sem NENHUM segundo POST de comentario (RF-27)',
    (select status from public.ob_li_engagements where id = v_id) = 'done' and v_n = 1,
    format('posts_de_comentario_para_esta_linha=%s', v_n));

  -- a vaga do comentario e por (conta, post) e queima na primeira tentativa
  v_txt := pg_temp._t35_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,'
    || 'post_id,post_url,status) values (''comment'',%L,%L,%L,%L,%L,%L,''https://x/1'',''queued'')',
    v_camp, v_e_rec, v_s_com, (select lead_id from public.ob_enrollments where id = v_e_rec), c_a,
    'urn:li:activity:7511000000000000001'));
  insert into _t35_res values ('30 RF-27: a vaga do comentario e (conta, post) e ja esta queimada - uma segunda linha na mesma publicacao e RECUSADA, e pelo indice certo',
    v_txt = '23505/uidx_ob_li_eng_comment_slot', v_txt);

  v_txt := pg_temp._t35_falha(format(
    'insert into public.ob_li_engagements (action,campaign_id,enrollment_id,step_id,lead_id,unipile_account_id,'
    || 'post_id,post_url,status) values (''like'',%L,%L,%L,%L,%L,%L,''https://x/1'',''queued'')',
    v_camp, v_e_rec, v_s_lik, (select lead_id from public.ob_enrollments where id = v_e_rec), c_a,
    'urn:li:activity:7511000000000000001'));
  insert into _t35_res values ('31 RF-26: cada acao so evita repetir a SI MESMA - a mesma conta PODE curtir a publicacao que ela comentou',
    v_txt = 'NAO FALHOU', v_txt);

  -- ==================== 32-37: a leitura das respostas =======================
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t35_res values ('32 comentario done AGENDA o acompanhamento: watch_until em 14 dias e a primeira checagem marcada (RF-39)',
    v_row.watch_until is not null and v_row.next_watch_at is not null
    and v_row.watch_until > now() + interval '13 days' and v_row.watch_until < now() + interval '15 days',
    format('until=%s next=%s', v_row.watch_until, v_row.next_watch_at));

  -- A agenda so anda quando a checagem esta DEVIDA. Despachar antes da hora e no-op de
  -- proposito (`checagem_nao_devida`) - senao um disparo perdido adiantaria a agenda de graca.
  -- Com a checagem vencida, o despacho ja marca o proximo horario, para que uma edge lenta ou
  -- fora do ar nao deixe a checagem pendurada.
  -- O UPDATE cru abaixo e SO relogio (recua `done_at` e vence a checagem), como o `next_run_at`
  -- das matriculas: nao passa pelo escritor porque nao e transicao.
  v_ts := v_row.next_watch_at;
  perform public.ob_li_record_engagement(v_id, 'watch_dispatched', '{}'::jsonb);
  select next_watch_at into v_ts2 from public.ob_li_engagements where id = v_id;
  update public.ob_li_engagements
     set done_at = now() - interval '3 hours', next_watch_at = now() - interval '1 minute'
   where id = v_id;
  perform public.ob_li_record_engagement(v_id, 'watch_dispatched', '{}'::jsonb);
  select next_watch_at into v_ts3 from public.ob_li_engagements where id = v_id;
  insert into _t35_res values ('33 a agenda so anda quando a checagem vence: despacho adiantado e no-op, despacho de checagem vencida ja marca o proximo horario',
    v_ts2 = v_ts and v_ts3 > now(),
    format('marcada=%s apos_despacho_adiantado=%s apos_despacho_devido=%s', v_ts, v_ts2, v_ts3));

  -- patch VAZIO de proposito: das transicoes de acompanhamento, so `reply_received` aceita
  -- chave (reply_comment_id, lead_replied_at) e `watch_expired`/`reply_abandoned` aceitam
  -- `motivo`. `watch_read` nao aceita nenhuma - o escritor recusa com 22023.
  perform public.ob_li_record_engagement(v_id, 'watch_read', '{}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t35_res values ('34 leitura provada sem resposta: segue em acompanhamento, sem lead_replied_at e sem aviso',
    v_row.lead_replied_at is null and v_row.reply_notified_at is null and v_row.next_watch_at is not null,
    format('replied=%s notified=%s', coalesce(v_row.lead_replied_at::text,'(null)'), coalesce(v_row.reply_notified_at::text,'(null)')));

  perform public.ob_li_record_engagement(v_id, 'reply_received',
    '{"reply_comment_id":"7512000000000000001","lead_replied_at":"2026-09-22T12:00:00.000Z"}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  -- A promessa da LGPD aqui e sobre o ESQUEMA, entao ela se prova no catalogo. Olhar o conteudo
  -- da linha nao provaria nada: `row(...)::text` rende VALORES, nao nomes de coluna, e nunca
  -- poderia falhar. O unico texto que o ledger guarda e o NOSSO comentario.
  select count(*) into v_n from information_schema.columns
   where table_schema = 'public' and table_name = 'ob_li_engagements'
     and column_name ~ '(text|body|conteudo|content|mensagem)' and column_name <> 'comment_text';
  insert into _t35_res values ('35 resposta do lead: o ledger guarda SO id e horario, e nao tem coluna nenhuma para o texto dela (LGPD)',
    v_row.lead_replied_at is not null and v_row.reply_comment_id = '7512000000000000001'
    and v_n = 0,
    format('replied_em=%s id=%s colunas_de_texto_alem_do_nosso_comentario=%s',
           v_row.lead_replied_at, v_row.reply_comment_id, v_n));

  -- Os nomes tem de ser os que o motor REALMENTE escreve quando um lead responde a campanha -
  -- conferidos em ob_activities: `enrollment_stopped_reply` e `reply_received_no_stop`. Uma lista
  -- de nomes que nao existem tornaria esta asercao vacua, e ela e a unica guarda do RF-40 aqui.
  select count(*) into v_n from public.ob_activities a
   where a.enrollment_id = v_e_unc
     and a.event_type in ('enrollment_stopped_reply', 'reply_received_no_stop');
  select * into v_enr from public.ob_enrollments where id = v_e_unc;
  insert into _t35_res values ('36 RF-40: a resposta ao comentario NAO e resposta da campanha - nenhum dos dois eventos de resposta do motor, matricula nao vira replied, e o unico evento e o li_comment_reply_received',
    v_n = 0 and v_enr.status <> 'replied'
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e_unc
                   and a.event_type = 'li_comment_reply_received'),
    format('eventos_de_resposta_da_campanha=%s status=%s', v_n, v_enr.status));

  select lead_id into v_lead_unc from public.ob_enrollments where id = v_e_unc;
  update public.ob_leads set do_not_contact = true where id = v_lead_unc;
  perform public.ob_li_record_engagement(v_id, 'watch_expired', '{"motivo":"opt_out"}'::jsonb);
  select * into v_row from public.ob_li_engagements where id = v_id;
  -- O titulo diz o que ESTA asercao prova: que o encerramento por opt-out zera a agenda e NAO
  -- desfaz o que ja saiu. O elo causal (o lead com opt-out faz o cron encerrar) mora em
  -- `ob_li_comment_watch` e e coberto pela suite 029 - aqui ele nao seria provado.
  insert into _t35_res values ('37 o encerramento por opt-out (decisao 12) zera a agenda e NAO desfaz nada: o comentario publicado continua done, com id e texto',
    v_row.next_watch_at is null and v_row.status = 'done' and v_row.comment_id is not null
    and v_row.comment_text is not null,
    format('next_watch=%s status=%s', coalesce(v_row.next_watch_at::text,'(null)'), v_row.status));

  -- ==================== 38-40: pausar interrompe SO o futuro =================
  -- O `ob_tick` e GLOBAL: ele vai continuar processando o resto do motor, e com lote 1 o que
  -- ele conta pode ser matricula de fora daqui. O que a pausa promete e sobre a NOSSA campanha,
  -- e e isso que se mede: a matricula fica devida (next_run_at intocado) e nada novo acontece.
  update public.ob_campaigns set status = 'paused' where id = v_camp;
  perform pg_temp._t35_solta();
  perform pg_temp._t35_so(v_e_rec);
  select count(*) into v_n  from public.ob_activities     where campaign_id = v_camp;
  select count(*) into v_n2 from public.ob_li_engagements where campaign_id = v_camp;
  v_tick := pg_temp._t35_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e_rec;
  insert into _t35_res values ('38 pausar a campanha interrompe o FUTURO: a matricula fica onde estava e nenhum ato novo e registrado nela',
    v_enr.next_run_at = c_velho
    and (select count(*) from public.ob_activities     where campaign_id = v_camp) = v_n
    and (select count(*) from public.ob_li_engagements where campaign_id = v_camp) = v_n2,
    format('devida_em=%s atividades=%s ledger=%s tick_global=%s',
           v_enr.next_run_at, v_n, v_n2, v_tick::text));

  select count(*) into v_n from public.ob_li_engagements
   where campaign_id = v_camp and action = 'comment' and status = 'done';
  v_st := public.ob_li_engagement_status(v_camp);
  insert into _t35_res values ('39 ... e o que JA SAIU permanece: os comentarios done continuam no ledger e continuam na lista de remocao manual (RF-41)',
    v_n = 2 and jsonb_array_length(v_st->'comentarios_publicados') = 2,
    format('done=%s lista=%s', v_n, jsonb_array_length(v_st->'comentarios_publicados')));

  -- ==================== 41-47: o status e as metricas ========================
  v_st := public.ob_li_engagement_status(v_camp);
  insert into _t35_res values ('41 RF-43: volume por tipo, os tres juntos, com concluidos e pulados separados',
    (v_st#>>'{volume,visita,concluidos}')::int = 1
    and (v_st#>>'{volume,curtida,concluidos}')::int = 1
    and (v_st#>>'{volume,comentario,concluidos}')::int = 2
    and (v_st#>>'{volume,visita,passos_pulados}')::int = 2      -- opt-out e perfil nao encontrado
    and (v_st#>>'{volume,curtida,passos_pulados}')::int = 1,    -- a curtida da asercao 50
    v_st->'volume'#>>'{}');

  select v_st#>'{comentarios_publicados,0}' into v_j;
  insert into _t35_res values ('42 RF-41: a lista de remocao traz publicacao, texto EXATO, o perfil que comentou e a data',
    (select bool_and(x->>'post_url' is not null and x->>'texto' is not null
                     and x->>'conta_nome' = '_t35 conta A' and x->>'comentado_em' is not null)
       from jsonb_array_elements(v_st->'comentarios_publicados') x)
    and exists (select 1 from jsonb_array_elements(v_st->'comentarios_publicados') x where x->>'texto' = c_text),
    coalesce(v_j::text,'(vazia)'));

  insert into _t35_res values ('43 RF-35: pulados por motivo e descartes por familia, agrupados e sem erro',
    exists (select 1 from jsonb_array_elements(v_st->'pulados_por_motivo') x where x->>'motivo' = 'li_engage:opt_out')
    and exists (select 1 from jsonb_array_elements(v_st->'pulados_por_motivo') x where x->>'motivo' = 'li_engage:sem_post_elegivel')
    -- 4 = os 3 descartes do comentario sem post elegivel (asercao 12) + o da curtida (asercao 50)
    and exists (select 1 from jsonb_array_elements(v_st->'descartes_por_familia') x
                  where x->>'familia' = 'tema_sensivel' and (x->>'total')::int = 4),
    format('pulados=%s descartes=%s', v_st->'pulados_por_motivo', v_st->'descartes_por_familia'));

  insert into _t35_res values ('44 RF-40: a resposta aparece no status, contada como resposta AO COMENTARIO',
    (v_st#>>'{respostas,total}')::int = 1 and (v_st#>>'{respostas,leads}')::int = 1,
    v_st->'respostas'#>>'{}');

  select x into v_j from jsonb_array_elements(v_st->'cotas') x where x->>'conta_nome' = '_t35 conta A';
  -- 23/11/6 sao os tetos que ESTA conta sintetica carrega, e nao existem em producao (onde o
  -- trio e 30/15/8). Se o status imprimisse numero fixo, esta asercao reprovaria.
  insert into _t35_res values ('45 RF-43: cota por conta E por tipo, com o teto LIDO DA CONTA - 23/11/6, que nao sao os 30/15/8 de producao',
    (v_j#>>'{visita,teto}')::int = 23 and (v_j#>>'{curtida,teto}')::int = 11
    and (v_j#>>'{comentario,teto}')::int = 6 and (v_j#>>'{comentario,usado}')::int = 2,
    coalesce(v_j::text,'(sem a conta)'));

  -- Os dois `>=` abaixo sao limites de propósito: o valor EXATO de `posts_analisados` e de
  -- `resumo_ativacao.passos` e propriedade da definicao de `ob_li_engagement_status`, e e la que
  -- ele esta fixado - na suite 031, que confere o retorno campo a campo. Aqui o que importa e
  -- que a metrica enxerga o cenario deste E2E.
  insert into _t35_res values ('46 as duas metricas do PRD saem do proprio registro: taxa de resposta e aproveitamento da triagem',
    (v_st#>>'{metricas,taxa_de_resposta,leads_comentados}')::int = 2
    and (v_st#>>'{metricas,taxa_de_resposta,leads_com_resposta}')::int = 1
    and (v_st#>>'{metricas,taxa_de_resposta,pct}')::numeric = 50.0
    and (v_st#>>'{metricas,aproveitamento_da_triagem,posts_analisados}')::int >= 3,
    v_st->'metricas'#>>'{}');

  insert into _t35_res values ('47 o resumo de ativacao le o estado de verdade: chave ligada, as 12 pessoas carregadas e nenhum passo de comentario sem idioma',
    (v_st#>>'{resumo_ativacao,chave_ligada}')::boolean
    and (v_st#>>'{resumo_ativacao,leads_carregados}')::int = 12
    and (v_st#>>'{resumo_ativacao,comentarios_sem_idioma}')::int = 0
    and jsonb_array_length(v_st#>'{resumo_ativacao,passos}') >= 3,
    v_st->'resumo_ativacao'#>>'{}');

  -- ==================== 40: desligar a chave e PULAR, nao parar ==============
  -- Vem por ULTIMO de proposito: desligar a chave e irreversivel nesta campanha (asercao 05),
  -- entao tudo o que le o status precisa ter acontecido antes.
  update public.ob_campaigns set status = 'active' where id = v_camp;
  update public.ob_campaigns set li_engagement_steps = false where id = v_camp;
  v_e_off := pg_temp._t35_nova('chaveoff', v_s_vis, c_a);
  perform pg_temp._t35_so(v_e_off);
  v_tick := pg_temp._t35_tick(false);
  insert into _t35_res values ('40 desligar a chave numa campanha NO AR nao para: PULA o passo (linkedin_step_deferred) e avanca a matricula, sem publicar nada',
    (v_tick->>'skipped')::int = 1
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e_off
                   and a.event_type = 'step_skipped' and a.payload->>'reason' = 'linkedin_step_deferred')
    and not exists (select 1 from public.ob_li_engagements g where g.enrollment_id = v_e_off),
    v_tick::text);

  -- ==================== 48: RF-44 / RF-19, pelo criterio LITERAL =============
  -- ⚠️ Esta asercao media "zero em QUALQUER campanha real", e a PILOTO do RF-45 (24/09) tornou
  -- essa premissa falsa: ela tem a chave ligada e os tres passos, de proposito. O criterio do
  -- PRD nunca foi "zero em qualquer lugar" — e "0 passos novos executados em campanha criada
  -- ANTES desta feature" (RF-19), e o corte e `created_at`, que `ob_campaigns` tem. E o mesmo
  -- achado M-15 do review da 10.0, que ja tinha corrigido o §5.6 do GO-LIVE e nao chegou aqui.
  -- Medir "zero em qualquer lugar" agora so teria duas saidas: reprovar para sempre, ou ser
  -- afrouxada para nao medir nada. O criterio literal e mais forte e nao envelhece.
  select count(*) into v_n from public.ob_campaigns c
   where c.li_engagement_steps
     and c.name not like '\_t35%'
     and c.created_at < c_corte_feature;
  select count(*) into v_n2 from public.ob_steps s
    join public.ob_sequences q on q.id = s.sequence_id
    join public.ob_campaigns c on c.id = q.campaign_id
   where s.type in ('linkedin_visit','linkedin_react_post','linkedin_comment_post','linkedin_reply_comment')
     and c.name not like '\_t35%'
     and c.created_at < c_corte_feature;
  -- E o ledger fecha o circulo: nenhuma linha de engajamento pode existir em campanha anterior
  -- a feature. Sem isto, uma campanha antiga que alguem tivesse ligado e desligado passaria.
  select count(*) into v_n3 from public.ob_li_engagements g
    join public.ob_campaigns c on c.id = g.campaign_id
   where c.name not like '\_t35%' and c.created_at < c_corte_feature;
  -- `linkedin_reply_comment` NAO esta implementado (e pulado em silencio): ele tem de ser zero
  -- em TODA campanha, nova inclusive — aqui o "zero em qualquer lugar" continua sendo o certo.
  select count(*) into v_n4 from public.ob_steps s
    join public.ob_sequences q on q.id = s.sequence_id
    join public.ob_campaigns c on c.id = q.campaign_id
   where s.type = 'linkedin_reply_comment' and c.name not like '\_t35%';
  insert into _t35_res values ('48 RF-44/RF-19: nenhuma campanha ANTERIOR a feature tem a chave, passo novo ou linha no registro — e reply_comment (nao implementado) e zero em qualquer campanha',
    v_n = 0 and v_n2 = 0 and v_n3 = 0 and v_n4 = 0,
    format('anteriores: com_chave=%s com_passo=%s com_ledger=%s | reply_comment em qualquer campanha=%s',
           v_n, v_n2, v_n3, v_n4));

  -- ===================== PLACAR, com guarda (#48) ============================
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail from _t35_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;
  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t35_res where ok is not true;
  raise exception E'PLACAR 035 (E2E de sistema dos passos de engajamento): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
