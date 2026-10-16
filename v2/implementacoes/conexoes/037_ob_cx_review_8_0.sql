-- =============================================================================
-- 037_ob_cx_review_8_0.sql — Tarefa 8.0 de prd-campanha-conexoes, tratamento do review (08_task_review.md).
-- ESTADO ATUAL de `ob_cx_activate` e `ob_cx_nao_contatar` (033/034 ficam como a v1).
--
-- ob_cx_activate (CX-73, revisto):
--   * M1 — RETOMADA: rodada `ativada` com a campanha `paused` (alguem pausou pelo gesto de emergencia) volta ao ar
--     pelo MESMO caminho, com as MESMAS conferencias; grava `campanha_retomada` e nao mexe em `went_live_at` nem na
--     fase. `ja_ativada` so com a campanha `active`; qualquer outro status = `campanha_nao_pausada`.
--   * Defeito achado no tratamento: a v1 comparava `leads_em_voo` (que o ob_copy_fixa_status conta como
--     `active`/`waiting` SEM opt-out) com todas as matriculas `active`/`waiting`. Depois de um `ob_cx_sync_supressao`
--     com a campanha pausada (o ob_tick nao processa pausada), as duas contagens nunca mais batiam e a ativacao
--     recusaria para sempre. Agora a comparacao usa a mesma definicao.
--   * m5 — o CONTEUDO: para todo item `carregado` cujo lead nao tem opt-out e tem matricula que ainda pode enviar
--     (`enrolled`/`active`/`waiting`/`paused_sender` — esta ultima o ob_copy_fixa_status nao confere), o texto nas
--     `variables` do lead tem de dar o `copy_md5` aprovado, `people_id` tem de ser nulo e cada texto tem de caber no
--     `msg_char_limit` do toque. Senao `texto_divergente` / `copia_fixa_nao_confere`, e a campanha segue pausada.
--
-- ob_cx_nao_contatar (CX-74, revisto):
--   * M2 — o link na forma `/in/ACoA…` (o `member_id`, que vem da caixa de mensagens e do Sales Navigator) e
--     resolvido pela rede da conta; fora da rede, e recusado (`url_de_membro`): gravar nao casaria com ninguem.
--   * M2 — quem nao e conexao da conta nem esta na rodada volta com `aviso: pessoa_nao_encontrada` (a skill confirma o
--     link antes de dizer "anotado").
--   * M2/m6 — devolve as matriculas da pessoa em TODAS as rodadas da conta (`rodadas_a_sincronizar`) e as campanhas
--     do motor FORA desta feature em que ela segue com matricula em andamento (`outras_campanhas`) — e a fala diz o
--     que a linha garante, nao "nao recebe mais nada".
-- Nada vivo muda: so `create or replace` das duas funcoes da 8.0.
-- =============================================================================

