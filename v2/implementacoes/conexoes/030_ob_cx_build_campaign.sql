-- =============================================================================
-- 030_ob_cx_build_campaign.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 7.0 (prd-campanha-conexoes), subtarefas 7.3 e 7.4
--
-- A ETAPA QUE ENTREGA A RODADA AO MOTOR. E a unica que pode mandar mensagem - por isso a campanha nasce PAUSED e a
-- ativacao fica na 9.0. Nada aqui altera funcao, tabela ou gatilho do motor: so INSERE em ob_campaigns,
-- ob_campaign_senders, ob_sequences, ob_steps, prompts, prompt_configs, ob_leads, ob_suppression e
-- ob_campaign_registry, e chama ob_load_campaign e ob_copy_fixa_status COMO ESTAO.
--
--   ob_cx_copy_template_ok(template, chave) - a trava do C1: o corpo do toque tem de ser exatamente {chave}, com a
--       chave so em [A-Za-z0-9_] (o \w do JavaScript, que e o que o gen-li-copy usa em /\{(\w+)\}/g). Com hifen o
--       token sai LITERAL para o prospect e ob_copy_fixa_status ve tokens=[] e bloqueia=0 (CX-06).
--   ob_cx_build_campaign_exec(...)  - INTERNA (ninguem alem do dono executa). Faz tudo e GRAVA.
--   ob_cx_build_campaign(p_round_id, p_cadencia, p_nome, p_actor, p_dry_run DEFAULT true) - a RPC.
--       dry_run = true: roda o exec INTEIRO dentro de um bloco que termina desfeito (subtransacao) e devolve o que
--       teria acontecido - inclusive a carga e os tres numeros da copy fixa contra as matriculas que teriam
--       existido. Zero escrita (provado por md5 na suite 030). O unico passo pulado na simulacao e o evento da
--       trilha (ob_cx_events usa sequencia, e numero de sequencia nao volta com o rollback).
--       dry_run = false: grava, numa transacao so; qualquer conferencia que falhe aborta TUDO.
--
-- O QUE A CAMPANHA E (contratos CX-61..CX-67 do README):
--   * status 'paused', stop_on_reply, janela = a do MERCADO da conta (li_market_config) - para LinkedIn a janela
--     que vale no ob_tick e ob_li_in_window (mercado); a da campanha (ob_in_window) so e lida no ramo de e-mail, mas
--     o fuso/hora/dias da campanha governam o passo `wait` (ob_next_sending_day). Gravar a do mercado faz o wait
--     retomar as 9h de Sao Paulo, e nao de Nova York (o default da coluna).
--   * UM ob_campaign_senders, a conta da rodada (RF-02; o loader faz round-robin entre os que achar).
--   * sequencia plana: linkedin_message (t1) [ wait {days} linkedin_message (t2) ... ] end. O intervalo e SO o passo
--     `wait`: no ramo de mensagem do ob_tick, `content.days` NAO e conferido quando a pessoa e 1o grau
--     (`IF NOT COALESCE(v_due, TRUE) AND NOT v_is_first`) - e toda pessoa desta feature e 1o grau. content.days = 0.
--   * cada toque com as TRES linhas (C2): prompts(id = <prefix>_t<n>), prompt_configs(mode template, corpo
--     '{<prefix>_t<n>}', msg_char_limit explicito = ceil(maior texto x 1,1)) e ob_steps.content.prompt_id - mais
--     content.language = o idioma da rodada.
--   * lead PROPRIO por pessoa, people_id NULO (o gerador so le variables quando person_id e nulo), com
--     variables = {_src: batch_label, <prefix>_t<n>: texto aprovado byte a byte}. O md5 de cada texto gravado e
--     conferido contra copy_md5 (CX-59) antes de carregar.
--   * SUPRESSAO HERDADA (C3): a pessoa e casada com os leads que ja existem no pool pela mesma chave da triagem
--     (ob_cx_linkedin_ident, CX-45). Se o dono do opt-out (ob_lead_opt_out, as 4 fontes) acusa algum deles, ou se a
--     URL ja esta em ob_suppression(linkedin_url), o lead novo nasce do_not_contact (unsubscribed copiado) e a URL
--     entra em ob_suppression(type='linkedin_url') - a trava por valor que o ob_tick aplica no LinkedIn. O loader
--     pula esse lead (2a camada) e o item sai 'suprimido'/'opt_out' {fonte: carga}. hard_bounced NAO e herdado: e
--     fato de e-mail, e o ob_tick para a matricula inteira com ele (decisao 4.1-e: bounce nao corta - CX-43).
--   * CX-26: as rodadas da mesma oferta (nao abortadas) sao TRAVADAS em ordem de id; item ja 'carregado' por outra
--     delas sai 'suprimido'/'ja_abordado_nesta_oferta' {fonte: carga} e nao vira lead.
--   * carga pelo par ob_load_campaign(..., true) -> (..., false): os dois tem de dar enrolled = esperado, skipped =
--     suprimidos herdados, errors = 0, duplicada = 0 (o loader engole erro por lead em WARNING - errors > 0 aborta).
--   * depois de carregar, ob_copy_fixa_status tem de dar: passos_template = toques, cada passo copy_fixa com o token
--     da propria chave, leads conferidos = matriculados, bloqueia = 0, nenhum token sem valor - senao ABORTA TUDO.
--     A fixture sem prompt_id, com hifen, com limite baixo ou com people_id e recusada AQUI, nao descoberta depois.
--   * ob_campaign_registry (sql-receitas §8), a rodada em 'campanha_pausada' com campaign_id, evento sem texto.
--   * invariantes que a conferencia da copy fixa nao enxerga, conferidas logo depois de montar a sequencia:
--     remetente_unico (exatamente um, a conta da rodada) e idioma_ou_cadencia_invalidos (todo toque de mensagem
--     com content.language = idioma da rodada e content.days = 0; so mensagem/wait/end). O prompt_id fica de
--     proposito com a conferencia da copy fixa - e o caso C2 que ela tem de pegar, e a suite 030 prova (mutante).
--
-- Aplicada como ob_cx_build_campaign_v1 (sem as duas invariantes e sem limpar os ids da simulacao) e de novo como
-- ob_cx_build_campaign_v1b_invariantes (este arquivo inteiro; o md5 de schema_migrations e o do disco).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) a trava do token (C1)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_copy_template_ok(p_template text, p_chave text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  -- [A-Za-z0-9_] e o \w do JavaScript (o do Postgres aceita letra acentuada, o do gerador nao)
  select case
           when p_template is null or p_chave is null then 'token_invalido'
           when p_template !~ '^\{[A-Za-z0-9_]+\}$' then 'token_invalido'
           when substring(p_template from '^\{([A-Za-z0-9_]+)\}$') <> p_chave then 'token_nao_casa_com_a_chave'
         end;
$$;

comment on function public.ob_cx_copy_template_ok(text, text) is
  'NULL se o corpo do toque e exatamente {chave} com a chave em [A-Za-z0-9_] (o \w do gen-li-copy); senao o motivo. Trava do C1 (CX-06).';

-- -----------------------------------------------------------------------------
-- 2) o executor (interno): faz e grava. Chamado pela RPC, direto ou dentro da simulacao desfeita.
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_build_campaign_exec(
  p_round_id uuid, p_cadencia jsonb, p_nome text, p_actor text, p_simulacao boolean)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round     public.ob_cx_rounds%rowtype;
  v_snd       public.li_senders%rowtype;
  v_mc        public.li_market_config%rowtype;
  v_nome      text := btrim(coalesce(p_nome, ''));
  v_actor     text := btrim(coalesce(p_actor, ''));
  v_prefix    text;
  v_toques    int;
  v_int       int[];
  v_lim_over  int;
  v_k         text;
  v_n         int;
  v_i         int;
  v_chave     text;
  v_tpl       text;
  v_motivo    text;
  v_maior     int[];
  v_limite    int[];
  v_itens     int;
  v_ruins     int;
  v_cid       uuid;
  v_seq       uuid;
  v_ord       int;
  v_steps     jsonb := '[]';
  v_plano     jsonb;
  v_p         jsonb;
  v_lead      uuid;
  v_vars      jsonb;
  v_leads     uuid[] := '{}';
  v_n_supr    int := 0;
  v_n_conf    int := 0;
  v_esperado  int;
  v_dry       jsonb;
  v_real      jsonb;
  v_cf        jsonb;
  v_passo     jsonb;
  v_falhas    text[] := '{}';
  v_url       text;
