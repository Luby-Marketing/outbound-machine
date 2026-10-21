-- =============================================================================
-- 029_ob_cx_status.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 7.0 (prd-campanha-conexoes), subtarefa 7.5
--
-- ob_cx_status(p_round_id) - O RESUMO DE CONFIRMACAO DO RF-30, so leitura. Os nove itens:
--   1. conta e remetente      (a conta da rodada; RF-02: o remetente e o dono da rede, um sender so)
--   2. oferta                 (do offer_snapshot congelado, nao do catalogo vivo)
--   3. quantas pessoas        (na lista = aprovado/copy_pronto/carregado; carregadas a parte)
--   4. idioma                 (o da rodada, RF-26)
--   5. cadencia               (da campanha construida; antes dela, so os toques fixados no copy)
--   6. teto diario            (li_senders.daily_message_cap como esta - RF-29 - e quanto ainda cabe hoje)
--   7. em quanto tempo esgota (estimativa em dias uteis, sozinha e DIVIDINDO o teto com o que ja esta no ar)
--   8. quantos sairam e por que (suprimidos por motivo, e todo o resto fora da lista, com o texto legivel da 5.0)
--   9. quantos estao em outra campanha (a marca em_campanha da triagem, por campanha)
-- Com a campanha construida, mais: status, matriculas por status, linhas de li_outbox (0 = nada saiu) e os TRES
-- numeros de ob_copy_fixa_status (CX-08): passos_template, bloqueia, tokens.
--
-- A ESTIMATIVA (item 7) e conta, nao promessa: mensagens = pessoas x toques; dias = o maior entre
-- ceil(mensagens / teto) e ceil(pessoas / teto) + soma dos intervalos (a ultima pessoa a receber o 1o toque ainda
-- espera a cadencia inteira). "Dividindo" supoe o teto repartido por igual com cada campanha ATIVA que tem
-- matricula em andamento nesta conta - o motor nao reparte assim (quem chega primeiro no tick leva), entao e a
-- leitura pessimista. Nunca subir teto para a rodada andar (RF-29).
--
-- LGPD: so contagens e nomes de campanha. Nenhum nome de pessoa, nenhum texto de mensagem.
-- =============================================================================

