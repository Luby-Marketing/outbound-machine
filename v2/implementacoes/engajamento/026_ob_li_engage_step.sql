-- =============================================================================
-- 026_ob_li_engage_step.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 5.0
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- Spec:    tasks/prd-comentarios-linkedin/techspec.md, "Maquina de estados do passo"
-- PRD:     RF-20, RF-21, RF-22, RF-27, RF-32/33, RF-38
-- Decisao: 4 de tasks.md (desistencia depois de 3 dias uteis de problema da conta)
--
-- A MAQUINA DE ESTADOS DO PASSO, chamada pelo ramo de engajamento do ob_tick (027).
-- Fica INERTE ate o patch do 027, e depois dele continua inerte enquanto nenhuma
-- campanha tiver li_engagement_steps ligada: o ramo so chama esta funcao com a chave
-- ligada.
--
-- Tres funcoes, todas blindadas (#117): search_path fixo, EXECUTE so para service_role.
--   ob_li_next_window_open     proxima abertura da janela DA CONTA (#54)
--   ob_li_business_days_after  N dias uteis DA CONTA depois de um instante
--   ob_li_engage_step          a maquina de estados
--
-- ESTE ARQUIVO E O ESTADO FINAL. Migrations:
--   ob_li_engage_step_v1         (2026-09-16) - a primeira versao
--   ob_li_engage_step_v2_review  (2026-09-17) - o arquivo inteiro de novo, com o review da 5.0:
--     M1  visita failed encerra o passo (antes o tick criava outra linha a cada falha);
--     m1  as travas do tick sobre o ledger e sobre o uso do dia sao NOWAIT (antes podiam
--         fechar um ciclo com o escritor da edge e mandar a matricula para error).
--   A guarda (0) so deixa substituir um corpo conhecido de ob_li_engage_step.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: o ob_li_engage_step vivo, se existir, tem de ser a v1 ou esta versao.
-- -----------------------------------------------------------------------------
do $guard$
declare
  v_norm text;
begin
  select md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')))
    into v_norm
    from pg_proc p
   where p.oid = to_regprocedure('public.ob_li_engage_step(public.ob_enrollments, public.ob_steps, public.ob_leads, public.li_outbox, boolean)');
  if v_norm is not null
     and v_norm not in ('ba5df003244f8bb45e2578312edcbcc2', '5f478824080b17868e8d51e508ff7660') then
    raise exception '026: ob_li_engage_step vivo tem um corpo desconhecido (md5 normalizado %); nada foi alterado', v_norm;
  end if;
end
$guard$;

-- -----------------------------------------------------------------------------
-- 1) ob_li_next_window_open - a proxima abertura da janela da conta
-- -----------------------------------------------------------------------------
-- O mesmo calendario do ob_li_in_window: fuso, hora de abertura e dias uteis vem do
-- mercado DA CONTA, com os mesmos defaults (America/New_York, 9h, seg-sex). E para onde
-- o passo adia quando bate o teto (#57: "adia para a abertura da janela seguinte").
--
-- Diferente do adiamento da rotina v1 (009, FASE 7), que soma um dia de calendario: la
-- uma sexta adiava para sabado, e o lead voltava a cada tick do fim de semana so para
-- cair fora da janela. Aqui o fim de semana e pulado quando o mercado e seg-sex.
create or replace function public.ob_li_next_window_open(
  p_account text,
  p_after   timestamptz default now()
) returns timestamptz
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_after  timestamptz := coalesce(p_after, now());
  v_tz     text;
  v_start  int;
  v_monfri boolean;
  v_day    date;
  v_open   timestamptz;
begin
  select coalesce(mc.business_tz, 'America/New_York'),
         coalesce(mc.hour_start, 9),
         coalesce(mc.days_mon_fri, true)
    into v_tz, v_start, v_monfri
    from public.li_senders s
    left join public.li_market_config mc on mc.market = lower(s.market)
   where s.unipile_account_id = p_account;
  if not found then
    raise exception 'ob_li_next_window_open: conta % nao existe', coalesce(p_account, '(null)')
      using errcode = '22023';
  end if;

  v_day := (v_after at time zone v_tz)::date;
  -- 8 dias bastam: o pior caso e sexta depois da abertura -> segunda.
  for i in 0..7 loop
    if not v_monfri or extract(isodow from v_day) <= 5 then
      v_open := (v_day + make_interval(hours => v_start)) at time zone v_tz;
      if v_open > v_after then
        return v_open;
      end if;
    end if;
    v_day := v_day + 1;
  end loop;

  raise exception 'ob_li_next_window_open: nenhuma abertura em 8 dias para a conta %', p_account
    using errcode = 'P0001';
end;
$fn$;

comment on function public.ob_li_next_window_open(text, timestamptz) is
'Proxima abertura da janela DA CONTA estritamente depois de p_after (default now()): hour_start do mercado da conta, no fuso dele, pulando sabado e domingo quando days_mon_fri. Mesmos defaults do ob_li_in_window (America/New_York, 9h, seg-sex). Usada pelo ob_li_engage_step para adiar o passo que bateu o teto (#57). Conta inexistente levanta 22023.';

revoke all on function public.ob_li_next_window_open(text, timestamptz) from public, anon, authenticated;
grant execute on function public.ob_li_next_window_open(text, timestamptz) to service_role;


-- -----------------------------------------------------------------------------
-- 2) ob_li_business_days_after - N dias uteis da conta depois de um instante
-- -----------------------------------------------------------------------------
-- Decisao 4 de tasks.md: "3 dias uteis de problema da conta, contados do primeiro
-- adiamento, e o post vira failed". O prazo e o MESMO horario local, N dias uteis
-- depois: adiado segunda 10h, desiste a partir de quinta 10h; adiado sexta 10h, a
-- partir de quarta 10h. Dois dias uteis e meio nunca desistem.
--
-- "Util" e o dia que o mercado da conta trabalha: com days_mon_fri, seg-sex; sem, todo
-- dia. Feriado nao existe no motor (o ob_li_in_window tambem nao conhece).
create or replace function public.ob_li_business_days_after(
  p_account text,
  p_from    timestamptz,
  p_days    int
) returns timestamptz
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_tz     text;
  v_monfri boolean;
  v_local  timestamp;
  v_day    date;
  v_added  int := 0;
begin
  if p_from is null or p_days is null or p_days < 0 then
    raise exception 'ob_li_business_days_after: instante e dias (>= 0) sao obrigatorios (% / %)',
      coalesce(p_from::text, '(null)'), coalesce(p_days::text, '(null)') using errcode = '22023';
  end if;

  select coalesce(mc.business_tz, 'America/New_York'),
         coalesce(mc.days_mon_fri, true)
    into v_tz, v_monfri
    from public.li_senders s
    left join public.li_market_config mc on mc.market = lower(s.market)
   where s.unipile_account_id = p_account;
  if not found then
    raise exception 'ob_li_business_days_after: conta % nao existe', coalesce(p_account, '(null)')
      using errcode = '22023';
  end if;

  v_local := p_from at time zone v_tz;
  v_day   := v_local::date;
  while v_added < p_days loop
    v_day := v_day + 1;
    if not v_monfri or extract(isodow from v_day) <= 5 then
      v_added := v_added + 1;
    end if;
  end loop;

  return (v_day + v_local::time) at time zone v_tz;
end;
$fn$;

comment on function public.ob_li_business_days_after(text, timestamptz, int) is
'O instante que fica p_days dias uteis DA CONTA depois de p_from, no mesmo horario local (fuso e dias uteis do mercado da conta; com days_mon_fri pula sabado e domingo). Prazo da desistencia da decisao 4 de tasks.md: o ob_li_engage_step marca failed li_engage:conta_indisponivel quando now() alcanca 3 dias uteis depois do primeiro li_engage_deferred da linha.';

revoke all on function public.ob_li_business_days_after(text, timestamptz, int) from public, anon, authenticated;
grant execute on function public.ob_li_business_days_after(text, timestamptz, int) to service_role;


-- -----------------------------------------------------------------------------
-- 3) ob_li_engage_step - a maquina de estados do passo
-- -----------------------------------------------------------------------------
-- Chamada pelo ob_tick DEPOIS do preludio de LinkedIn (conta fixa, sender ativo, janela
-- da conta, URL, supressao e li_outbox; RF-20), so em campanha com a chave ligada.
-- Devolve o contador do tick: advanced | waiting | dispatched | would_send | skipped |
-- skipped_cap, e nada mais. Erro de programacao (passo que nao e de engajamento, preludio
-- que nao rodou) levanta excecao: o tick marca a matricula como error, alto e visivel.
--
-- A ORDEM (techspec, "Maquina de estados do passo"):
--   1. OPT-OUT, pelo dono unico ob_lead_opt_out (#131), nunca pelo motivo unico da
--      ob_eng_lead_suppression (la o bloqueio vence, e bloqueio nao barra passo, RF-32).
--      Pula o passo com li_engage:opt_out. O que ainda nao tocou o provedor e desarmado:
--      ready -> skipped; visita/curtida queued -> discarded; comentario queued -> failed
--      com noop (a vaga do comentario nao pode ser liberada depois da reserva, #129).
--      Linha in_flight ou uncertain nao e tocada: pode ter saido.
--   2. done -> avanca. skipped -> pula com o motivo gravado. VISITA failed -> pula com o
--      motivo gravado (review M1): curtida e comentario tem "proximo post", a visita nao.
--   3. EM VOO. queued/in_flight: ver "QUEM ESTA COM A LINHA" abaixo.
--   4. uncertain -> reconcile (leitura reservada). O comentario NUNCA volta a queued: o
--      escritor unico nao deixa, e esta funcao nunca dispara `comment` para ele.
--   5. comentario sem content.language -> pula com li_engage:sem_idioma, sem prepare
--      (RF-38, segunda camada do #128).
--   6. visita sem linha -> reserva, cria queued, dispara `visit`.
--      curtida/comentario com ready -> reserva, ready -> queued, dispara a acao.
--        Vaga ja ocupada por outra linha (conta, post): descarta o ready e volta a preparar.
--      curtida/comentario sem ready -> reserva LEITURA (ob_li_reserve_read, #61), dispara
--        `prepare` e adia 10 min. Falta de token de leitura adia 2 min, nunca para amanha.
--   7. reserva de acao: cap -> abertura da janela seguinte + jitter de ate 59 min (#57);
--      spacing -> 3 a 8 min. A conta e SEMPRE a da matricula (RF-21): nunca troca.
--   8. DRY-RUN: a mesma classificacao, sem escrita, sem pg_net (#55). As reservas viram
--      projecao somente-leitura com a mesma regra das funcoes de reserva.
--
-- QUEM ESTA COM A LINHA (queued/in_flight). A edge so age depois de reivindicar a linha
-- (queued -> in_flight, #134). Entao:
--   * queued NUNCA tocou o provedor desde a ultima fila. Ou o disparo ainda esta no pg_net
--     (pendente), ou a edge devolveu a linha a fila (conta recusou/indisponivel, leitura
--     transitoria, reconferencia antes do POST). A funcao distingue pelo carimbo
--     payload.despachado_em, que ela grava a cada disparo: reivindicada (claimed_at) depois
--     do ultimo disparo = devolvida pela edge; senao = pendente.
--       - pendente ha menos de 15 min -> espera;
--       - pendente ha mais de 15 min ou devolvida -> dispara de novo (nova reserva), para
--         as TRES acoes. DESVIO CONSCIENTE da spec, que mandava o comentario queued para
--         uncertain: queued prova que nada saiu, e um comentario pausado junto com a
--         campanha queimaria o post a toa. A dupla entrega e barrada pela reivindicacao
--         (a segunda recebe no-op) e, no sequencial, pela pre-conferencia provada (#138).
--   * in_flight PODE ter saido.
--       - ha menos de 15 min -> espera;
--       - mais velha: visita e curtida voltam a fila e sao redisparadas (repetir e inocuo);
--         comentario vira uncertain e so sai por reconcile.
--   * Antes de redisparar, a DESISTENCIA (decisao 4): se a linha tem li_engage_deferred e ja
--     passaram 3 dias uteis da conta desde o primeiro, a linha vira failed
--     li_engage:conta_indisponivel (payload.noop: nao conta no alerta de falha, #93) e o
--     passo e pulado. Sem esse limite uma conta desconectada prende a matricula para sempre.
--   As linhas sao travadas (FOR UPDATE NOWAIT) no modo real: a reivindicacao da edge espera o
--   tick terminar, e o tick nunca devolve a fila uma linha que a edge acabou de reivindicar.
--   NOWAIT (review m1): o laco do tick ja segura a matricula, e o escritor da edge trava a
--   linha (e, no adiamento, o uso do dia) ANTES de inserir o evento, que pede KEY SHARE na
--   matricula. Esperar fecharia o ciclo; linha ocupada = waiting, e o proximo tick decide.
--
-- LIMITE CONHECIDO: o prepare que devolve no-op (leitura indisponivel, barreira
-- indisponivel, conta indisponivel na leitura) nao escreve ledger, entao o passo tenta de
-- novo a cada 10 min sem prazo. O custo e limitado pelo balde de leitura da conta (#61).
create or replace function public.ob_li_engage_step(
  p_enr     public.ob_enrollments,
  p_step    public.ob_steps,
  p_lead    public.ob_leads,
  p_lo      public.li_outbox,
  p_dry_run boolean
) returns text
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $fn$
declare
  c_edge_url        constant text     := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage';
  -- O prepare tem orcamento de 110 s e a pre-conferencia do comentario le ate 5 paginas:
  -- o pg_net segura a conexao ate a edge responder.
  c_http_timeout_ms constant int      := 120000;
  c_stale           constant interval := interval '15 minutes';
  c_poll            constant interval := interval '5 minutes';
  c_after_prepare   constant interval := interval '10 minutes';
  c_after_reconcile constant interval := interval '20 minutes';
  c_read_retry      constant interval := interval '2 minutes';
  c_no_secret       constant interval := interval '15 minutes';
  c_account_retry   constant interval := interval '15 minutes';
  c_give_up_days    constant int      := 3;

  v_now        timestamptz := now();
  v_dry        boolean := coalesce(p_dry_run, true);
  v_action     text;
  v_account    text;
  v_base       jsonb;
  v_row        public.ob_li_engagements%rowtype;
  v_open       public.ob_li_engagements%rowtype;
  v_ready      public.ob_li_engagements%rowtype;
  v_found      boolean;
  v_kind       text;          -- visit_new | ready | row | prepare | reconcile
  v_stale_flight boolean := false;
  v_dispatched_at timestamptz;
  v_returned   boolean;
  v_first_defer timestamptz;
  v_n_defer    int;
  v_verdict    text;
  v_secret     text;
  v_secret_err text;
  v_res        jsonb;
  v_body       jsonb;
  v_next_step  uuid;
  v_patch      jsonb;
  -- projecao somente-leitura das reservas (dry-run)
  v_tz         text;
  v_active     boolean;
  v_cap        int;
  v_ledger     int;
  v_reserved   int;
  v_prev       timestamptz;
  v_gap        interval;
begin
  -- ---------------------------------------------------------------- contrato
  v_action := case p_step.type
                when 'linkedin_visit'        then 'visit'
                when 'linkedin_react_post'   then 'like'
                when 'linkedin_comment_post' then 'comment'
              end;
  if v_action is null then
    raise exception 'ob_li_engage_step: o passo % nao e de engajamento (tipo %)',
      p_step.id, coalesce(p_step.type, '(null)') using errcode = '22023';
  end if;
  if p_enr.id is null or p_lead.id is null
     or p_enr.lead_id is distinct from p_lead.id
     or p_enr.next_step_id is distinct from p_step.id then
    raise exception 'ob_li_engage_step: matricula, passo e lead nao conferem (matricula %, passo %, lead %)',
      p_enr.id, p_step.id, p_lead.id using errcode = '22023';
  end if;
  v_account := p_enr.assigned_linkedin_account;
  if v_account is null then
    raise exception 'ob_li_engage_step: matricula % sem conta LinkedIn - o preludio do ob_tick devia ter pulado o passo',
      p_enr.id using errcode = '22023';
  end if;
  if not v_dry and p_lo.id is null then
    raise exception 'ob_li_engage_step: o preludio nao garantiu o li_outbox da matricula %', p_enr.id
      using errcode = '22023';
  end if;

  v_base := jsonb_build_object(
    'action', v_action, 'campaign_id', p_enr.campaign_id, 'enrollment_id', p_enr.id,
    'step_id', p_step.id, 'lead_id', p_lead.id, 'unipile_account_id', v_account);

  -- As linhas do passo ficam travadas ate o fim do tick (so no modo real): a
  -- reivindicacao da edge espera, e nada que o tick decide aqui fica velho. Linha ja
  -- travada pela edge: waiting, sem esperar (review m1, ver o cabecalho).
  if not v_dry then
    begin
      perform 1 from public.ob_li_engagements e
       where e.enrollment_id = p_enr.id and e.step_id = p_step.id
         for update nowait;
    exception when lock_not_available then
      update public.ob_enrollments set next_run_at = v_now + c_poll where id = p_enr.id;
      return 'waiting';
    end;
  end if;

  -- ====================================================== 1. OPT-OUT PRIMEIRO
  if exists (select 1 from public.ob_lead_opt_out(array[p_lead.id])) then
    if not v_dry then
      for v_row in
        select * from public.ob_li_engagements e
         where e.enrollment_id = p_enr.id and e.step_id = p_step.id
           and e.status in ('ready', 'queued')
         order by e.created_at
      loop
        if v_row.status = 'ready' then
          perform public.ob_li_record_engagement(v_row.id, 'skipped',
            jsonb_build_object('family', 'opt_out', 'reason', 'li_engage:opt_out'));
        elsif v_row.action = 'comment' then
          -- depois da reserva o comentario nao sai da vaga (#129): failed a mantem.
          perform public.ob_li_record_engagement(v_row.id, 'failed',
            jsonb_build_object('reason', 'li_engage:opt_out',
                               'payload', jsonb_build_object('noop', 'opt_out')));
        else
          perform public.ob_li_record_engagement(v_row.id, 'discarded',
            jsonb_build_object('family', 'opt_out', 'reason', 'li_engage:opt_out'));
        end if;
      end loop;

      if not exists (select 1 from public.ob_li_engagements e
                      where e.enrollment_id = p_enr.id and e.step_id = p_step.id
                        and e.status in ('skipped', 'done')) then
        perform public.ob_li_record_engagement(null, 'skipped',
          v_base || jsonb_build_object('family', 'opt_out', 'reason', 'li_engage:opt_out'));
      end if;
      perform public.ob_skip_step(p_enr.id, p_step.id, 'li_engage:opt_out');
    end if;
    return 'skipped';
  end if;

  -- ====================================================== 2. done / skipped
  if exists (select 1 from public.ob_li_engagements e
              where e.enrollment_id = p_enr.id and e.step_id = p_step.id and e.status = 'done') then
    if not v_dry then
      -- o mesmo avanco do convite/mensagem no ob_tick
      v_next_step := public.ob_next_step(p_step.id);
      update public.ob_enrollments set
        current_step_id = p_step.id, next_step_id = v_next_step,
        next_run_at  = case when v_next_step is null then null else now() end,
        status       = case when v_next_step is null then 'completed' else 'active' end,
        completed_at = case when v_next_step is null then now() else completed_at end,
        steps_executed = steps_executed + 1
      where id = p_enr.id;
    end if;
    return 'advanced';
  end if;

  select * into v_row from public.ob_li_engagements e
   where e.enrollment_id = p_enr.id and e.step_id = p_step.id and e.status = 'skipped'
   order by e.created_at desc limit 1;
  if found then
    if not v_dry then
      perform public.ob_skip_step(p_enr.id, p_step.id, v_row.reason);
    end if;
    return 'skipped';
  end if;

  -- Visita failed encerra o passo (review M1). A edge so grava visita failed no segundo 4xx
  -- de type desconhecido na mesma linha. Sem este pulo o tick criaria outra linha de visita,
  -- que levaria o proximo 4xx e travaria as visitas da conta de novo, todo dia; a
  -- desistencia de 3 dias uteis nunca chegaria, porque conta por linha.
  if v_action = 'visit' then
    select * into v_row from public.ob_li_engagements e
     where e.enrollment_id = p_enr.id and e.step_id = p_step.id and e.status = 'failed'
     order by e.updated_at desc limit 1;
    if found then
      if not v_dry then
        perform public.ob_skip_step(p_enr.id, p_step.id, coalesce(v_row.reason, 'li_engage:visita_falhou'));
      end if;
      return 'skipped';
    end if;
  end if;

  -- ====================================================== 3/4. EM VOO e INCERTO
  select * into v_open from public.ob_li_engagements e
   where e.enrollment_id = p_enr.id and e.step_id = p_step.id
     and e.status in ('queued', 'in_flight', 'uncertain')
   order by case e.status when 'in_flight' then 0 when 'uncertain' then 1 else 2 end,
            e.updated_at desc
   limit 1;
  v_found := found;

  if v_found and v_open.status = 'in_flight' then
    if coalesce(v_open.claimed_at, v_open.updated_at) > v_now - c_stale then
      if not v_dry then
        update public.ob_enrollments set next_run_at = v_now + c_poll where id = p_enr.id;
      end if;
      return 'waiting';
    end if;
    if v_action = 'comment' then
      -- ninguem sabe se o POST saiu: a vaga segue queimada e so o reconcile decide.
      if not v_dry then
        perform public.ob_li_record_engagement(v_open.id, 'uncertain',
          jsonb_build_object('reason', 'li_engage:em_voo_sem_resposta'));
      end if;
      v_open.status := 'uncertain';
    else
      v_stale_flight := true;   -- visita/curtida: redispara abaixo
    end if;
  end if;

  if v_found and v_open.status = 'uncertain' then
    v_kind := 'reconcile';
  elsif v_found then
    -- queued, ou in_flight velho de visita/curtida
    if v_open.status = 'queued' and not v_stale_flight then
      v_dispatched_at := case when (v_open.payload->>'despachado_em') ~ '^\d{4}-\d{2}-\d{2}T'
                              then (v_open.payload->>'despachado_em')::timestamptz end;
      v_returned := v_open.claimed_at is not null
                    and (v_dispatched_at is null or v_open.claimed_at >= v_dispatched_at);
      if not v_returned and coalesce(v_dispatched_at, v_open.updated_at) > v_now - c_stale then
        if not v_dry then
          update public.ob_enrollments set next_run_at = v_now + c_poll where id = p_enr.id;
        end if;
        return 'waiting';
      end if;
    end if;

    -- DESISTENCIA (decisao 4): 3 dias uteis da conta desde o primeiro adiamento da linha.
    select min(a.created_at), count(*) into v_first_defer, v_n_defer
      from public.ob_activities a
     where a.enrollment_id = p_enr.id
       and a.event_type = 'li_engage_deferred'
       and a.payload->>'engagement_id' = v_open.id::text;
    if v_first_defer is not null
       and v_now >= public.ob_li_business_days_after(v_account, v_first_defer, c_give_up_days) then
      if not v_dry then
        perform public.ob_li_record_engagement(v_open.id, 'failed',
          jsonb_build_object('reason', 'li_engage:conta_indisponivel',
            'payload', jsonb_build_object('noop', 'conta_indisponivel',
                                          'primeiro_adiamento', v_first_defer,
                                          'adiamentos', v_n_defer)));
        perform public.ob_skip_step(p_enr.id, p_step.id, 'li_engage:conta_indisponivel');
      end if;
      return 'skipped';
    end if;
    v_kind := 'row';
  end if;

  -- ====================================================== 5. comentario sem idioma
  if v_kind is null and v_action = 'comment'
     and nullif(btrim(coalesce(p_step.content->>'language', '')), '') is null then
    if not v_dry then
      select * into v_ready from public.ob_li_engagements e
       where e.enrollment_id = p_enr.id and e.step_id = p_step.id and e.status = 'ready';
      if found then
        perform public.ob_li_record_engagement(v_ready.id, 'skipped',
          jsonb_build_object('family', 'validacao', 'reason', 'li_engage:sem_idioma'));
      else
        perform public.ob_li_record_engagement(null, 'skipped',
          v_base || jsonb_build_object('family', 'validacao', 'reason', 'li_engage:sem_idioma'));
      end if;
      perform public.ob_skip_step(p_enr.id, p_step.id, 'li_engage:sem_idioma');
    end if;
    return 'skipped';
  end if;

  -- ====================================================== 6. o que disparar
  if v_kind is null then
    if v_action = 'visit' then
      v_kind := 'visit_new';
    else
      select * into v_ready from public.ob_li_engagements e
       where e.enrollment_id = p_enr.id and e.step_id = p_step.id and e.status = 'ready';
      v_kind := case when found then 'ready' else 'prepare' end;
    end if;
  end if;

  -- Vaga ja ocupada por OUTRA linha (outro passo ou outra campanha na mesma conta): o
  -- ready nunca vai sair. Descarta antes de gastar cota e volta a preparar.
  if v_kind = 'ready' and exists (
       select 1 from public.ob_li_engagements x
        where x.id <> v_ready.id
          and x.unipile_account_id = v_ready.unipile_account_id
          and x.post_id = v_ready.post_id
          and x.action = v_ready.action
          and x.status = any (case when v_ready.action = 'comment'
                                   then array['queued','in_flight','done','uncertain','failed']
                                   else array['queued','in_flight','done'] end)) then
    if not v_dry then
      perform public.ob_li_record_engagement(v_ready.id, 'discarded',
        jsonb_build_object('family', 'contexto_post', 'reason', 'li_engage:vaga_ocupada'));
    end if;
    v_kind := 'prepare';
  end if;

  -- O segredo antes de qualquer reserva: sem ele nada sai, e a cota nao se gasta.
  -- Ausente e falha de leitura sao coisas diferentes, e o log diz qual foi.
  if not v_dry then
    begin
      select s.decrypted_secret into v_secret
        from vault.decrypted_secrets s where s.name = 'LI_PUSH_SECRET' limit 1;
      if coalesce(v_secret, '') = '' then
        v_secret_err := 'secret_ausente';
      end if;
    exception when others then
      v_secret := null;
      v_secret_err := 'secret_lookup_failed:' || sqlstate;
    end;
    if v_secret_err is not null then
      raise warning 'ob_li_engage_step: % (matricula %, acao %); passo adiado 15 min',
        v_secret_err, p_enr.id, v_action;
      update public.ob_enrollments set next_run_at = v_now + c_no_secret where id = p_enr.id;
      return 'waiting';
    end if;
  end if;

  -- ====================================================== 7. reservas
  if v_kind in ('prepare', 'reconcile') then
    if v_dry then
      -- a mesma regra do ob_li_reserve_read, sem escrever
      select case
               when not s.active then 'inactive'
               when least(coalesce(s.read_tokens_max, 20),
                          coalesce(s.read_tokens, 0)
                          + extract(epoch from (now() - coalesce(s.read_tokens_refilled_at, now())))
                            * coalesce(s.read_refill_per_hour, 60) / 3600.0) >= 1 then 'ok'
               else 'interval'
             end
        into v_verdict
        from public.li_senders s where s.unipile_account_id = v_account;
      v_verdict := coalesce(v_verdict, 'not_found');
    else
      v_verdict := public.ob_li_reserve_read(v_account);
    end if;

    if v_verdict = 'interval' then
      -- #61: falta de token de leitura se resolve em minutos; nunca adia para amanha.
      if not v_dry then
        update public.ob_enrollments set next_run_at = v_now + c_read_retry where id = p_enr.id;
      end if;
      return 'waiting';
    elsif v_verdict <> 'ok' then
      if not v_dry then
        update public.ob_enrollments set next_run_at = v_now + c_account_retry where id = p_enr.id;
      end if;
      return 'waiting';
    end if;
  else
    if v_dry then
      -- a mesma regra do ob_li_reserve_engagement (019), sem escrever
      v_gap := case v_action when 'visit' then interval '3 minutes'
                             when 'like'  then interval '5 minutes'
                             else              interval '15 minutes' end;
      select coalesce(mc.business_tz, 'America/New_York'), s.active,
             case v_action when 'visit' then s.daily_visit_cap
                           when 'like'  then s.daily_step_like_cap
                           else              s.daily_comment_cap end
        into v_tz, v_active, v_cap
        from public.li_senders s
        left join public.li_market_config mc on mc.market = lower(s.market)
       where s.unipile_account_id = v_account;
      if not found then
        v_verdict := 'not_found';
      elsif not coalesce(v_active, false) then
        v_verdict := 'inactive';
      else
        select count(*)::int into v_ledger
          from public.ob_li_engagements e
         where e.unipile_account_id = v_account and e.action = v_action
           and e.status in ('queued','in_flight','done','uncertain','failed')
           and (coalesce(e.done_at, e.claimed_at, e.created_at) at time zone v_tz)::date
               = (v_now at time zone v_tz)::date;
        select u.reserved_count into v_reserved
          from public.li_sender_engagement_usage u
         where u.unipile_account_id = v_account and u.action = v_action
           and u.usage_date = (v_now at time zone v_tz)::date;
        select max(u.last_reserved_at) into v_prev
          from public.li_sender_engagement_usage u
         where u.unipile_account_id = v_account and u.action = v_action;
        v_verdict := case
                       when greatest(v_ledger, coalesce(v_reserved, 0)) >= v_cap then 'cap'
                       when v_prev is not null and v_prev > v_now - v_gap then 'spacing'
                       else 'ok'
                     end;
      end if;
    else
      -- NOWAIT tambem aqui (review m1): no adiamento, o escritor da edge segura o uso do dia
      -- antes de inserir o evento. Cobre as linhas que ja existem; a primeira do dia nasce no
      -- insert da reserva, e essa corrida rara continua possivel.
      begin
        perform 1 from public.li_sender_engagement_usage u
         where u.unipile_account_id = v_account and u.action = v_action
           and u.usage_date >= (v_now at time zone 'UTC')::date - 1
           for update nowait;
      exception when lock_not_available then
        update public.ob_enrollments set next_run_at = v_now + c_poll where id = p_enr.id;
        return 'waiting';
      end;
      v_verdict := public.ob_li_reserve_engagement(v_account, v_action);
    end if;

    if v_verdict = 'cap' then
      -- #57: para a abertura da janela seguinte DA CONTA, espalhado em ate 59 min.
      if not v_dry then
        update public.ob_enrollments
           set next_run_at = public.ob_li_next_window_open(v_account, v_now)
                             + make_interval(mins => (random() * 59)::int)
         where id = p_enr.id;
      end if;
      return 'skipped_cap';
    elsif v_verdict = 'spacing' then
      if not v_dry then
        update public.ob_enrollments
           set next_run_at = v_now + make_interval(secs => 180 + floor(random() * 301)::int)
         where id = p_enr.id;
      end if;
      return 'waiting';
    elsif v_verdict <> 'ok' then
      -- inactive/not_found: corrida com o preludio (a conta caiu entre um e outro)
      if not v_dry then
        update public.ob_enrollments set next_run_at = v_now + c_account_retry where id = p_enr.id;
      end if;
      return 'waiting';
    end if;
  end if;

  if v_dry then
    return 'would_send';
  end if;

  -- ====================================================== 8. o disparo
  if v_kind = 'visit_new' then
    begin
      v_res := public.ob_li_record_engagement(null, 'queued',
        v_base || jsonb_build_object('payload', jsonb_build_object('despachado_em', v_now)));
    exception when unique_violation then
      -- a vaga (matricula, passo) da visita ja foi ocupada: espera o proximo tick decidir
      update public.ob_enrollments set next_run_at = v_now + c_poll where id = p_enr.id;
      return 'waiting';
    end;
    v_body := jsonb_build_object('action', 'visit', 'engagement_id', v_res->>'engagement_id');

  elsif v_kind = 'ready' then
    begin
      v_res := public.ob_li_record_engagement(v_ready.id, 'queued',
        jsonb_build_object('payload',
          (coalesce(v_ready.payload, '{}'::jsonb) - 'despachado_em')
          || jsonb_build_object('despachado_em', v_now)));
    exception when unique_violation then
      -- corrida com outra linha na mesma vaga (conta, post): a cota ja foi gasta, de
      -- proposito (#67). Descarta o post; o proximo tick prepara outro.
      perform public.ob_li_record_engagement(v_ready.id, 'discarded',
        jsonb_build_object('family', 'contexto_post', 'reason', 'li_engage:vaga_ocupada'));
      update public.ob_enrollments set next_run_at = v_now + c_read_retry where id = p_enr.id;
      return 'waiting';
    end;
    v_body := jsonb_build_object('action', v_action, 'engagement_id', v_ready.id);

  elsif v_kind = 'row' then
    v_patch := jsonb_build_object('payload',
      (coalesce(v_open.payload, '{}'::jsonb) - 'despachado_em')
      || jsonb_build_object('despachado_em', v_now));
    if v_stale_flight then
      v_patch := v_patch || jsonb_build_object('reason', 'li_engage:em_voo_sem_resposta');
    end if;
    perform public.ob_li_record_engagement(v_open.id, 'requeue', v_patch);
    v_body := jsonb_build_object('action', v_action, 'engagement_id', v_open.id);

  elsif v_kind = 'prepare' then
    v_body := jsonb_build_object('action', 'prepare', 'enrollment_id', p_enr.id, 'step_id', p_step.id);

  else  -- reconcile
    v_body := jsonb_build_object('action', 'reconcile', 'engagement_id', v_open.id);
  end if;

  perform net.http_post(
    url                  := c_edge_url,
    body                 := v_body,
    params               := '{}'::jsonb,
    headers              := jsonb_build_object('Content-Type', 'application/json', 'x-li-secret', v_secret),
    timeout_milliseconds := c_http_timeout_ms);

  update public.ob_enrollments
     set current_step_id = p_step.id,
         next_run_at = v_now + case v_kind when 'prepare'   then c_after_prepare
                                           when 'reconcile' then c_after_reconcile
                                           else c_poll end
   where id = p_enr.id;
  return 'dispatched';
end;
$fn$;

comment on function public.ob_li_engage_step(public.ob_enrollments, public.ob_steps, public.ob_leads, public.li_outbox, boolean) is
'Maquina de estados dos passos linkedin_visit/linkedin_react_post/linkedin_comment_post (tarefa 5.0), chamada pelo ramo de engajamento do ob_tick depois do preludio de LinkedIn e so com ob_campaigns.li_engagement_steps ligada. Devolve advanced|waiting|dispatched|would_send|skipped|skipped_cap. Ordem: opt-out pelo dono unico ob_lead_opt_out (li_engage:opt_out) -> done avanca / skipped pula / visita failed pula -> in_flight ha mais de 15 min: visita e curtida redisparam, comentario vira uncertain -> uncertain dispara reconcile -> queued pendente espera 15 min, devolvida pela edge redispara (desiste com failed li_engage:conta_indisponivel depois de 3 dias uteis da conta desde o primeiro li_engage_deferred) -> comentario sem content.language pula com li_engage:sem_idioma -> visita reserva e dispara; curtida/comentario com ready reservam e disparam (vaga ocupada descarta e volta a preparar), sem ready reservam LEITURA e disparam prepare. Reserva de acao: cap adia para a abertura da janela seguinte da conta + ate 59 min, spacing adia 3 a 8 min, a conta nunca troca. Grava payload.despachado_em em todo disparo. Travas do modo real em NOWAIT (linha ocupada = waiting). Dry-run: mesma classificacao, sem escrita e sem pg_net.';

revoke all on function public.ob_li_engage_step(public.ob_enrollments, public.ob_steps, public.ob_leads, public.li_outbox, boolean)
  from public, anon, authenticated;
grant execute on function public.ob_li_engage_step(public.ob_enrollments, public.ob_steps, public.ob_leads, public.li_outbox, boolean)
  to service_role;

-- -----------------------------------------------------------------------------
-- 4) Prova, depois dos grants (molde do #132): atributos e grants das tres funcoes.
-- -----------------------------------------------------------------------------
do $proof$
declare
  v_fn  text;
  v_bad text;
begin
  foreach v_fn in array array[
    'public.ob_li_next_window_open(text, timestamptz)',
    'public.ob_li_business_days_after(text, timestamptz, integer)',
    'public.ob_li_engage_step(public.ob_enrollments, public.ob_steps, public.ob_leads, public.li_outbox, boolean)'] loop
    select case
             when p.oid is null then 'nao existe'
             when not p.prosecdef then 'nao e security definer'
             when p.proconfig is distinct from array['search_path=public, pg_temp'] then
               'search_path ' || coalesce(array_to_string(p.proconfig, ','), '(nulo)')
             when has_function_privilege('anon', p.oid, 'execute') then 'anon executa'
             when has_function_privilege('authenticated', p.oid, 'execute') then 'authenticated executa'
             when not has_function_privilege('service_role', p.oid, 'execute') then 'service_role nao executa'
           end
      into v_bad
      from (select to_regprocedure(v_fn) as oid) r
      left join pg_proc p on p.oid = r.oid;
    if v_bad is not null then
      raise exception '026: prova falhou em %: %', v_fn, v_bad;
    end if;
  end loop;
  select md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')))
    into v_bad
    from pg_proc p
   where p.oid = to_regprocedure('public.ob_li_engage_step(public.ob_enrollments, public.ob_steps, public.ob_leads, public.li_outbox, boolean)');
  if v_bad is distinct from '5f478824080b17868e8d51e508ff7660' then
    raise exception '026: prova falhou: o corpo de ob_li_engage_step aplicado nao e o deste arquivo (md5 normalizado %)', v_bad;
  end if;
end
$proof$;
