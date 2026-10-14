-- Cold call (tarefa 1.0): ajustes do review (01_task_review.md). ESTADO VIGENTE da view e da RPC.
-- Mesmas colunas, mesma regua; nada muda em pontuacao, filtro de robo ou exclusoes.
--
-- View ob_cold_call_queue:
--   * entregas, controle de telefone e market_ambiguo passam a olhar TODOS os leads da pessoa
--     (os que tem sinal na janela + os demais leads do mesmo people_id), e nao so os com sinal;
--   * controle de telefone: situacao da tentativa mais recente, telefone de reserva mais recente
--     que existir (um 'pending' novo nao esconde um telefone ja guardado);
--   * faixa_ultima_entrega: em empate de data, vale a faixa mais quente (antes o desempate era
--     pelo id, aleatorio, e podia acusar "subiu de faixa" sem ter subido);
--   * nota de reuniao sem "para": a data pode ja ter passado.
-- Sobre o tempo de leitura: o plano que o Postgres escolhe hoje parte das matriculas e sonda os
-- eventos de 30 dias de cada uma pelo indice (enrollment_id, created_at); o envio e' buscado so
-- para os eventos que sobram. O custo cresce com o numero de matriculas.
--
-- RPC ob_cold_call_register_delivery:
--   * aceita o pk de quando a lista foi lida: se o pk era um ob_leads.id e a pessoa foi criada
--     depois (enriquecimento), resolve para o pk atual em vez de devolver em fora_da_fila;
--   * a conferencia de "ja registrado neste lote" olha todos os leads da pessoa.
--
-- Rollback: reaplicar 003_ob_cold_call_queue.sql (com "create or replace view") e
--           004_ob_cold_call_register_delivery.sql.