create or replace function public.ob_cx_activate(
  p_round_id uuid,
  p_actor    text    default 'ob_cx_activate',
  p_dry_run  boolean default true)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round    public.ob_cx_rounds%rowtype;
  v_camp     public.ob_campaigns%rowtype;
  v_retomada boolean := false;
  v_ativa    boolean;
  v_envio    int;
  v_voo_cf   int;
  v_outbox   int;
  v_cf       jsonb;
  v_rc       jsonb;
  v_passo    jsonb;
  v_tokens   jsonb;
  v_falhas   text[] := '{}';
  v_div      int;
  v_longos   text;
  v_numeros  jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if not p_dry_run and btrim(coalesce(p_actor, '')) in ('', 'ob_cx_activate') then
    raise exception 'autor_obrigatorio: para ativar, diga quem disse "sim" (p_actor)' using errcode = '22023';
  end if;

  -- simulando, nada e travado; gravando, rodada e campanha sao travadas antes de conferir
  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase not in ('campanha_pausada', 'ativada') then
    raise exception 'fase_invalida: a rodada esta em %, e so se ativa em campanha_pausada (ou retoma em ativada)', v_round.phase
      using errcode = '22023';
  end if;
  if v_round.campaign_id is null then
    raise exception 'sem_campanha: a rodada nao tem campanha construida' using errcode = '22023';
  end if;

  if p_dry_run then
    select * into v_camp from public.ob_campaigns where id = v_round.campaign_id;
  else
    select * into v_camp from public.ob_campaigns where id = v_round.campaign_id for update;
  end if;
  if v_round.phase = 'ativada' and v_camp.status = 'active' then
    return jsonb_build_object('acao', 'ja_ativada', 'round_id', p_round_id, 'campaign_id', v_camp.id,
                              'status_campanha', v_camp.status, 'dry_run', p_dry_run);
  end if;
  if v_camp.status is distinct from 'paused' then
    raise exception 'campanha_nao_pausada: a campanha esta em % - so se ativa a partir de paused', v_camp.status
      using errcode = '22023';
  end if;
  v_retomada := v_round.phase = 'ativada';

  select s.active into v_ativa from public.li_senders s where s.unipile_account_id = v_round.unipile_account_id;
  if not coalesce(v_ativa, false) then
    raise exception 'conta_inativa: a conta da rodada nao esta ativa - ativar agora deixaria todo mundo parado'
      using errcode = '22023';
  end if;

  -- quem ainda pode receber: matricula que pode enviar e lead sem opt-out
  select count(*) into v_envio
    from public.ob_enrollments e join public.ob_leads l on l.id = e.lead_id
   where e.campaign_id = v_camp.id and e.status in ('enrolled', 'active', 'waiting', 'paused_sender')
     and not (l.do_not_contact or l.unsubscribed or l.hard_bounced);
  if v_envio = 0 then
    raise exception 'ninguem_para_enviar: a campanha nao tem ninguem que ainda possa receber' using errcode = '22023';
  end if;

  if not v_retomada then
    select count(*) into v_outbox
      from public.li_outbox o join public.ob_enrollments e on e.id = o.ob_enrollment_id
     where e.campaign_id = v_camp.id;
    if v_outbox > 0 then
      raise exception 'ja_tem_envio: a campanha pausada ja tem % rascunho(s) de envio - conferir antes de ativar', v_outbox
        using errcode = '22023';
    end if;
  end if;

  -- CX-08: TRES numeros, nao um. bloqueia = 0 sozinho e verdadeiro tambem quando a guarda
  -- nao achou passo nenhum (sem prompt_id) ou nenhum token (hifen na chave).
  v_cf := public.ob_copy_fixa_status(v_camp.id);
  v_tokens := (select coalesce(jsonb_agg(t), '[]'::jsonb)
                 from jsonb_array_elements(v_cf->'passos') p, jsonb_array_elements(p->'tokens') t);
  -- a MESMA definicao de "em voo" do ob_copy_fixa_status (active/waiting, lead sem opt-out)
  select count(*) into v_voo_cf
    from public.ob_enrollments e join public.ob_leads l on l.id = e.lead_id
   where e.campaign_id = v_camp.id and e.status in ('active', 'waiting')
     and not (l.do_not_contact or l.unsubscribed or l.hard_bounced);
  if coalesce((v_cf->>'passos_template')::int, 0) <> coalesce(v_round.copy_toques, -1) then
    v_falhas := array_append(v_falhas, format('passos_template=%s (esperado %s)', v_cf->>'passos_template', v_round.copy_toques));
  end if;
  if coalesce((v_cf->>'bloqueia')::int, -1) <> 0 then
    v_falhas := array_append(v_falhas, format('bloqueia=%s', v_cf->>'bloqueia'));
  end if;
  if jsonb_array_length(v_tokens) = 0 then
    v_falhas := array_append(v_falhas, 'tokens=[]');
  end if;
  if coalesce((v_cf->>'leads_em_voo')::int, -1) <> v_voo_cf then
    v_falhas := array_append(v_falhas, format('leads_em_voo=%s (esperado %s)', v_cf->>'leads_em_voo', v_voo_cf));
  end if;
  for v_passo in select e from jsonb_array_elements(coalesce(v_cf->'passos', '[]'::jsonb)) e loop
    if not coalesce((v_passo->>'copy_fixa')::boolean, false)
       or v_passo->'tokens' is distinct from jsonb_build_array(v_passo->>'prompt_id')
       or coalesce((v_passo->>'token_sem_valor')::int, -1) <> 0 then
      v_falhas := array_append(v_falhas, format('passo %s: copy_fixa=%s tokens=%s sem_valor=%s',
                                                v_passo->>'prompt_id', v_passo->>'copy_fixa', v_passo->'tokens',
                                                v_passo->>'token_sem_valor'));
    end if;
  end loop;

  -- m5: o CONTEUDO de todo mundo que ainda pode receber (inclusive paused_sender), contra o aprovado
  with alvo as (
    select it.id, it.copy_md5, l.people_id, l.variables
      from public.ob_cx_round_items it
      join public.ob_leads l on l.id = it.lead_id
     where it.round_id = p_round_id and it.status = 'carregado'
       and not (l.do_not_contact or l.unsubscribed or l.hard_bounced)
       and exists (select 1 from public.ob_enrollments e
                    where e.lead_id = l.id and e.campaign_id = v_camp.id
                      and e.status in ('enrolled', 'active', 'waiting', 'paused_sender'))
  )
  select count(*) into v_div
    from alvo a
   where a.people_id is not null
      or a.copy_md5 is distinct from public.ob_cx_copy_md5(
           (select jsonb_object_agg('t' || g, a.variables->>(v_round.copy_slug_prefix || '_t' || g))
              from generate_series(1, v_round.copy_toques) g));
  if v_div > 0 then
    raise exception 'texto_divergente: % pessoa(s) com o texto do lead diferente do aprovado (ou ligada ao cadastro people) - a campanha segue pausada', v_div
      using errcode = '22023';
  end if;
  select string_agg(format('%s_t%s maior=%s limite=%s', v_round.copy_slug_prefix, g, x.maior, pc.msg_char_limit), '; ')
    into v_longos
    from generate_series(1, v_round.copy_toques) g
    join public.prompt_configs pc on pc.prompt_id = v_round.copy_slug_prefix || '_t' || g and pc.channel = 'linkedin'
    cross join lateral (
      select max(char_length(l.variables->>(v_round.copy_slug_prefix || '_t' || g))) as maior
        from public.ob_cx_round_items it join public.ob_leads l on l.id = it.lead_id
       where it.round_id = p_round_id and it.status = 'carregado') x
   where x.maior > pc.msg_char_limit;
  if v_longos is not null then
    v_falhas := array_append(v_falhas, 'texto acima do limite: ' || v_longos);
  end if;

  if cardinality(v_falhas) > 0 then
    raise exception 'copia_fixa_nao_confere: % - a campanha segue pausada', array_to_string(v_falhas, '; ')
      using errcode = '22023';
  end if;

  -- CX-70: opt-out ou bloqueio que chegou depois da construcao
  v_rc := public.ob_cx_recheck(p_round_id);
  if coalesce((v_rc->>'a_parar')::int, 0) > 0 then
    raise exception 'reconferencia_pendente: a_parar=% (sincronizaveis=%, pendentes_de_bloqueio=%) - a campanha segue pausada',
      v_rc->>'a_parar', v_rc->>'sincronizaveis', v_rc->>'pendentes_de_bloqueio' using errcode = '22023';
  end if;

  v_numeros := jsonb_build_object(
    'retomada', v_retomada,
    'pessoas_que_ainda_recebem', v_envio,
    'copia_fixa', jsonb_build_object('passos_template', (v_cf->>'passos_template')::int,
                                     'bloqueia', (v_cf->>'bloqueia')::int,
                                     'tokens', v_tokens,
                                     'leads_em_voo', (v_cf->>'leads_em_voo')::int),
    'reconferencia', jsonb_build_object('a_parar', coalesce((v_rc->>'a_parar')::int, 0),
                                        'conferidos', coalesce((v_rc->>'conferidos')::int, 0)));

  if p_dry_run then
    return jsonb_build_object('acao', 'simulada', 'round_id', p_round_id, 'campaign_id', v_camp.id,
                              'campanha', v_camp.name, 'status_campanha', v_camp.status, 'dry_run', true)
           || v_numeros;
  end if;

  update public.ob_campaigns set status = 'active' where id = v_camp.id;
  if v_retomada then
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, 'ativada', 'campanha_retomada', p_actor, jsonb_build_object('campaign_id', v_camp.id) || v_numeros);
  else
    update public.ob_campaign_registry set went_live_at = now() where campaign_id = v_camp.id and went_live_at is null;
    update public.ob_cx_rounds set phase = 'ativada' where id = p_round_id;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, 'ativada', 'campanha_ativada', p_actor, jsonb_build_object('campaign_id', v_camp.id) || v_numeros);
  end if;

  return jsonb_build_object('acao', case when v_retomada then 'retomada' else 'ativada' end,
                            'round_id', p_round_id, 'campaign_id', v_camp.id,
                            'campanha', v_camp.name, 'status_campanha', 'active', 'dry_run', false)
         || v_numeros;