begin
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem constroi a campanha' using errcode = '22023';
  end if;

  select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;

  -- idempotencia: rodada ja construida devolve o que existe, sem escrever
  if v_round.campaign_id is not null then
    return jsonb_build_object('acao', 'ja_construida', 'round_id', p_round_id, 'campaign_id', v_round.campaign_id,
                              'nome', (select name from public.ob_campaigns where id = v_round.campaign_id),
                              'resumo', public.ob_cx_status(p_round_id));
  end if;
  if v_round.phase <> 'revisao2' then
    raise exception 'fase_invalida: a campanha so e construida depois da revisao 2 aprovada (rodada em %)', v_round.phase
      using errcode = '22023';
  end if;

  -- nome
  if v_nome = '' then
    raise exception 'nome_obrigatorio: diga o nome da campanha' using errcode = '22023';
  end if;
  if char_length(v_nome) > 120 then
    raise exception 'nome_longo: o nome da campanha vai ate 120 caracteres (veio %)', char_length(v_nome) using errcode = '22023';
  end if;
  if exists (select 1 from public.ob_campaigns where lower(btrim(name)) = lower(v_nome)) then
    raise exception 'nome_em_uso: ja existe campanha chamada "%"', v_nome using errcode = '22023';
  end if;

  -- cadencia: {toques, intervalo_dias_uteis | intervalos[], msg_char_limit?}
  if p_cadencia is null or jsonb_typeof(p_cadencia) <> 'object' then
    raise exception 'cadencia_invalida: mande {"toques": N, "intervalo_dias_uteis": D}' using errcode = '22023';
  end if;
  select string_agg(k, ', ') into v_k from jsonb_object_keys(p_cadencia) k
   where k not in ('toques', 'intervalo_dias_uteis', 'intervalos', 'msg_char_limit');
  if v_k is not null then
    raise exception 'cadencia_invalida: chave desconhecida (%)', v_k using errcode = '22023';
  end if;
  v_toques := case when jsonb_typeof(p_cadencia->'toques') = 'number' and (p_cadencia->>'toques') ~ '^\d{1,2}$'
                   then (p_cadencia->>'toques')::int end;
  if v_toques is null or v_toques <> coalesce(v_round.copy_toques, -1) then
    raise exception 'cadencia_invalida: a copy desta rodada foi escrita e aprovada para % mensagem(ns) - toques tem de ser esse numero (veio %)',
      v_round.copy_toques, coalesce(p_cadencia->>'toques', 'nada') using errcode = '22023';
  end if;
  if v_toques > 1 then
    if p_cadencia ? 'intervalos' and p_cadencia ? 'intervalo_dias_uteis' then
      raise exception 'cadencia_invalida: mande intervalo_dias_uteis OU intervalos, nao os dois' using errcode = '22023';
    elsif jsonb_typeof(p_cadencia->'intervalos') = 'array' then
      select array_agg(case when jsonb_typeof(e) = 'number' and e::text ~ '^\d{1,2}$' then e::text::int end order by o)
        into v_int from jsonb_array_elements(p_cadencia->'intervalos') with ordinality t(e, o);
    elsif jsonb_typeof(p_cadencia->'intervalo_dias_uteis') = 'number' and (p_cadencia->>'intervalo_dias_uteis') ~ '^\d{1,2}$' then
      v_int := array_fill((p_cadencia->>'intervalo_dias_uteis')::int, array[v_toques - 1]);
    end if;
    if v_int is null or coalesce(array_length(v_int, 1), 0) <> v_toques - 1
       or exists (select 1 from unnest(v_int) d where d is null or d not between 1 and 30) then
      raise exception 'cadencia_invalida: com % mensagens sao % intervalo(s), cada um de 1 a 30 dias uteis', v_toques, v_toques - 1
        using errcode = '22023';
    end if;
  elsif p_cadencia ? 'intervalos' or p_cadencia ? 'intervalo_dias_uteis' then
    raise exception 'cadencia_invalida: com uma mensagem so nao ha intervalo' using errcode = '22023';
  end if;
  if p_cadencia ? 'msg_char_limit' then
    v_lim_over := case when jsonb_typeof(p_cadencia->'msg_char_limit') = 'number' and (p_cadencia->>'msg_char_limit') ~ '^\d{1,4}$'
                       then (p_cadencia->>'msg_char_limit')::int end;
    if v_lim_over is null or v_lim_over not between 100 and 8000 then
      raise exception 'cadencia_invalida: msg_char_limit vai de 100 a 8000' using errcode = '22023';
    end if;
  end if;

  -- conta e janela
  select * into v_snd from public.li_senders where unipile_account_id = v_round.unipile_account_id;
  if not found or not v_snd.active then
    raise exception 'conta_inativa: a conta % da rodada nao esta ativa no motor', v_round.unipile_account_id using errcode = '22023';
  end if;
  select * into v_mc from public.li_market_config where market = lower(v_snd.market);
  if not found or not v_mc.active then
    raise exception 'janela_indefinida: o mercado "%" da conta nao tem janela ativa em li_market_config', v_snd.market
      using errcode = '22023';
  end if;

  -- o que vai: copy_pronto com md5 de aprovacao, forma t1..tN e a regra de formato de novo (CX-57)
  select count(*),
         count(*) filter (where copy_md5 is null or not public.ob_cx_copy_forma_ok(copy)
                            or (select count(*) from jsonb_object_keys(copy)) <> v_toques
                            or exists (select 1 from generate_series(1, v_toques) g
                                        where public.ob_cx_copy_formato(copy->>('t' || g), v_round.copy_char_limit) is not null))
    into v_itens, v_ruins
    from public.ob_cx_round_items where round_id = p_round_id and status = 'copy_pronto';
  if v_itens = 0 then
    raise exception 'ninguem_para_carregar: a rodada nao tem ninguem com mensagem aprovada' using errcode = '22023';
  end if;
  if v_ruins > 0 then
    raise exception 'texto_fora_da_regra: % pessoa(s) com mensagem sem aprovacao, com toque faltando ou fora da regra de formato', v_ruins
      using errcode = '22023';
  end if;

  -- a chave, o token, o limite (C1 + corte silencioso)
  v_prefix := v_round.copy_slug_prefix;
  v_maior := '{}'; v_limite := '{}';
  for v_n in 1..v_toques loop
    v_chave := v_prefix || '_t' || v_n;
    v_tpl := '{' || v_chave || '}';
    v_motivo := public.ob_cx_copy_template_ok(v_tpl, v_chave);
    if v_motivo is not null then
      raise exception '%: o corpo do toque % seria "%" - o gerador so substitui {[A-Za-z0-9_]+} e mandaria o token literal',
        v_motivo, v_n, v_tpl using errcode = '22023';
    end if;
    if exists (select 1 from public.prompts where id = v_chave) or exists (select 1 from public.prompt_configs where prompt_id = v_chave) then
      raise exception 'slug_em_uso: ja existe prompt "%" - a chave da rodada nao pode ser reaproveitada', v_chave using errcode = '22023';
    end if;
    -- tamanho como o gerador conta (String.length = unidades UTF-16: astral conta 2)
    select max(char_length(it.copy->>('t' || v_n))
               + (select count(*) from regexp_matches(it.copy->>('t' || v_n), '[\U00010000-\U0010FFFF]', 'g'))::int)
      into v_i from public.ob_cx_round_items it where it.round_id = p_round_id and it.status = 'copy_pronto';
    v_maior := v_maior || v_i;
    v_limite := v_limite || coalesce(v_lim_over, ceil(v_i * 1.1)::int);
    if v_limite[v_n] < v_i then
      raise exception 'limite_abaixo_do_texto: o toque % tem mensagem de % caracteres e o limite pedido e % - o gerador cortaria em silencio',
        v_n, v_i, v_limite[v_n] using errcode = '22023';
    end if;
  end loop;

  -- CX-26: trava as rodadas da mesma oferta (ordem de id = sem deadlock) antes de olhar quem ja foi carregado
  perform 1 from public.ob_cx_rounds
   where offer_id = v_round.offer_id and phase <> 'abortada' and id <> p_round_id
   order by id for update;

  -- o plano por pessoa: dados do lead, conflito com outra rodada, supressao herdada
  with itens as (
    select it.id, it.public_identifier, it.copy, it.copy_aprovado_em
      from public.ob_cx_round_items it
     where it.round_id = p_round_id and it.status = 'copy_pronto'
  ),
  -- a chave de cada lead do pool e calculada UMA vez (materialized): juntar pela funcao direto deixaria o
  -- planejador escolher laco aninhado, 811 itens x 12,8 mil leads chamadas
  pool as materialized (
    select l.id as lead_id, l.unsubscribed, public.ob_cx_linkedin_ident(l.linkedin_url) as pid
      from public.ob_leads l
     where l.linkedin_url ilike '%linkedin.com/in/%'
  ),
  antigos as (
    select i.id as item_id, p.lead_id, p.unsubscribed
      from itens i join pool p on p.pid = i.public_identifier
  ),
  parou as (
    select o.lead_id from public.ob_lead_opt_out(array(select lead_id from antigos)) o(lead_id)
  ),
  -- a supressao por valor ja gravada para a pessoa, em qualquer forma de URL (a mesma chave da triagem, CX-43/45)
  supr_url as materialized (
    select distinct public.ob_cx_linkedin_ident(s.value) as pid
      from public.ob_suppression s where s.type = 'linkedin_url'
  ),
  conflito as (
    select distinct on (i.id) i.id as item_id, o.round_id
      from itens i
      join public.ob_cx_round_items o on o.public_identifier = i.public_identifier and o.round_id <> p_round_id
                                     and o.status = 'carregado'
      join public.ob_cx_rounds r on r.id = o.round_id and r.offer_id = v_round.offer_id and r.phase <> 'abortada'
     order by i.id, o.round_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'item_id', i.id, 'pid', i.public_identifier, 'copy', i.copy, 'aprovado_em', i.copy_aprovado_em,
           'first_name', n.first_name, 'last_name', n.last_name,
           'url', coalesce(n.public_profile_url, 'https://www.linkedin.com/in/' || i.public_identifier || '/'),
           'company', p.company_name, 'title', p.title,
           'conflito', c.round_id,
           'opt_out_lead', exists (select 1 from antigos a join parou pa on pa.lead_id = a.lead_id where a.item_id = i.id)
                           or exists (select 1 from supr_url s where s.pid = i.public_identifier),
           'unsub', coalesce((select bool_or(a.unsubscribed) from antigos a where a.item_id = i.id), false),
           'leads_antigos', (select count(*) from antigos a where a.item_id = i.id))
         order by i.public_identifier), '[]')
    into v_plano
    from itens i
    left join public.ob_cx_network n on n.unipile_account_id = v_round.unipile_account_id and n.public_identifier = i.public_identifier
    left join public.ob_cx_profiles p on p.public_identifier = i.public_identifier
    left join conflito c on c.item_id = i.id;

  if exists (select 1 from jsonb_array_elements(v_plano) e
              where public.ob_cx_linkedin_ident(e->>'url') is distinct from e->>'pid') then
    raise exception 'url_divergente: a URL de perfil de alguma pessoa nao casa com a chave dela - a supressao por valor nao pegaria'
      using errcode = '22023';
  end if;

  -- campanha, sender, sequencia, as tres linhas por toque
  insert into public.ob_campaigns (name, description, status, timezone, active_days, start_hour, end_hour,
                                   stop_on_reply, stop_on_bounce, invite_note_mode, created_by)
  values (v_nome,
          format('Conexoes de 1o grau de %s - oferta %s (rodada %s). Copy fixa aprovada na revisao 2; sai pelo modo template.',
                 coalesce(v_snd.display_name, v_round.unipile_account_id), v_round.offer_snapshot->>'name', p_round_id),
          'paused', v_mc.business_tz,
          case when v_mc.days_mon_fri then '{1,2,3,4,5}'::int[] else '{0,1,2,3,4,5,6}'::int[] end,
          v_mc.hour_start, least(v_mc.hour_end, 23), true, true, 'none', v_actor)
  returning id into v_cid;

  insert into public.ob_campaign_senders (campaign_id, linkedin_account_id) values (v_cid, v_round.unipile_account_id);
  insert into public.ob_sequences (campaign_id, name, version) values (v_cid, 'Conexoes - copy fixa', 'A') returning id into v_seq;

  v_ord := 0;
  for v_n in 1..v_toques loop
    v_chave := v_prefix || '_t' || v_n;
    if v_n > 1 then
      insert into public.ob_steps (sequence_id, sort_order, type, content)
      values (v_seq, v_ord, 'wait', jsonb_build_object('days', v_int[v_n - 1]));
      v_steps := v_steps || jsonb_build_object('ordem', v_ord, 'tipo', 'wait', 'days', v_int[v_n - 1]);
      v_ord := v_ord + 1;
    end if;
    insert into public.prompts (id, prompt)
    values (v_chave, format('copy fixa da rodada %s (conexoes de 1o grau): modo template, o texto de cada pessoa esta em ob_leads.variables->%s',
                            p_round_id, v_chave));
    insert into public.prompt_configs (prompt_id, channel, mode, template_message, msg_char_limit, active, notes)
    values (v_chave, 'linkedin', 'template', '{' || v_chave || '}', v_limite[v_n], true,
            format('conexoes: rodada %s, toque %s; limite = ceil(%s x 1,1)', p_round_id, v_n, v_maior[v_n]));
    insert into public.ob_steps (sequence_id, sort_order, type, content)
    values (v_seq, v_ord, 'linkedin_message',
            jsonb_build_object('prompt_id', v_chave, 'language', v_round.language, 'days', 0));
    v_steps := v_steps || jsonb_build_object('ordem', v_ord, 'tipo', 'linkedin_message', 'modo', 'template', 'slug', v_chave,
                                             'language', v_round.language, 'msg_char_limit', v_limite[v_n], 'maior_texto', v_maior[v_n]);
    v_ord := v_ord + 1;
  end loop;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_seq, v_ord, 'end', '{}');
  v_steps := v_steps || jsonb_build_object('ordem', v_ord, 'tipo', 'end');

  -- invariantes que a conferencia da copy fixa NAO enxerga: um remetente so (RF-02) e idioma em todo toque (RF-26).
  -- (o prompt_id fica de proposito para a conferencia: e o caso que ela tem de pegar - C2 - e a suite prova)
  if (select count(*) from public.ob_campaign_senders where campaign_id = v_cid and is_active) <> 1
     or exists (select 1 from public.ob_campaign_senders where campaign_id = v_cid
                 and (email_sender_id is not null or linkedin_account_id is distinct from v_round.unipile_account_id)) then
    raise exception 'remetente_unico: a campanha tem de ter exatamente um remetente, a conta da rodada (RF-02)' using errcode = '22023';
  end if;
  if exists (select 1 from public.ob_steps s where s.sequence_id = v_seq and s.type = 'linkedin_message'
              and (s.content->>'language' is distinct from v_round.language or s.content->>'days' is distinct from '0'))
     or (select count(*) from public.ob_steps s where s.sequence_id = v_seq and s.type = 'linkedin_message') <> v_toques
     or exists (select 1 from public.ob_steps s where s.sequence_id = v_seq and s.type not in ('linkedin_message', 'wait', 'end')) then
    raise exception 'idioma_ou_cadencia_invalidos: todo toque de mensagem tem de ter content.language = % e content.days = 0, e so mensagem/wait/end',
      v_round.language using errcode = '22023';
  end if;

  -- os leads: proprio por pessoa, people_id nulo, texto aprovado na chave da rodada
  for v_p in select e from jsonb_array_elements(v_plano) e loop
    if v_p->>'conflito' is not null then
      update public.ob_cx_round_items
         set status = 'suprimido', motivo = 'ja_abordado_nesta_oferta',
             motivo_detalhe = jsonb_build_object('fonte', 'carga', 'round_id', v_p->>'conflito', 'copy_aprovado_em', v_p->>'aprovado_em'),
             copy_md5 = null, copy_aprovado_em = null, updated_at = now()
       where id = (v_p->>'item_id')::uuid;
      v_n_conf := v_n_conf + 1;
      continue;
    end if;

    v_vars := jsonb_build_object('_src', v_round.batch_label);
    for v_n in 1..v_toques loop
      v_vars := v_vars || jsonb_build_object(v_prefix || '_t' || v_n, v_p->'copy'->>('t' || v_n));
    end loop;
    v_url := v_p->>'url';

    insert into public.ob_leads (people_id, first_name, last_name, email, linkedin_url, company, title, variables,
                                 do_not_contact, unsubscribed, hard_bounced)
    values (null, v_p->>'first_name', v_p->>'last_name', null, v_url, v_p->>'company', v_p->>'title', v_vars,
            (v_p->>'opt_out_lead')::boolean, (v_p->>'unsub')::boolean, false)
    returning id into v_lead;
    v_leads := v_leads || v_lead;

    if (v_p->>'opt_out_lead')::boolean then
      insert into public.ob_suppression (type, value, reason)
      values ('linkedin_url', lower(btrim(v_url)), case when (v_p->>'unsub')::boolean then 'unsubscribe' else 'manual' end)
      on conflict (type, value) do nothing;
      update public.ob_cx_round_items
         set lead_id = v_lead, status = 'suprimido', motivo = 'opt_out',
             motivo_detalhe = jsonb_build_object('fonte', 'carga', 'copy_aprovado_em', v_p->>'aprovado_em'),
             copy_md5 = null, copy_aprovado_em = null, updated_at = now()
       where id = (v_p->>'item_id')::uuid;
      v_n_supr := v_n_supr + 1;
    else
      update public.ob_cx_round_items set lead_id = v_lead, updated_at = now() where id = (v_p->>'item_id')::uuid;
    end if;
  end loop;

  -- o texto gravado e o aprovado, byte a byte (CX-59): md5 de cada chave = copy_md5 do item
  select count(*) into v_i
    from public.ob_cx_round_items it
    join public.ob_leads l on l.id = it.lead_id
    cross join generate_series(1, v_toques) g
   where it.round_id = p_round_id and it.status = 'copy_pronto'
     and (md5(l.variables->>(v_prefix || '_t' || g)) is distinct from it.copy_md5->>('t' || g)
          or l.people_id is not null);
  if v_i > 0 then
    raise exception 'texto_divergente: % mensagem(ns) gravada(s) no lead nao batem com o md5 aprovado', v_i using errcode = '22023';
  end if;

  -- a carga: o par dry -> real, com os numeros esperados
  v_esperado := cardinality(v_leads) - v_n_supr;
  v_dry := public.ob_load_campaign(v_cid, v_leads, true);
  if (v_dry->>'enrolled')::int <> v_esperado or (v_dry->>'skipped')::int <> v_n_supr
     or (v_dry->>'errors')::int <> 0 or (v_dry->>'skipped_pessoa_duplicada')::int <> 0 then
    raise exception 'carga_divergente: a simulacao da carga deu % (esperado enrolled=%, skipped=%)', v_dry, v_esperado, v_n_supr
      using errcode = '22023';
  end if;
  v_real := public.ob_load_campaign(v_cid, v_leads, false);
  if (v_real->>'enrolled')::int <> v_esperado or (v_real->>'skipped')::int <> v_n_supr
     or (v_real->>'errors')::int <> 0 or (v_real->>'skipped_pessoa_duplicada')::int <> 0
     or (v_real->>'li_pool_slots')::int <> 1 then
    raise exception 'carga_divergente: a carga deu % (esperado enrolled=%, skipped=%, 1 conta no pool)', v_real, v_esperado, v_n_supr
      using errcode = '22023';
  end if;

  update public.ob_cx_round_items it set status = 'carregado', updated_at = now()
   where it.round_id = p_round_id and it.status = 'copy_pronto'
     and exists (select 1 from public.ob_enrollments e where e.lead_id = it.lead_id and e.campaign_id = v_cid);
  get diagnostics v_i = row_count;
  if v_i <> v_esperado then
    raise exception 'carga_divergente: % item(ns) carregado(s), esperado %', v_i, v_esperado using errcode = '22023';
  end if;

  -- a conferencia da copy fixa contra as matriculas de verdade (CX-08: TRES numeros, nao um)
  v_cf := public.ob_copy_fixa_status(v_cid);
  if (v_cf->>'passos_template')::int <> v_toques then
    v_falhas := array_append(v_falhas, format('passos_template=%s (esperado %s)', v_cf->>'passos_template', v_toques));
  end if;
  if (v_cf->>'bloqueia')::int <> 0 then
    v_falhas := array_append(v_falhas, format('bloqueia=%s', v_cf->>'bloqueia'));
  end if;
  if (v_cf->>'leads_em_voo')::int <> v_esperado then
    v_falhas := array_append(v_falhas, format('leads_em_voo=%s (esperado %s)', v_cf->>'leads_em_voo', v_esperado));
  end if;
  for v_passo in select e from jsonb_array_elements(v_cf->'passos') e loop
    if not (v_passo->>'copy_fixa')::boolean
       or v_passo->'tokens' <> jsonb_build_array(v_passo->>'prompt_id')
       or (v_passo->>'token_sem_valor')::int <> 0
       or (v_passo->>'leads_conferidos')::int <> v_esperado then
      v_falhas := array_append(v_falhas, format('passo %s: copy_fixa=%s tokens=%s sem_valor=%s conferidos=%s',
                                                v_passo->>'prompt_id', v_passo->>'copy_fixa', v_passo->'tokens',
                                                v_passo->>'token_sem_valor', v_passo->>'leads_conferidos'));
    end if;
  end loop;
  if cardinality(v_falhas) > 0 then
    raise exception 'copia_fixa_nao_confere: % - nada foi gravado', array_to_string(v_falhas, '; ') using errcode = '22023';
  end if;

  -- nada sai: pausada e sem li_outbox
  if (select status from public.ob_campaigns where id = v_cid) <> 'paused'
     or exists (select 1 from public.li_outbox o join public.ob_enrollments e on e.id = o.ob_enrollment_id where e.campaign_id = v_cid) then
    raise exception 'campanha_nao_pausada: a campanha % sairia do ar ou ja teria rascunho de envio', v_cid using errcode = '22023';
  end if;

  -- registro (sql-receitas §8) e a rodada
  insert into public.ob_campaign_registry (campaign_id, created_by, channels, market, objective, senders_snapshot,
                                           sequence_summary, lead_batch_label, lead_count, enrichment, profile_analysis, notes)
  values (v_cid, v_actor, array['linkedin'], v_snd.market,
          format('Conexoes de 1o grau - oferta %s', v_round.offer_snapshot->>'name'),
          jsonb_build_array(jsonb_build_object('tipo', 'linkedin', 'nome', v_snd.display_name, 'conta', v_snd.unipile_account_id,
                                               'daily_message_cap', v_snd.daily_message_cap)),
          v_steps, v_round.batch_label, v_esperado, false, false,
          format('conexoes: rodada %s; copy fixa aprovada na revisao 2 (template %s_t1..t%s); enriquecimento sem sessao (Apify), nao Apollo',
                 p_round_id, v_prefix, v_toques));

  update public.ob_cx_rounds set campaign_id = v_cid, phase = 'campanha_pausada' where id = p_round_id;

  if not p_simulacao then
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, 'campanha_pausada', 'campanha_construida', v_actor,
            jsonb_build_object('campaign_id', v_cid, 'toques', v_toques, 'intervalos', to_jsonb(v_int),
                               'msg_char_limit', to_jsonb(v_limite), 'matriculados', v_esperado,
                               'fora_na_carga', jsonb_build_object('opt_out', v_n_supr, 'ja_abordado_nesta_oferta', v_n_conf),
                               'copia_fixa', jsonb_build_object('passos_template', (v_cf->>'passos_template')::int,
                                                                'bloqueia', (v_cf->>'bloqueia')::int)));
  end if;

  return jsonb_build_object(
    'acao', 'construida', 'round_id', p_round_id, 'campaign_id', v_cid, 'nome', v_nome, 'status', 'paused',
    'janela', jsonb_build_object('fuso', v_mc.business_tz, 'inicio', v_mc.hour_start, 'fim', least(v_mc.hour_end, 23),
                                 'dias', case when v_mc.days_mon_fri then '[1,2,3,4,5]'::jsonb else '[0,1,2,3,4,5,6]'::jsonb end),
    'cadencia', jsonb_build_object('toques', v_toques, 'intervalos_dias_uteis', to_jsonb(v_int), 'passos', v_steps),
    'carga', jsonb_build_object('simulada', v_dry, 'real', v_real),
    'pessoas', jsonb_build_object('aprovadas', v_itens, 'matriculadas', v_esperado,
                                  'fora_na_carga', jsonb_build_object('opt_out', v_n_supr, 'ja_abordado_nesta_oferta', v_n_conf)),
    'copia_fixa', jsonb_build_object('passos_template', (v_cf->>'passos_template')::int, 'bloqueia', (v_cf->>'bloqueia')::int,
                                     'tokens', (select coalesce(jsonb_agg(t), '[]') from jsonb_array_elements(v_cf->'passos') p,
                                                  jsonb_array_elements(p->'tokens') t),
                                     'resumo', v_cf->>'resumo'),
    'resumo', public.ob_cx_status(p_round_id));