create or replace view public.ob_cold_call_queue
with (security_invoker = true)
as
with camp as (
  -- mercado da campanha: registry; sem registry (ou valor fora de br/us), o fuso da campanha
  select c.id as campaign_id,
         case when lower(r.market) in ('br','us') then lower(r.market)
              when c.timezone like 'Brazil/%'
                or c.timezone in ('America/Sao_Paulo','America/Bahia','America/Fortaleza','America/Recife',
                                  'America/Maceio','America/Belem','America/Araguaina','America/Santarem',
                                  'America/Manaus','America/Cuiaba','America/Campo_Grande','America/Porto_Velho',
                                  'America/Boa_Vista','America/Rio_Branco','America/Eirunepe','America/Noronha')
              then 'br'
              else 'us' end as market
    from ob_campaigns c
    left join ob_campaign_registry r on r.campaign_id = c.id
),
ev as (
  -- aberturas e cliques da janela de 30 dias (as de 7 e 14 estao contidas nela)
  select a.enrollment_id, a.step_id, a.event_type, a.created_at,
         coalesce((a.payload->'open'->>'timestamp')::timestamptz,
                  (a.payload->'click'->>'timestamp')::timestamptz, a.created_at) as ts,
         coalesce(a.payload->'open'->>'userAgent', a.payload->'click'->>'userAgent', '') as ua
    from ob_activities a
   where a.event_type in ('email_opened', 'email_clicked')
     and a.created_at > now() - make_interval(days => 30)
),
reais as (
  -- filtro de robo: 5 minutos depois do envio e user agent diferente de 'Mozilla/5.0'
  select ev.enrollment_id, ev.step_id, ev.event_type, ev.ts,
         (ev.created_at > now() - make_interval(days => 14) and ev.ts > now() - make_interval(days => 14)) as w14,
         (ev.created_at > now() - make_interval(days => 7)  and ev.ts > now() - make_interval(days => 7))  as w7
    from ev
   cross join lateral (
     select min(x.created_at) as sent_at
       from ob_activities x
      where x.enrollment_id = ev.enrollment_id
        and x.step_id = ev.step_id
        and x.event_type = 'email_sent'
   ) s
   where ev.ts - s.sent_at >= interval '5 minutes'
     and ev.ua <> 'Mozilla/5.0'
     and ev.ts > now() - make_interval(days => 30)
),
base as (
  -- exclusoes do motor
  select coalesce(l.people_id::text, l.id::text) as pk, l.id as lead_id, cm.market, r.*
    from reais r
    join ob_enrollments e on e.id = r.enrollment_id
    join ob_leads l on l.id = e.lead_id
    join camp cm on cm.campaign_id = e.campaign_id
   where not coalesce(l.unsubscribed, false)
     and not coalesce(l.hard_bounced, false)
     and not coalesce(l.do_not_contact, false)
     and e.replied_at is null
),
agg as (
  select b.pk,
         max(b.lead_id::text)::uuid as lead_id,
         array_agg(distinct b.lead_id) as lead_ids,
         max(b.ts) as last_signal_at,
         (array_agg(b.market order by b.ts desc, b.market))[1] as market,
         count(*) filter (where b.event_type = 'email_opened')::int as aberturas,
         count(distinct b.ts::date) filter (where b.event_type = 'email_opened')::int as dias,
         count(distinct b.step_id) filter (where b.event_type = 'email_opened')::int as emails,
         bool_or(b.event_type = 'email_clicked') as clicou,
         bool_or(b.event_type = 'email_opened') as abriu,
         bool_or(b.w14) as na_14,
         count(*) filter (where b.w14 and b.event_type = 'email_opened')::int as aberturas_14,
         count(distinct b.ts::date) filter (where b.w14 and b.event_type = 'email_opened')::int as dias_14,
         count(distinct b.step_id) filter (where b.w14 and b.event_type = 'email_opened')::int as emails_14,
         coalesce(bool_or(b.event_type = 'email_clicked') filter (where b.w14), false) as clicou_14,
         coalesce(bool_or(b.event_type = 'email_opened') filter (where b.w14), false) as abriu_14,
         bool_or(b.w7) as na_7,
         count(*) filter (where b.w7 and b.event_type = 'email_opened')::int as aberturas_7,
         count(distinct b.ts::date) filter (where b.w7 and b.event_type = 'email_opened')::int as dias_7,
         count(distinct b.step_id) filter (where b.w7 and b.event_type = 'email_opened')::int as emails_7,
         coalesce(bool_or(b.event_type = 'email_clicked') filter (where b.w7), false) as clicou_7,
         coalesce(bool_or(b.event_type = 'email_opened') filter (where b.w7), false) as abriu_7
    from base b
   group by b.pk
),
li as (
  select coalesce(l.people_id::text, l.id::text) as pk, max(o.connection_accepted_at) as aceito_em
    from li_outbox o
    join ob_enrollments e on e.id = o.ob_enrollment_id
    join ob_leads l on l.id = e.lead_id
   where o.connection_accepted_at > now() - make_interval(days => 30)
   group by 1
),
pontos as (
  -- pts_14d e pts_7d ficam NULOS para quem nao tem evento real naquela janela:
  -- e' o caso em que a consulta da regua nao devolveria a pessoa.
  select a.*,
         (li.pk is not null and a.abriu) as aceitou_li,
         (case when a.aberturas >= 3 then 2 else 0 end)
       + (case when a.dias >= 2 then 1 else 0 end)
       + (case when a.emails >= 2 then 1 else 0 end)
       + (case when a.clicou then 3 else 0 end)
       + (case when li.pk is not null and a.abriu then 2 else 0 end) as pts_30d,
         case when a.na_14 then
           (case when a.aberturas_14 >= 3 then 2 else 0 end)
         + (case when a.dias_14 >= 2 then 1 else 0 end)
         + (case when a.emails_14 >= 2 then 1 else 0 end)
         + (case when a.clicou_14 then 3 else 0 end)
         + (case when li.aceito_em > now() - make_interval(days => 14) and a.abriu_14 then 2 else 0 end)
         end as pts_14d,
         case when a.na_7 then
           (case when a.aberturas_7 >= 3 then 2 else 0 end)
         + (case when a.dias_7 >= 2 then 1 else 0 end)
         + (case when a.emails_7 >= 2 then 1 else 0 end)
         + (case when a.clicou_7 then 3 else 0 end)
         + (case when li.aceito_em > now() - make_interval(days => 7) and a.abriu_7 then 2 else 0 end)
         end as pts_7d
    from agg a
    left join li on li.pk = a.pk
)
select
  p.pk, p.lead_id, l.people_id,
  l.first_name, l.last_name, l.company, l.title, l.email, l.linkedin_url,
  p.pts_7d, p.pts_14d, p.pts_30d,
  fx.faixa,
  p.aberturas, p.dias, p.emails, p.clicou, p.aceitou_li,
  concat_ws(' · ',
    case when p.aberturas > 0 then
      'abriu ' || p.aberturas || '× em ' || p.dias || case when p.dias = 1 then ' dia' else ' dias' end
      || ', ' || p.emails || case when p.emails = 1 then ' e-mail' else ' e-mails' end end,
    case when p.clicou then 'clicou' end,
    case when p.aceitou_li then 'aceitou convite no LinkedIn' end) as motivo,
  p.last_signal_at,
  p.market,
  amb.market_ambiguo,
  pe.country,
  ph.phone,
  case when ph.phone is not null then 'ok'
       when ctl.status = 'pending' then 'pendente'
       when ctl.status in ('not_found', 'no_match') then 'nao_encontrado'
       else 'nao_tentado' end as phone_status,
  case when ent.primeira_entrega_em is null then 'novo' else 'antigo' end as status_lista,
  ent.primeira_entrega_em,
  ent.ultima_entrega_em,
  ent.faixa_ultima_entrega,
  (ent.faixa_ultima_entrega is not null
     and fx.ordem > case ent.faixa_ultima_entrega
                      when 'ligar_urgente' then 4 when 'ligar' then 3 when 'aquecer' then 2 else 1 end) as subiu_de_faixa,
  blk.nota as nota_bloqueio,
  hs.nota as nota_hubspot