create or replace function public.ob_cx_status(p_round_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_round      public.ob_cx_rounds%rowtype;
  v_snd        public.li_senders%rowtype;
  v_mc         public.li_market_config%rowtype;
  v_camp       public.ob_campaigns%rowtype;
  v_total      int;
  v_lista      int;
  v_carregadas int;
  v_em_outra   int;
  v_toques     int;
  v_intervalos int[];
  v_cad_fonte  text;
  v_n_senders  int;
  v_restam     int;
  v_outras     jsonb;
  v_n_outras   int;
  v_cap        int;
  v_cap_div    int;
  v_msgs       int;
  v_soma_int   int;
  v_dias       int;
  v_dias_div   int;
  v_supr       jsonb;
  v_fora       jsonb;
  v_campanhas  jsonb;
  v_camp_j     jsonb;
  v_cf         jsonb;
  v_janela     jsonb;
begin
  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  select * into v_snd from public.li_senders where unipile_account_id = v_round.unipile_account_id;
  select * into v_mc  from public.li_market_config where market = lower(v_snd.market);
  if v_round.campaign_id is not null then
    select * into v_camp from public.ob_campaigns where id = v_round.campaign_id;
  end if;

  -- 3 e 9: pessoas
  select count(*),
         count(*) filter (where status in ('aprovado', 'copy_pronto', 'carregado')),
         count(*) filter (where status = 'carregado'),
         count(*) filter (where status in ('aprovado', 'copy_pronto', 'carregado')
                            and jsonb_typeof(em_campanha) = 'array' and jsonb_array_length(em_campanha) > 0)
    into v_total, v_lista, v_carregadas, v_em_outra
    from public.ob_cx_round_items where round_id = p_round_id;

  select coalesce(jsonb_agg(jsonb_build_object('campanha', x.campanha, 'pessoas', x.n) order by x.n desc, x.campanha), '[]')
    into v_campanhas
    from (select coalesce(e->>'campanha', 'campanha sem nome') as campanha, count(distinct it.id) as n
            from public.ob_cx_round_items it
            cross join lateral jsonb_array_elements(case when jsonb_typeof(it.em_campanha) = 'array'
                                                         then it.em_campanha else '[]'::jsonb end) e
           where it.round_id = p_round_id and it.status in ('aprovado', 'copy_pronto', 'carregado')
           group by 1) x;

  -- 8: quem saiu e por que (o texto legivel e o da planilha da 5.0)
  select coalesce(jsonb_agg(jsonb_build_object('status', x.status, 'motivo', x.motivo, 'por_que', x.legivel, 'pessoas', x.n)
                            order by x.n desc, x.motivo), '[]')
    into v_fora
    from (select it.status, it.motivo,
                 case when it.motivo = 'nota_abaixo_do_corte' then format('Nota abaixo do corte de %s', v_round.cut_score)
                      else public.ob_cx_motivo_legivel(it.motivo, null) end as legivel,
                 count(*) as n
            from public.ob_cx_round_items it
           where it.round_id = p_round_id and it.status in ('sem_dado', 'suprimido', 'cortado', 'removido')
           group by 1, 2, 3) x;
  select coalesce(jsonb_agg(f) filter (where f->>'status' = 'suprimido'), '[]') into v_supr
    from jsonb_array_elements(v_fora) f;

  -- 5: cadencia - da campanha, se ja existe; senao so os toques fixados no copy
  if v_camp.id is not null then
    v_cad_fonte := 'campanha';
    select count(*) filter (where s.type = 'linkedin_message'),
           array_agg(coalesce((s.content->>'days')::int, 1) order by s.sort_order) filter (where s.type = 'wait')
      into v_toques, v_intervalos
      from public.ob_steps s join public.ob_sequences q on q.id = s.sequence_id
     where q.campaign_id = v_camp.id and q.is_active and s.is_active;
    select count(*) into v_n_senders from public.ob_campaign_senders where campaign_id = v_camp.id and is_active;
    v_janela := jsonb_build_object('fuso', v_camp.timezone, 'inicio', v_camp.start_hour, 'fim', v_camp.end_hour,
                                   'dias', to_jsonb(v_camp.active_days), 'fonte', 'campanha');
  else
    v_cad_fonte := 'rodada';
    v_toques := v_round.copy_toques;
    v_intervalos := null;
    v_janela := case when v_mc.market is null then null
                     else jsonb_build_object('fuso', v_mc.business_tz, 'inicio', v_mc.hour_start, 'fim', v_mc.hour_end,
                                             'dias', case when v_mc.days_mon_fri then '[1,2,3,4,5]'::jsonb else '[0,1,2,3,4,5,6]'::jsonb end,
                                             'fonte', 'mercado_da_conta') end;
  end if;

  -- 6: teto e o que esta no ar nesta conta
  v_cap := v_snd.daily_message_cap;
  select b.messages_left into v_restam from public.ob_li_budget(v_round.unipile_account_id) b;
  select coalesce(jsonb_agg(jsonb_build_object('campanha', x.name, 'matriculas_em_andamento', x.n) order by x.n desc, x.name), '[]'),
         count(*)
    into v_outras, v_n_outras
    from (select c.name, count(*) as n
            from public.ob_enrollments e join public.ob_campaigns c on c.id = e.campaign_id
           where e.assigned_linkedin_account = v_round.unipile_account_id
             and c.status = 'active'
             and e.status in ('enrolled', 'active', 'waiting')
             and c.id is distinct from v_round.campaign_id
           group by c.id, c.name) x;

  -- 7: estimativa
  v_msgs := (case when v_camp.id is not null then v_carregadas else v_lista end) * coalesce(v_toques, 0);
  v_soma_int := (select coalesce(sum(i), 0) from unnest(v_intervalos) i);
  if coalesce(v_cap, 0) > 0 and v_msgs > 0 then
    v_cap_div := greatest(1, v_cap / (v_n_outras + 1));
    v_dias := greatest(ceil(v_msgs::numeric / v_cap),
                       ceil((v_msgs / greatest(v_toques, 1))::numeric / v_cap) + v_soma_int)::int;
    v_dias_div := greatest(ceil(v_msgs::numeric / v_cap_div),
                           ceil((v_msgs / greatest(v_toques, 1))::numeric / v_cap_div) + v_soma_int)::int;
  end if;

  if v_camp.id is not null then
    v_cf := public.ob_copy_fixa_status(v_camp.id);
    v_camp_j := jsonb_build_object(
      'campaign_id', v_camp.id, 'nome', v_camp.name, 'status', v_camp.status,
      'matriculas', (select coalesce(jsonb_object_agg(x.status, x.n), '{}')
                       from (select status, count(*) as n from public.ob_enrollments where campaign_id = v_camp.id group by 1) x),
      'li_outbox', (select count(*) from public.li_outbox o join public.ob_enrollments e on e.id = o.ob_enrollment_id
                     where e.campaign_id = v_camp.id),
      'copia_fixa', jsonb_build_object(
        'passos_template', (v_cf->>'passos_template')::int,
        'bloqueia', (v_cf->>'bloqueia')::int,
        'tokens', (select coalesce(jsonb_agg(t), '[]') from jsonb_array_elements(v_cf->'passos') p,
                     jsonb_array_elements(p->'tokens') t),
        'leads_em_voo', (v_cf->>'leads_em_voo')::int,
        'resumo', v_cf->>'resumo'));
  end if;

  return jsonb_build_object(
    'round_id', p_round_id,
    'fase', v_round.phase,
    'conta', jsonb_build_object('unipile_account_id', v_round.unipile_account_id, 'nome', v_snd.display_name,
                                'mercado', v_snd.market, 'ativa', v_snd.active,
                                'remetente', 'a propria conta (dono da rede)',
                                'remetentes_na_campanha', v_n_senders),
    'oferta', jsonb_build_object('id', v_round.offer_id, 'nome', v_round.offer_snapshot->>'name',
                                 'versao', v_round.offer_snapshot->'version'),
    'idioma', v_round.language,
    'pessoas', jsonb_build_object('na_rodada', v_total, 'na_lista', v_lista, 'carregadas', v_carregadas),
    'cadencia', jsonb_build_object('toques', v_toques, 'intervalos_dias_uteis', to_jsonb(v_intervalos),
                                   'fonte', v_cad_fonte,
                                   'mecanismo', 'passo wait entre as mensagens (content.days = 0)'),
    'janela', v_janela,
    'teto_diario', jsonb_build_object('mensagens_por_dia', v_cap, 'restam_hoje', v_restam,
                                      'outras_campanhas_no_ar', v_outras),
    'esgota_em', jsonb_build_object('mensagens', v_msgs, 'dias_uteis_sozinha', v_dias,
                                    'dias_uteis_dividindo', v_dias_div, 'campanhas_dividindo', v_n_outras + 1,
                                    'intervalo_a_definir', v_intervalos is null and coalesce(v_toques, 0) > 1),
    'suprimidos', jsonb_build_object('pessoas', (select coalesce(sum((f->>'pessoas')::int), 0) from jsonb_array_elements(v_supr) f),
                                     'por_motivo', v_supr),
    'fora_da_lista', jsonb_build_object('pessoas', (select coalesce(sum((f->>'pessoas')::int), 0) from jsonb_array_elements(v_fora) f),
                                        'por_motivo', v_fora),
    'em_outra_campanha', jsonb_build_object('pessoas', v_em_outra, 'campanhas', v_campanhas),
    'campanha', v_camp_j);
end;
$$;

comment on function public.ob_cx_status(uuid) is
  'Resumo de confirmacao do RF-30 (so leitura): conta/remetente, oferta, pessoas, idioma, cadencia, teto, em quanto tempo esgota, quem saiu e por que, quem esta em outra campanha; com a campanha, os tres numeros da copy fixa. Tarefa 7.0 de conexoes.';

revoke all on function public.ob_cx_status(uuid) from public, anon, authenticated;
grant execute on function public.ob_cx_status(uuid) to service_role;
