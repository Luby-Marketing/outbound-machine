-- Cold call: marca de nao-ligar na lista (decisao do dono em 14/10/2026: "mostrar").
-- * ob_cold_call_queue ganha a coluna phone_dnc NO FIM (create or replace view so aceita colunas
--   novas no fim; as outras ficam iguais as da 006, byte a byte): true = o numero mostrado esta na
--   lista de nao-ligar do Apollo; false = nao esta; nulo = nao se sabe (numero de outra origem ou
--   anterior a 017). A skill leva o aviso para a coluna atencao da planilha.
-- * ob_cold_call_phone_apply (corpo da 017): a marca so e' gravada quando o numero do Apollo e' o
--   que entra na lista (gravado em people ou na reserva); com people_ja_tinha, fica nula.
-- A regua nao muda. Rollback: reaplicar a view da 006 (sem a coluna: drop + create, porque
-- create or replace nao remove coluna) e o bloco de ob_cold_call_phone_apply da 017.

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
  hs.nota as nota_hubspot,
  -- 018: o numero mostrado esta na lista de nao-ligar do Apollo (true), nao esta (false) ou nao se sabe (nulo)
  ctl.phone_dnc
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
            filter (where ob_clean_phone(c.phone) is not null))[1] as phone,
         (array_agg(c.phone_dnc order by c.attempted_at desc, c.pk)
            filter (where c.phone_dnc is not null))[1] as phone_dnc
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