from pontos p
join ob_leads l on l.id = p.lead_id
left join people pe on pe.id = l.people_id
cross join lateral (
  select case when p.pts_30d >= 5 then 'ligar_urgente' when p.pts_30d = 4 then 'ligar'
              when p.pts_30d = 3 then 'aquecer' else 'cadencia' end as faixa,
         case when p.pts_30d >= 5 then 4 when p.pts_30d = 4 then 3 when p.pts_30d = 3 then 2 else 1 end as ordem
) fx
cross join lateral (
  -- todos os leads da pessoa: os que tem sinal na janela e os demais leads do mesmo people_id
  select p.lead_ids || coalesce((select array_agg(x.id) from ob_leads x where x.people_id = l.people_id),
                                '{}'::uuid[]) as ids
) fam
cross join lateral (
  -- ambiguo: os leads da pessoa tem matricula em campanhas dos dois mercados
  select count(distinct cm.market) > 1 as market_ambiguo
    from ob_enrollments e2
    join camp cm on cm.campaign_id = e2.campaign_id
   where e2.lead_id = any (fam.ids)
) amb
cross join lateral (
  -- o pk muda de ob_leads.id para people_id quando o enriquecimento cria a pessoa: casa por pk,
  -- por lead e por people_id. Situacao = tentativa mais recente; telefone = reserva mais recente.
  select (array_agg(c.status order by c.attempted_at desc, c.pk))[1] as status,
         (array_agg(ob_clean_phone(c.phone) order by c.attempted_at desc, c.pk)
            filter (where ob_clean_phone(c.phone) is not null))[1] as phone
    from ob_cold_call_phone_enrich c
   where c.pk = p.pk or c.lead_id = any (fam.ids) or c.people_id = l.people_id
) ctl
cross join lateral (
  select coalesce(ob_clean_phone(pe.phones), ctl.phone) as phone
) ph
cross join lateral (
  select min(d.delivered_at) as primeira_entrega_em,
         max(d.delivered_at) as ultima_entrega_em,
         (array_agg(d.faixa order by d.delivered_at desc,
                    case d.faixa when 'ligar_urgente' then 4 when 'ligar' then 3 when 'aquecer' then 2 else 1 end desc,
                    d.id desc))[1] as faixa_ultima_entrega
    from ob_cold_call_deliveries d
   where d.pk = p.pk or d.lead_id = any (fam.ids)
) ent
left join lateral (
  -- casamento canonico (bloqueio-empresas.md, secao 4): dominio do e-mail (certeza) ou, so para
  -- lead sem e-mail, nome normalizado (provavel). norm_name(b.company_name) calculado na hora:
  -- nunca a coluna gerada name_norm, nunca is_blocked().
  select b.company_name || ' · ' || coalesce(b.motivo, 'não informado') || ' · '
         || case x.nivel when 'dominio' then 'domínio do e-mail (certeza)'
                         else 'nome parecido (pode ser homônimo)' end as nota
    from block_company b
   cross join lateral (
     select case
       when nullif(btrim(l.email), '') is not null
            and b.domain_norm is not null
            and norm_domain(split_part(lower(l.email), '@', 2)) = b.domain_norm then 'dominio'
       when nullif(btrim(l.email), '') is null
            and norm_name(b.company_name) is not null
            and norm_name(l.company) = norm_name(b.company_name) then 'nome'
     end as nivel
   ) x
   where b.blocked and x.nivel is not null
   order by (x.nivel = 'dominio') desc, b.created_at, b.id
   limit 1
) blk on true
cross join lateral (
  -- espelho local do HubSpot, tres fontes; nenhuma chamada ao HubSpot
  select nullif(concat_ws(' · ',
    (select 'negócio aberto no HubSpot'
            || case when count(distinct hl.hubspot_deal_id) > 1
                    then ' (' || count(distinct hl.hubspot_deal_id) || ')' else '' end
       from hubspot_contacts hc
       join hubspot_deal_contacts dc on dc.hubspot_contact_id = hc.hubspot_contact_id
       join hubspot_leads hl on hl.hubspot_deal_id = dc.hubspot_deal_id
      where nullif(btrim(l.email), '') is not null
        and lower(btrim(hc.email)) = lower(btrim(l.email))
        and hl.closed_at_hubspot is null
        and not hl.ignored
     having count(*) > 0),
    (select 'passado ao BDR em ' || to_char(max(h.pushed_at) at time zone 'America/Sao_Paulo', 'DD/MM/YYYY')
       from bdr_handoff h
      where h.person_id = l.people_id
     having count(*) > 0),
    (select 'reunião marcada (' || to_char(max(m.meeting_date), 'DD/MM/YYYY') || ')'
       from meeting_requests m
      where m.status = 'booked'
        and nullif(btrim(l.email), '') is not null
        and lower(btrim(m.email)) = lower(btrim(l.email))
     having count(*) > 0)
  ), '') as nota
) hs;