end;
$$;

comment on function public.ob_cx_activate(uuid, text, boolean) is
  'Tarefa 8.0 de conexoes (CX-73, revisto no 037): ativa a campanha de UMA rodada em campanha_pausada - ou RETOMA a de uma rodada ativada cuja campanha foi pausada -, conferindo no mesmo instante os tres numeros da copy fixa (CX-08), o conteudo de cada lead contra o copy_md5 aprovado e o limite (inclusive paused_sender) e a reconferencia (CX-70). dry_run padrao true (nao escreve nem trava). Sem nome, sem texto.';

create or replace function public.ob_cx_nao_contatar(
  p_round_id     uuid,
  p_linkedin_url text,
  p_actor        text    default 'ob_cx_nao_contatar',
  p_dry_run      boolean default true)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round   public.ob_cx_rounds%rowtype;
  v_key     text;
  v_url     text;
  v_item    public.ob_cx_round_items%rowtype;
  v_ja      boolean;
  v_conexao boolean;
  v_acao    text;
  v_rodadas jsonb;
  v_voo     int;
  v_outras  jsonb;
  v_aviso   text;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if not p_dry_run and btrim(coalesce(p_actor, '')) in ('', 'ob_cx_nao_contatar') then
    raise exception 'autor_obrigatorio: para gravar, diga quem fez o pedido (p_actor)' using errcode = '22023';
  end if;

  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: %', p_round_id using errcode = '22023';
  end if;

  v_key := public.ob_cx_linkedin_ident(p_linkedin_url);
  if v_key is null then
    raise exception 'url_invalida: mande o link do perfil (linkedin.com/in/...)' using errcode = '22023';
  end if;

  -- a pessoa na rede da conta: pelo identificador publico ou, no link /in/ACoA..., pelo member_id
  select n.public_identifier, n.public_profile_url into v_key, v_url
    from public.ob_cx_network n
   where n.unipile_account_id = v_round.unipile_account_id
     and (n.public_identifier = v_key or lower(n.member_id) = v_key)
   order by (n.public_identifier = v_key) desc
   limit 1;
  v_conexao := found;
  if not v_conexao then
    v_key := public.ob_cx_linkedin_ident(p_linkedin_url);
    if v_key ~ '^acoa[a-z0-9_-]{20,}$' then
      raise exception 'url_de_membro: esse link e o codigo interno do LinkedIn e nao e de uma conexao desta conta - mande o link publico do perfil'
        using errcode = '22023';
    end if;
  end if;
  v_url := lower(btrim(coalesce(v_url, p_linkedin_url)));

  select * into v_item from public.ob_cx_round_items where round_id = p_round_id and public_identifier = v_key;
  if not v_conexao and v_item.id is null then
    v_aviso := 'pessoa_nao_encontrada';
  end if;

  v_ja := exists (select 1 from public.ob_suppression s
                   where s.type = 'linkedin_url' and public.ob_cx_linkedin_ident(s.value) = v_key);

  -- m6: as matriculas da pessoa em TODAS as rodadas desta conta que ja tem campanha
  select coalesce(jsonb_agg(distinct r.id), '[]'::jsonb), count(e.id)
    into v_rodadas, v_voo
    from public.ob_cx_rounds r
    join public.ob_cx_round_items it on it.round_id = r.id and it.public_identifier = v_key and it.lead_id is not null
    join public.ob_enrollments e on e.lead_id = it.lead_id and e.campaign_id = r.campaign_id
   where r.unipile_account_id = v_round.unipile_account_id and r.campaign_id is not null
     and e.status in ('enrolled', 'active', 'waiting', 'paused_sender');

  -- M2: as campanhas do motor FORA desta feature em que a pessoa segue em andamento (a linha nao as para)
  select coalesce(jsonb_agg(distinct jsonb_build_object('campaign_id', c.id, 'campanha', c.name, 'status_campanha', c.status)), '[]'::jsonb)
    into v_outras
    from public.ob_cx_leads_da_pessoa(array[v_key]) lp
    join public.ob_enrollments e on e.lead_id = lp.lead_id
    join public.ob_campaigns c on c.id = e.campaign_id
   where e.status in ('enrolled', 'active', 'waiting', 'paused_sender')
     and c.status not in ('archived', 'completed')
     and not exists (select 1 from public.ob_cx_rounds r where r.campaign_id = c.id);

  v_acao := case when v_ja then 'ja_registrado' when p_dry_run then 'simulado' else 'registrado' end;

  if not p_dry_run and not v_ja then
    insert into public.ob_suppression (type, value, reason)
    values ('linkedin_url', v_url, 'manual')
    on conflict (type, value) do nothing;

    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'nao_contatar_registrado', p_actor,
            jsonb_build_object('item_id', v_item.id, 'status_item', v_item.status, 'conexao_da_conta', v_conexao,
                               'matriculas_em_andamento', v_voo, 'rodadas_a_sincronizar', jsonb_array_length(v_rodadas),
                               'outras_campanhas', jsonb_array_length(v_outras), 'aviso', v_aviso));
  end if;

  return jsonb_build_object(
    'acao', v_acao, 'dry_run', p_dry_run, 'round_id', p_round_id,
    'aviso', v_aviso,
    'na_rodada', v_item.id is not null,
    'conexao_da_conta', v_conexao,
    'status_item', v_item.status,
    'matriculas_em_andamento', v_voo,
    'rodadas_a_sincronizar', v_rodadas,
    'outras_campanhas', v_outras,
    'proximo', case when v_voo > 0 then 'sincronizar: ob_cx_sync_supressao em cada rodada de rodadas_a_sincronizar'
                    when v_item.status in ('pontuado', 'aprovado', 'copy_pronto') then 'tirar a linha da planilha; a carga ja veta quem tem esta supressao'
                    else null end);
end;
$$;

comment on function public.ob_cx_nao_contatar(uuid, text, text, boolean) is
  'Tarefa 8.0 de conexoes (CX-74, revisto no 037): pedido de nao contatar feito na conversa. Resolve a pessoa pela rede da conta (identificador publico ou member_id do link /in/ACoA...), grava ob_suppression(linkedin_url, manual) na forma da URL da rede e devolve as rodadas a sincronizar e as outras campanhas do motor em que ela segue. dry_run padrao true. Nao para matricula. Evento sem nome nem URL.';