create or replace function public.ob_cold_call_phone_apply(
  p_rows    jsonb,
  p_dry_run boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_dry     boolean := coalesce(p_dry_run, true);
  r         jsonb;
  i         integer := -1;
  v_evento  text;
  v_status  text;
  v_lead    uuid;
  v_people  uuid;
  v_pk      text;
  v_ctl     public.ob_cold_call_phone_enrich%rowtype;
  v_achou   boolean;
  v_apollo  text;
  v_best    jsonb;
  v_phone   text;
  v_tipo    text;
  v_dnc     boolean;
  v_reserva text;
  v_n       integer;
  v_res     text;
  -- contadores
  n_tent int := 0; n_hook int := 0; n_people int := 0; n_ja_tinha int := 0; n_reserva int := 0;
  n_sem_tel int := 0; n_ja_resolvido int := 0; n_desconhecido int := 0;
  v_resultados jsonb := '[]'::jsonb;
  v_erros      jsonb := '[]'::jsonb;
begin
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'ob_cold_call_phone_apply: p_rows deve ser um array jsonb';
  end if;

  for r in select * from jsonb_array_elements(p_rows) loop
    i := i + 1;
  begin
    v_evento := r->>'evento';

    ------------------------------------------------------------------ TENTATIVA
    if v_evento = 'tentativa' then
      v_status := r->>'status';
      if v_status is null or v_status not in ('pending', 'found', 'no_match', 'not_found', 'error') then
        v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'status_invalido');
        continue;
      end if;
      v_lead := (r->>'lead_id')::uuid;
      select l.people_id into v_people from ob_leads l where l.id = v_lead;
      if not found then
        v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'lead_inexistente');
        continue;
      end if;
      v_pk := coalesce(v_people::text, v_lead::text);

      -- a linha de controle da pessoa, se houver: pelo pk atual, pelo lead, ou por qualquer lead
      -- do mesmo people_id
      select c.* into v_ctl
        from ob_cold_call_phone_enrich c
       where c.pk = v_pk
          or c.lead_id = v_lead
          or (v_people is not null
              and (c.people_id = v_people
                   or c.lead_id in (select x.id from ob_leads x where x.people_id = v_people)))
       order by (c.pk = v_pk) desc, c.attempted_at desc
       limit 1
       for update;
      v_achou := found;

      n_tent := n_tent + 1;
      if not v_dry then
        if not v_achou then
          insert into ob_cold_call_phone_enrich
                 (pk, lead_id, people_id, apollo_person_id, apollo_request_id, status,
                  attempted_at, resolved_at, attempts, credits_est, error_reason)
          values (v_pk, v_lead, v_people,
                  nullif(btrim(r->>'apollo_person_id'), ''), nullif(btrim(r->>'apollo_request_id'), ''),
                  v_status, now(), case when v_status = 'pending' then null else now() end, 1,
                  greatest(coalesce((r->>'credits_est')::int, 0), 0),
                  case when v_status = 'error' then coalesce(nullif(btrim(r->>'error_reason'), ''), 'nao_informado') end);
        else
          update ob_cold_call_phone_enrich c
             set pk                = v_pk,
                 lead_id           = v_lead,
                 people_id         = coalesce(v_people, c.people_id),
                 apollo_person_id  = nullif(btrim(r->>'apollo_person_id'), ''),
                 apollo_request_id = nullif(btrim(r->>'apollo_request_id'), ''),
                 status            = v_status,
                 attempted_at      = now(),
                 resolved_at       = case when v_status = 'pending' then null else now() end,
                 -- a marca "em voo" (antes da chamada ao Apollo) e a tentativa que a fecha sao uma
                 -- tentativa so
                 attempts          = c.attempts + case when c.error_reason = 'apollo_em_voo' then 0 else 1 end,
                 credits_est       = c.credits_est + greatest(coalesce((r->>'credits_est')::int, 0), 0),
                 error_reason      = case when v_status = 'error'
                                          then coalesce(nullif(btrim(r->>'error_reason'), ''), 'nao_informado') end
           where c.pk = v_ctl.pk;
        end if;
      end if;
      v_resultados := v_resultados || jsonb_build_object('indice', i,
                        'resultado', case when v_achou then 'tentativa_atualizada' else 'tentativa_criada' end);
      continue;
    end if;

    ------------------------------------------------------------------ WEBHOOK
    if v_evento = 'webhook' then
      v_apollo := nullif(btrim(r->>'apollo_person_id'), '');
      if v_apollo is null then
        v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'sem_apollo_person_id');
        continue;
      end if;
      n_hook := n_hook + 1;

      -- melhor numero: valido; FORA da lista de nao-ligar; celular > direto > outros > central;
      -- confianca; posicao. Numero marcado como invalido nao entra. A marca de nao-ligar vem antes do
      -- tipo (achado M4 do review): um direto limpo ganha de um celular na lista.
      select n into v_best
        from jsonb_array_elements(case when jsonb_typeof(r->'phone_numbers') = 'array'
                                       then r->'phone_numbers' else '[]'::jsonb end) as n
       where jsonb_typeof(n) = 'object'
         and ob_clean_phone(coalesce(nullif(btrim(n->>'sanitized_number'), ''), n->>'raw_number')) is not null
         and coalesce(n->>'status_cd', '') not ilike '%invalid%'
       order by (n->>'status_cd' = 'valid_number') desc nulls last,
                -- dnc_status_cd do Apollo: 'found' = na lista de nao-ligar; 'not_found' e 'pending' nao
                (lower(coalesce(n->>'dnc_status_cd', '')) = 'found'),
                case lower(coalesce(n->>'type_cd', ''))
                  when 'mobile' then 0 when 'work_direct' then 1 when 'direct' then 1
                  when 'work_hq' then 3 when 'hq' then 3 else 2 end,
                case lower(coalesce(n->>'confidence_cd', '')) when 'high' then 0 when 'medium' then 1 else 2 end,
                coalesce((n->>'position')::int, 999)
       limit 1;
      v_phone := ob_clean_phone(coalesce(nullif(btrim(v_best->>'sanitized_number'), ''), v_best->>'raw_number'));
      v_tipo  := lower(nullif(btrim(v_best->>'type_cd'), ''));
      v_dnc   := case when v_phone is null then null
                      else lower(coalesce(v_best->>'dnc_status_cd', '')) = 'found' end;

      v_achou := false;
      for v_ctl in
        select c.* from ob_cold_call_phone_enrich c
         where c.apollo_person_id = v_apollo
         order by c.attempted_at desc
         for update
      loop
        v_achou := true;

        -- reentrega: a tentativa ja foi fechada, nada muda
        if v_ctl.status <> 'pending' then
          n_ja_resolvido := n_ja_resolvido + 1;
          v_resultados := v_resultados || jsonb_build_object('indice', i, 'resultado', 'ja_resolvido');
          continue;
        end if;

        v_people := coalesce(v_ctl.people_id, (select l.people_id from ob_leads l where l.id = v_ctl.lead_id));
        v_reserva := null;

        if v_phone is null then
          n_sem_tel := n_sem_tel + 1;
          v_res := 'sem_telefone';
        elsif v_people is not null and exists (select 1 from people p where p.id = v_people) then
          -- nunca sobrescreve: so grava quando o campo esta vazio
          if v_dry then
            select count(*)::int into v_n from people p
             where p.id = v_people and nullif(btrim(p.phones), '') is null;
          else
            update people p set phones = v_phone
             where p.id = v_people and nullif(btrim(p.phones), '') is null;
            get diagnostics v_n = row_count;
          end if;
          if v_n > 0 then n_people := n_people + 1; v_res := 'gravado_people';
          else n_ja_tinha := n_ja_tinha + 1; v_res := 'people_ja_tinha'; end if;
        else
          -- sem people (a criacao falhou ou nao houve empresa): guarda na reserva, que a view le
          v_reserva := v_phone;
          n_reserva := n_reserva + 1;
          v_res := 'reserva';
        end if;

        if not v_dry then
          update ob_cold_call_phone_enrich c
             set status       = case when v_phone is null then 'not_found' else 'found' end,
                 resolved_at  = now(),
                 people_id    = coalesce(v_people, c.people_id),
                 pk           = case when v_people is not null
                                      and not exists (select 1 from ob_cold_call_phone_enrich o
                                                       where o.pk = v_people::text and o.pk <> c.pk)
                                     then v_people::text else c.pk end,
                 phone        = coalesce(v_reserva, c.phone),
                 -- a marca so vale para o numero que entrou na lista (gravado em people ou na reserva);
                 -- se a pessoa ja tinha outro telefone, a marca do numero do Apollo nao se aplica a ele
                 phone_dnc    = case when v_res in ('gravado_people', 'reserva') then v_dnc end,
                 credits_est  = c.credits_est + case when v_tipo = 'mobile' then 8 else 0 end,
                 error_reason = null
           where c.pk = v_ctl.pk;
        end if;
        v_resultados := v_resultados || jsonb_build_object('indice', i, 'resultado', v_res);
      end loop;

      if not v_achou then
        n_desconhecido := n_desconhecido + 1;
        v_resultados := v_resultados || jsonb_build_object('indice', i, 'resultado', 'desconhecido');
      end if;
      continue;
    end if;

    v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'evento_invalido');
  exception when others then
    -- uma linha problematica nao derruba o lote; o motivo volta para quem chamou
    v_erros := v_erros || jsonb_build_object('indice', i, 'erro', SQLERRM);
  end;
  end loop;

  return jsonb_build_object(
    'dry_run',         v_dry,
    'tentativas',      n_tent,
    'webhooks',        n_hook,
    'gravados_people', n_people,
    'people_ja_tinha', n_ja_tinha,
    'reservas',        n_reserva,
    'sem_telefone',    n_sem_tel,
    'ja_resolvidos',   n_ja_resolvido,
    'desconhecidos',   n_desconhecido,
    'resultados',      v_resultados,
    'erros',           v_erros);
end
$function$;

comment on function public.ob_cold_call_phone_apply(jsonb, boolean) is
  'Cold call: unico escritor de ob_cold_call_phone_enrich e de people.phones nesta feature. evento tentativa (pending/found/no_match/not_found/error) ou webhook (apollo_person_id + phone_numbers do Apollo). Nunca sobrescreve people.phones; sem people, guarda na reserva. Reentrega nao muda nada. dry_run verdadeiro por padrao. Nunca devolve telefone. So service_role.';