create or replace function public.ob_cold_call_register_delivery(
  p_pks     text[],
  p_batch   text,
  p_formato text,
  p_por     text,
  p_dry_run boolean default true
)
returns jsonb
language plpgsql
security invoker
set search_path to 'public'
as $function$
declare
  v_pks      text[];
  v_atuais   text[];
  v_mapa     jsonb;
  v_batch    text := nullif(btrim(p_batch), '');
  v_formato  text := lower(nullif(btrim(p_formato), ''));
  v_por      text := nullif(btrim(p_por), '');
  v_dry      boolean := coalesce(p_dry_run, true);
  v_now      timestamptz := now();
  v_fila     jsonb;
  v_fora     jsonb;
  v_na_fila  int;
  v_ja       int;
  v_novos    int;
  v_gravados int := 0;
begin
  if v_por is null then
    raise exception 'ob_cold_call_register_delivery: p_por e obrigatorio (nome de quem opera)';
  end if;
  if v_batch is null then
    raise exception 'ob_cold_call_register_delivery: p_batch e obrigatorio (rotulo do lote)';
  end if;
  if v_formato is null or v_formato not in ('csv', 'painel') then
    raise exception 'ob_cold_call_register_delivery: p_formato deve ser csv ou painel';
  end if;

  select array_agg(distinct btrim(x)) into v_pks
    from unnest(p_pks) as x
   where nullif(btrim(x), '') is not null;

  -- lista vazia nunca significa "todos"
  if v_pks is null then
    raise exception 'ob_cold_call_register_delivery: p_pks vazio - informe os pk do lote entregue';
  end if;

  -- o pk recebido e' o de quando a lista foi lida. Se era um ob_leads.id e a pessoa foi criada
  -- depois (enriquecimento), o pk atual e' o people_id: resolve antes de procurar na fila.
  select coalesce(jsonb_agg(jsonb_build_object('orig', x.v, 'atual', coalesce(cur.pk, x.v))), '[]'::jsonb)
    into v_mapa
    from unnest(v_pks) as x(v)
    left join lateral (
      select coalesce(l.people_id::text, l.id::text) as pk
        from ob_leads l
       where l.id = case when x.v ~ '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$' then x.v::uuid end
    ) cur on true;

  select array_agg(distinct m->>'atual') into v_atuais from jsonb_array_elements(v_mapa) m;

  -- uma unica leitura da fila
  select coalesce(jsonb_agg(jsonb_build_object(
           'pk', q.pk, 'lead_id', q.lead_id, 'people_id', q.people_id, 'market', q.market,
           'faixa', q.faixa, 'pts_30d', q.pts_30d, 'had_phone', q.phone is not null)), '[]'::jsonb)
    into v_fila
    from ob_cold_call_queue q
   where q.pk = any (v_atuais);

  v_na_fila := jsonb_array_length(v_fila);

  select coalesce(jsonb_agg(m->>'orig' order by m->>'orig'), '[]'::jsonb) into v_fora
    from jsonb_array_elements(v_mapa) m
   where not exists (select 1 from jsonb_array_elements(v_fila) f where f->>'pk' = m->>'atual');

  -- ja registrado neste lote: pelo pk, pelo lead ou por qualquer lead da mesma pessoa
  select count(*)::int into v_ja
    from jsonb_to_recordset(v_fila) as f(pk text, lead_id uuid, people_id uuid)
   where exists (select 1 from ob_cold_call_deliveries d
                  where d.batch = v_batch
                    and (d.pk = f.pk or d.lead_id = f.lead_id
                         or d.lead_id in (select x.id from ob_leads x where x.people_id = f.people_id)));

  v_novos := v_na_fila - v_ja;

  if not v_dry then
    with ins as (
      insert into ob_cold_call_deliveries
             (pk, lead_id, batch, delivered_at, market, formato, faixa, pts_30d, had_phone, delivered_by)
      select f.pk, f.lead_id, v_batch, v_now, f.market, v_formato, f.faixa, f.pts_30d, f.had_phone, v_por
        from jsonb_to_recordset(v_fila)
             as f(pk text, lead_id uuid, people_id uuid, market text, faixa text, pts_30d int, had_phone boolean)
       where not exists (select 1 from ob_cold_call_deliveries d
                          where d.batch = v_batch
                            and (d.pk = f.pk or d.lead_id = f.lead_id
                                 or d.lead_id in (select x.id from ob_leads x where x.people_id = f.people_id)))
      on conflict (pk, batch) do nothing
      returning 1
    )
    select count(*)::int into v_gravados from ins;
  end if;

  return jsonb_build_object(
    'dry_run',        v_dry,
    'batch',          v_batch,
    'formato',        v_formato,
    'por',            v_por,
    'solicitados',    cardinality(v_pks),
    'na_fila',        v_na_fila,
    'ja_registrados', v_ja,
    'a_registrar',    v_novos,
    'registrados',    v_gravados,
    'fora_da_fila',   v_fora,
    'delivered_at',   case when v_dry then null else v_now end
  );
end
$function$;