end;
$$;

comment on function public.ob_cx_build_campaign_exec(uuid, jsonb, text, text, boolean) is
  'INTERNA da tarefa 7.0 de conexoes: constroi e grava a campanha pausada da rodada (sender unico, sequencia plana, tres linhas por toque, lead proprio com supressao herdada, carga e conferencia da copy fixa). So a RPC ob_cx_build_campaign a chama.';

-- -----------------------------------------------------------------------------
-- 3) a RPC
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_build_campaign(
  p_round_id uuid, p_cadencia jsonb, p_nome text,
  p_actor text default 'ob_cx_build_campaign', p_dry_run boolean default true)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_res jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if not p_dry_run then
    return public.ob_cx_build_campaign_exec(p_round_id, p_cadencia, p_nome, p_actor, false)
           || jsonb_build_object('dry_run', false);
  end if;

  -- simulacao: tudo de verdade, e desfeito. As recusas (22023) atravessam o bloco como estao.
  begin
    v_res := public.ob_cx_build_campaign_exec(p_round_id, p_cadencia, p_nome, p_actor, true);
    raise exception 'ob_cx_simulacao_desfeita' using errcode = 'P0001';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'ob_cx_simulacao_desfeita' then
      raise;
    end if;
  end;
  if v_res->>'acao' = 'construida' then
    -- os ids da simulacao sao de linhas que ja foram desfeitas: nao devolver nenhum, para ninguem usa-los
    v_res := v_res || jsonb_build_object(
      'acao', 'simulada', 'campaign_id', null, 'status', null,
      'carga', jsonb_build_object('simulada', (v_res->'carga'->'simulada') - 'campaign_id' - 'sequence_id',
                                  'real',     (v_res->'carga'->'real') - 'campaign_id' - 'sequence_id'),
      'resumo', jsonb_set(v_res->'resumo', '{campanha,campaign_id}', 'null'::jsonb));
  end if;
  return v_res || jsonb_build_object('dry_run', true);
end;
$$;

comment on function public.ob_cx_build_campaign(uuid, jsonb, text, text, boolean) is
  'Tarefa 7.0 de conexoes: entrega a rodada (revisao2) ao motor como campanha PAUSED com a copy fixa. dry_run DEFAULT true roda tudo e desfaz (zero escrita); false grava numa transacao so. Contratos CX-61..CX-67.';

revoke all on function public.ob_cx_copy_template_ok(text, text) from public, anon, authenticated;
revoke all on function public.ob_cx_build_campaign_exec(uuid, jsonb, text, text, boolean) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_build_campaign(uuid, jsonb, text, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_copy_template_ok(text, text) to service_role;
grant execute on function public.ob_cx_build_campaign(uuid, jsonb, text, text, boolean) to service_role;
