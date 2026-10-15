-- =============================================================================
-- Testes da fila de cold call  |  tarefa 1.0 (prd-cold-call)
--   view ob_cold_call_queue · ob_clean_phone · ob_cold_call_register_delivery
--   tabelas ob_cold_call_phone_enrich e ob_cold_call_deliveries
--
-- Roda no proprio banco (nao ha runner local). Projeto pbvjsixlqnuzcnqahbxu, via execute_sql.
-- Sao QUATRO blocos independentes: colar um de cada vez.
--   BLOCO 1 - equivalencia com a regua nas tres janelas        (so leitura)
--   BLOCO 2 - assercoes da view, do telefone e da seguranca    (so leitura)
--   BLOCO 3 - testes que gravam, todos desfeitos no fim        (subtransacao com rollback)
--   BLOCO 4 - medicao de tempo da leitura completa             (so leitura)
--
-- Notas de quem escreve teste aqui:
--  * Os blocos 1 e 2 devolvem contagens: 0 = passou.
--  * O bloco 3 monta os casos em cima de pessoas REAIS da fila, escolhidas na hora (ordem de pk),
--    e desfaz tudo com uma excecao proposital ('CC_ROLLBACK'). Os resultados sobrevivem porque
--    ficam numa variavel plpgsql, que a subtransacao nao desfaz. A ultima linha (110) prova que
--    nao sobrou residuo.
--  * O bloco 3 NAO supoe as tabelas de apoio vazias (desde a 4.0 o controle de telefone tem linhas
--    reais; a primeira entrega registrada enche ob_cold_call_deliveries). Os casos saem so de quem
--    nao tem linha de controle nem entrega (_s0, casando como a view casa); as contagens "ninguem
--    mais mudou" comparam com a foto da fila inteira tirada antes (_sall); e o 110 compara as duas
--    tabelas de apoio com uma impressao digital (linhas + md5) tirada antes do bloco (_cc_fp).
--    Uma escrita real concorrente nessas tabelas durante a rodada faz o 110 falhar: rodar de novo.
--  * O bloco 3 faz UM update numa linha real de ob_leads (email = null), para exercitar o
--    casamento de bloqueio por nome - que so vale para lead sem e-mail, e nenhum lead da fila
--    esta nessa situacao. E' o ultimo passo antes do rollback, e e' desfeito com o resto.
--  * O bloco 3 tambem INSERE (nunca altera) duas linhas em li_outbox e uma em ob_campaign_registry,
--    para exercitar o aceite de LinkedIn e o mercado br/ambiguo, que hoje tem incidencia zero na
--    fila. Sao linhas novas, invisiveis para o motor enquanto a transacao esta aberta, e desfeitas.
--  * Nao ha hoje, na fila, pessoa com dois leads no mesmo people_id: o casamento de entrega e de
--    controle pelo "lead irmao" (006) NAO tem caso de teste. Criar quando existir.
--  * Diferenca de timestamptz vira texto como '2 days', nao '48:00:00': compare em horas.
--  * A 112 (bloco 2, tarefa 7.0) repete a expressao da trava mesma_empresa da view: pega a falta ou a troca
--    da trava nas colunas de setor e funcionarios, mas nao um erro que esteja nas duas copias (D37).
--  * A regua usa ts::date, que depende do fuso da sessao. O banco roda em UTC; a view e a
--    consulta de referencia usam a mesma expressao, entao o bloco 1 vale em qualquer fuso.
-- =============================================================================


-- =============================================================================
-- BLOCO 1 - equivalencia com a regua (secao 7 de regra-cold-call-sinais-engajamento.md, literal)
-- Esperado: dif_pontos_ou_conjunto = 0 e dif_componentes_30 = 0; contagens iguais par a par.
-- pts_7d / pts_14d nulos na view = a consulta da regua nao devolve a pessoa naquela janela.
-- =============================================================================
with j as (select unnest(array[7,14,30]) janela),
s as (
  select enrollment_id, step_id, min(created_at) sent_at
  from ob_activities where event_type = 'email_sent' group by 1, 2
),
ev as (
  select j.janela, a.enrollment_id, a.step_id, a.event_type,
    coalesce((a.payload->'open'->>'timestamp')::timestamptz,
             (a.payload->'click'->>'timestamp')::timestamptz, a.created_at) ts,
    coalesce(a.payload->'open'->>'userAgent', a.payload->'click'->>'userAgent', '') ua,
    s.sent_at
  from j cross join ob_activities a
  join s using (enrollment_id, step_id)
  where a.event_type in ('email_opened', 'email_clicked')
    and a.created_at > now() - make_interval(days => j.janela)
),
reais as (
  select * from ev
  where ts - sent_at >= interval '5 minutes'
    and ua <> 'Mozilla/5.0'
    and ts > now() - make_interval(days => janela)
),
base as (
  select coalesce(l.people_id::text, l.id::text) pk, l.id lead_id, r.*
  from reais r
  join ob_enrollments e on e.id = r.enrollment_id
  join ob_leads l on l.id = e.lead_id
  where not coalesce(l.unsubscribed, false)
    and not coalesce(l.hard_bounced, false)
    and not coalesce(l.do_not_contact, false)
    and e.replied_at is null
),
agg as (
  select janela, pk, max(lead_id::text) lead_id,
    count(*) filter (where event_type = 'email_opened') aberturas,
    count(distinct ts::date) filter (where event_type = 'email_opened') dias,
    count(distinct step_id) filter (where event_type = 'email_opened') emails,
    bool_or(event_type = 'email_clicked') clicou,
    bool_or(event_type = 'email_opened') abriu
  from base group by janela, pk
),
li as (
  select distinct j.janela, coalesce(l.people_id::text, l.id::text) pk
  from j cross join li_outbox o
  join ob_enrollments e on e.id = o.ob_enrollment_id
  join ob_leads l on l.id = e.lead_id
  where o.connection_accepted_at > now() - make_interval(days => j.janela)
),
regua as (
  select a.janela, a.pk, a.lead_id, a.aberturas, a.dias, a.emails, a.clicou,
    (li.pk is not null and a.abriu) aceitou_li,
    (case when aberturas >= 3 then 2 else 0 end)
  + (case when dias >= 2 then 1 else 0 end)
  + (case when emails >= 2 then 1 else 0 end)
  + (case when clicou then 3 else 0 end)
  + (case when li.pk is not null and a.abriu then 2 else 0 end) pts
  from agg a left join li using (janela, pk)
),
v as materialized (select * from ob_cold_call_queue),
visao as (
  select 7 janela, pk, pts_7d pts from v where pts_7d is not null
  union all select 14, pk, pts_14d from v where pts_14d is not null
  union all select 30, pk, pts_30d from v
),
dif as (
  select coalesce(r.janela, x.janela) janela, coalesce(r.pk, x.pk) pk, r.pts pts_regua, x.pts pts_view,
         case when x.pk is null then 'so_na_regua' when r.pk is null then 'so_na_view' else 'pontos_diferentes' end tipo
  from regua r full join visao x on x.janela = r.janela and x.pk = r.pk
  where r.pk is null or x.pk is null or r.pts <> x.pts
),
dif30 as (  -- componentes, lead e faixa da janela de 30
  select r.pk from regua r join v on v.pk = r.pk
  where r.janela = 30 and (r.lead_id::uuid <> v.lead_id or r.aberturas <> v.aberturas or r.dias <> v.dias
     or r.emails <> v.emails or r.clicou <> v.clicou or r.aceitou_li <> v.aceitou_li
     or v.faixa <> case when r.pts >= 5 then 'ligar_urgente' when r.pts = 4 then 'ligar' when r.pts = 3 then 'aquecer' else 'cadencia' end)
)
select 'RESUMO' k,
  (select count(*) from dif) dif_pontos_ou_conjunto,
  (select count(*) from dif30) dif_componentes_30,
  (select count(*) from regua where janela=7) regua_7, (select count(*) from v where pts_7d is not null) view_7,
  (select count(*) from regua where janela=14) regua_14, (select count(*) from v where pts_14d is not null) view_14,
  (select count(*) from regua where janela=30) regua_30, (select count(*) from v) view_30;


-- =============================================================================
-- BLOCO 2 - assercoes somente leitura. violacoes = 0 quando passa.
-- =============================================================================
with v as materialized (select * from ob_cold_call_queue),
ev as materialized (   -- eventos de 30 dias das pessoas da fila, escritos sem reaproveitar a view
  select coalesce(l.people_id::text, l.id::text) as pk, e.replied_at,
         (coalesce(l.unsubscribed,false) or coalesce(l.hard_bounced,false) or coalesce(l.do_not_contact,false)) as lead_excluido,
         coalesce((a.payload->'open'->>'timestamp')::timestamptz,
                  (a.payload->'click'->>'timestamp')::timestamptz, a.created_at) as ts,
         coalesce(a.payload->'open'->>'userAgent', a.payload->'click'->>'userAgent', '') as ua,
         (select min(s.created_at) from ob_activities s
           where s.enrollment_id = a.enrollment_id and s.step_id = a.step_id and s.event_type = 'email_sent') as sent_at
    from ob_activities a
    join ob_enrollments e on e.id = a.enrollment_id
    join ob_leads l on l.id = e.lead_id
   where a.event_type in ('email_opened','email_clicked')
     and a.created_at > now() - interval '30 days'
     and coalesce(l.people_id::text, l.id::text) in (select pk from v)
),
humano as (select * from ev where ts - sent_at >= interval '5 minutes' and ua <> 'Mozilla/5.0' and ts > now() - interval '30 days')
select * from (
  select 4 n, 'robo: ninguem entra so com evento a menos de 5 min do envio ou com UA Mozilla/5.0' teste,
         (select count(*) from v where not exists (select 1 from humano h where h.pk = v.pk)) violacoes
  union all select 5, 'exclusoes: nenhum lead unsubscribed / hard_bounced / do_not_contact',
         (select count(*) from v join ob_leads l on l.id = v.lead_id
           where coalesce(l.unsubscribed,false) or coalesce(l.hard_bounced,false) or coalesce(l.do_not_contact,false))
  union all select 6, 'exclusoes: ninguem entra so por matricula respondida ou por lead excluido',
         (select count(*) from v where not exists (select 1 from humano h where h.pk = v.pk and h.replied_at is null and not h.lead_excluido))
  union all select 7, 'pk unico', (select count(*) from (select pk from v group by pk having count(*) > 1) d)
  union all select 8, 'pk = people_id, ou lead_id se nulo',
         (select count(*) from v where pk is distinct from coalesce(people_id::text, lead_id::text))
  union all select 9, 'market sempre br ou us', (select count(*) from v where market is null or market not in ('br','us'))
  union all select 10, 'market_ambiguo nunca nulo', (select count(*) from v where market_ambiguo is null)
  union all select 11, 'faixa coerente com pts_30d',
         (select count(*) from v where faixa is distinct from case when pts_30d >= 5 then 'ligar_urgente' when pts_30d = 4 then 'ligar' when pts_30d = 3 then 'aquecer' else 'cadencia' end)
  union all select 12, 'pts_7d <= pts_14d <= pts_30d',
         (select count(*) from v where coalesce(pts_7d,0) > coalesce(pts_14d,0) or coalesce(pts_14d,0) > pts_30d or pts_30d is null)
  union all select 13, 'janelas aninhadas: quem pontua em 7 pontua em 14',
         (select count(*) from v where pts_7d is not null and pts_14d is null)
  union all select 14, 'telefone limpo: sem apostrofo inicial, sem espaco nas pontas, nunca vazio',
         (select count(*) from v where phone is not null and (phone ~ '^[\s'']' or phone ~ '\s$' or phone = ''))
  union all select 15, 'phone_status nos quatro valores e coerente com phone',
         (select count(*) from v where phone_status not in ('ok','pendente','nao_encontrado','nao_tentado')
             or (phone is not null) <> (phone_status = 'ok'))
  union all select 16, 'status_lista coerente com as datas de entrega',
         (select count(*) from v where status_lista not in ('novo','antigo')
             or (status_lista = 'novo') <> (primeira_entrega_em is null)
             or (status_lista = 'novo') <> (ultima_entrega_em is null)
             or (status_lista = 'novo') <> (faixa_ultima_entrega is null))
  union all select 17, 'subiu_de_faixa nunca nulo e so para antigo',
         (select count(*) from v where subiu_de_faixa is null or (subiu_de_faixa and status_lista <> 'antigo'))
  union all select 18, 'motivo preenchido e last_signal_at dentro de 30 dias',
         (select count(*) from v where coalesce(motivo,'') = '' or last_signal_at is null or last_signal_at <= now() - interval '30 days')
  union all select 19, 'ob_clean_phone: apostrofo inicial removido',
         (select count(*) from (values ('''+5511999990000','+5511999990000'), ('  ''''+1 (555) 010-0000  ','+1 (555) 010-0000'),
                                       ('+55 11 99999-0000','+55 11 99999-0000'), (E'\t''11 3333-4444\n','11 3333-4444')) t(e, s)
           where ob_clean_phone(e) is distinct from s)
  union all select 20, 'ob_clean_phone: vazio vira nulo',
         (select count(*) from (values (''), ('   '), (''''), (' '' '), (null)) t(e) where ob_clean_phone(e) is not null)
  union all select 21, 'seguranca: view com security_invoker=true',
         (select count(*) from pg_class where oid = 'public.ob_cold_call_queue'::regclass
           and not coalesce(reloptions, '{}') @> array['security_invoker=true'])
  union all select 22, 'seguranca: RLS ligada e sem policies nas duas tabelas',
         (select count(*) from pg_class c where c.oid in ('public.ob_cold_call_phone_enrich'::regclass, 'public.ob_cold_call_deliveries'::regclass)
           and (not c.relrowsecurity or exists (select 1 from pg_policy p where p.polrelid = c.oid)))
  union all select 23, 'seguranca: anon/authenticated sem nenhum privilegio na view e nas tabelas',
         (select count(*) from unnest(array['anon','authenticated']) r,
                 unnest(array['public.ob_cold_call_queue','public.ob_cold_call_phone_enrich','public.ob_cold_call_deliveries']) o,
                 unnest(array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
           where has_table_privilege(r, o, p))
  union all select 24, 'seguranca: anon/authenticated sem execute nas funcoes',
         (select count(*) from unnest(array['anon','authenticated']) r,
                 unnest(array['public.ob_clean_phone(text)','public.ob_cold_call_register_delivery(text[],text,text,text,boolean)']) f
           where has_function_privilege(r, f, 'EXECUTE'))
  union all select 25, 'seguranca: service_role le a fila e so insere/le o registro de entrega',
         (select (not has_table_privilege('service_role','public.ob_cold_call_queue','SELECT'))::int
               + has_table_privilege('service_role','public.ob_cold_call_queue','INSERT')::int
               + has_table_privilege('service_role','public.ob_cold_call_deliveries','UPDATE')::int
               + has_table_privilege('service_role','public.ob_cold_call_deliveries','DELETE')::int
               + (not has_table_privilege('service_role','public.ob_cold_call_deliveries','INSERT'))::int)
  union all select 26, 'sem FK das tabelas novas para tabelas existentes',
         (select count(*) from pg_constraint where contype = 'f'
           and conrelid in ('public.ob_cold_call_phone_enrich'::regclass, 'public.ob_cold_call_deliveries'::regclass))
  union all select 27, 'mercado: nenhuma campanha cai no "senao us" com fuso desconhecido',
         (select count(*) from ob_campaigns c left join ob_campaign_registry r on r.campaign_id = c.id
           where (r.id is null or lower(r.market) not in ('br','us') or r.market is null)
             and not (c.timezone like 'Brazil/%' or c.timezone like 'US/%'
                   or c.timezone in ('America/Sao_Paulo','America/Bahia','America/Fortaleza','America/Recife',
                                     'America/Maceio','America/Belem','America/Araguaina','America/Santarem',
                                     'America/Manaus','America/Cuiaba','America/Campo_Grande','America/Porto_Velho',
                                     'America/Boa_Vista','America/Rio_Branco','America/Eirunepe','America/Noronha',
                                     'America/New_York','America/Chicago','America/Denver','America/Los_Angeles',
                                     'America/Phoenix','America/Anchorage','Pacific/Honolulu')))
  -- 111 e 112 (tarefa 7.0, migracao 021): numerados depois do 110 do bloco 3 para nao colidir com ele.
  union all select 111, 'colunas da view: as 37 do contrato, nesta ordem e com estes tipos (021)',
         (select (coalesce(string_agg(attname || ':' || format_type(atttypid, atttypmod), ',' order by attnum), '')
                  <> 'pk:text,lead_id:uuid,people_id:uuid,first_name:text,last_name:text,company:text,title:text,'
                  || 'email:text,linkedin_url:text,pts_7d:integer,pts_14d:integer,pts_30d:integer,faixa:text,'
                  || 'aberturas:integer,dias:integer,emails:integer,clicou:boolean,aceitou_li:boolean,motivo:text,'
                  || 'last_signal_at:timestamp with time zone,market:text,market_ambiguo:boolean,country:text,'
                  || 'phone:text,phone_status:text,status_lista:text,primeira_entrega_em:timestamp with time zone,'
                  || 'ultima_entrega_em:timestamp with time zone,faixa_ultima_entrega:text,subiu_de_faixa:boolean,'
                  || 'nota_bloqueio:text,nota_hubspot:text,phone_dnc:boolean,company_domain:text,'
                  || 'company_linkedin_url:text,company_industry:text,company_headcount:integer')::int
            from pg_attribute where attrelid = 'public.ob_cold_call_queue'::regclass and attnum > 0 and not attisdropped)
  union all select 112, 'setor e funcionarios da empresa: so do cadastro da mesma empresa do lead, e iguais a ele (D37)',
         (select count(*) from v join ob_leads l on l.id = v.lead_id
            left join people pe on pe.id = l.people_id left join targets t on t.id = pe.company_id
           cross join lateral (select t.id is not null
                                      and (norm_name(t.name) = norm_name(l.company)
                                           or coalesce(ob_norm_domain(t.domain), ob_norm_domain(t.url))
                                              in (ob_norm_domain(l.variables->>'domain'),
                                                  nullif(split_part(ob_norm_email(l.email), '@', 2), ''))) as mesma) m
           where v.company_industry is distinct from case when m.mesma then nullif(btrim(t.industry), '') end
              or v.company_headcount is distinct from case when m.mesma then t.headcount end)
) t order by n;


-- =============================================================================
-- BLOCO 3 - testes que gravam. Tudo dentro de um bloco desfeito no fim.
-- Saida: uma linha por teste, com OK / FALHOU. A linha 110 prova o rollback.
-- =============================================================================
create temp table if not exists _cc_rep (n int, teste text, resultado text);
truncate _cc_rep;

create or replace function pg_temp.cc(p_n int, p_teste text, p_obtido text, p_esperado text)
returns jsonb language sql as $f$
  select jsonb_build_array(jsonb_build_object('n', p_n, 'teste', p_teste, 'resultado',
    case when p_obtido is not distinct from p_esperado then 'OK - ' || coalesce(p_obtido, 'null')
         else 'FALHOU - esperado ' || coalesce(p_esperado, 'null') || ', veio ' || coalesce(p_obtido, 'null') end));
$f$;

-- impressao digital (linhas + md5) das duas tabelas de apoio e de quem esta na fila sem e-mail,
-- tirada ANTES do bloco: o 110 compara com ela, e nao com zero (as tabelas tem linhas reais)
create or replace function pg_temp.cc_fp()
returns table (alvo text, linhas bigint, impressao text) language sql as $f$
  select 'ob_cold_call_phone_enrich', count(*), md5(coalesce(string_agg(t::text, '|' order by t::text), ''))
    from ob_cold_call_phone_enrich t
  union all
  select 'ob_cold_call_deliveries', count(*), md5(coalesce(string_agg(t::text, '|' order by t::text), ''))
    from ob_cold_call_deliveries t
  union all
  select 'fila sem e-mail', count(*), md5(coalesce(string_agg(q.pk, '|' order by q.pk), ''))
    from ob_cold_call_queue q where q.email is null;
$f$;
create temp table if not exists _cc_fp (alvo text, linhas bigint, impressao text);
truncate _cc_fp;
insert into _cc_fp select * from pg_temp.cc_fp();

do $t$
declare
  res   jsonb := '[]'::jsonb;
  u     text[] := '{}';
  s     text[];  p1 text;
  b     text[];  bd text[];  comp4 text;
  h     text[];  h1 text;  h1_tem_people boolean;  v_esp text;  v_op text;
  l     text[];  c1 text;  d5 text;
  r     text[];
  pp    text;                                   -- pessoa com people_id e sem telefone
  g1    text;  g2 text;  v_enr uuid;  v_enr2 uuid;   -- LinkedIn
  v_camp uuid;                                  -- campanha marcada como br
  rp    text;  rp_lead text;  r6 text;          -- RPC: pk antigo e duplicidade por lead
  j     jsonb;
  v_n   int;  v_i int;
  v_role text;  v_obj text;
begin
  begin
    -- _sall: a fila inteira antes dos casos (base das contagens "ninguem mais mudou").
    -- _s0: so quem NAO tem linha real de controle de telefone nem entrega registrada, casando como a
    -- view casa (pk, qualquer lead da pessoa e, no controle, people_id). Os casos saem daqui: inserir
    -- controle ou entrega com o pk de quem ja tem linha bate na chave (23505) ou herda o estado real.
    create temp table _sall as select * from ob_cold_call_queue;
    create temp table _s0 as
      select q.* from _sall q
       where not exists (select 1 from ob_cold_call_phone_enrich c
                          where c.pk = q.pk or c.people_id = q.people_id or c.lead_id = q.lead_id
                             or c.lead_id in (select x.id from ob_leads x where x.people_id = q.people_id))
         and not exists (select 1 from ob_cold_call_deliveries d
                          where d.pk = q.pk or d.lead_id = q.lead_id
                             or d.lead_id in (select x.id from ob_leads x where x.people_id = q.people_id));

    -- ---------- casos: telefone ----------
    select pk into pp from _s0
     where people_id is not null and phone is null and nota_hubspot is null and nota_bloqueio is null order by pk limit 1;
    u := u || coalesce(pp, 'zz-sem-caso');
    select array_agg(pk order by pk) into s from (
      select pk from _s0 where phone is null and nota_hubspot is null and nota_bloqueio is null and pk <> all (u)
       order by pk limit 8) q;
    select pk into p1 from _s0 where phone is not null order by pk limit 1;
    u := u || s || p1;
    insert into ob_cold_call_phone_enrich (pk, lead_id, status, phone)
    select x.pk, (select q.lead_id from _s0 q where q.pk = x.ref), x.status, x.phone
      from (values (s[1], s[1], 'pending', null::text), (s[2], s[2], 'not_found', null), (s[3], s[3], 'no_match', null),
                   (s[4], s[4], 'error', null), (s[5], s[5], 'found', E' ''+1 (555) 010-0000 '),
                   ('zz-pk-antigo-fone', s[6], 'pending', null), (p1, p1, 'not_found', null),
                   (s[8], s[8], 'found', null)) as x(pk, ref, status, phone);
    -- tentativa nova (pending) depois de um telefone de reserva ja guardado: o telefone nao some
    update ob_cold_call_phone_enrich set attempted_at = now() - interval '24 hours' where pk = s[5];
    insert into ob_cold_call_phone_enrich (pk, lead_id, status)
    select 'zz-pk-fone-2', q.lead_id, 'pending' from _s0 q where q.pk = s[5];
    -- controle que so conhece o people_id
    insert into ob_cold_call_phone_enrich (pk, people_id, status)
    select 'zz-pk-so-people', q.people_id, 'pending' from _s0 q where q.pk = pp;

    -- ---------- casos: aceite de LinkedIn (li_outbox) ----------
    -- g1: abriu nos ultimos 7 dias e nunca clicou; aceite ha 10 dias => +2 em 30 e 14, nada em 7
    select q.pk, e.id into g1, v_enr
      from _s0 q join ob_enrollments e on e.lead_id = q.lead_id
     where not q.clicou and q.pts_7d is not null and not q.aceitou_li and q.pk <> all (u)
       and not exists (select 1 from li_outbox o where o.ob_enrollment_id = e.id)
     order by (e.status = 'completed') desc, q.pk, e.id limit 1;
    u := u || coalesce(g1, 'zz-sem-caso');
    -- g2: so clicou (nenhuma abertura real); aceite nao soma sem abertura
    select q.pk, e.id into g2, v_enr2
      from _s0 q join ob_enrollments e on e.lead_id = q.lead_id
     where q.aberturas = 0 and not q.aceitou_li and q.pk <> all (u)
       and not exists (select 1 from li_outbox o where o.ob_enrollment_id = e.id)
     order by (e.status = 'completed') desc, q.pk, e.id limit 1;
    u := u || coalesce(g2, 'zz-sem-caso');
    insert into li_outbox (ob_enrollment_id, status, linkedin_url, connection_accepted_at)
    select x.enr, 'li_completed', 'zz-teste-cold-call', now() - make_interval(days => x.dias)
      from (values (v_enr, 10), (v_enr2, 2)) as x(enr, dias) where x.enr is not null;

    -- ---------- casos: mercado br e ambiguo (registry de teste numa campanha sem registry) ----------
    select e.campaign_id into v_camp
      from _s0 q join ob_enrollments e on e.lead_id = q.lead_id
     where not exists (select 1 from ob_campaign_registry rg where rg.campaign_id = e.campaign_id)
     group by e.campaign_id
     order by count(distinct q.pk) filter (where exists (
                select 1 from ob_enrollments e3 where e3.lead_id = q.lead_id and e3.campaign_id <> e.campaign_id)) desc,
              e.campaign_id
     limit 1;
    insert into ob_campaign_registry (campaign_id, channels, market, created_by, notes)
    select v_camp, array['email'], 'BR', 'teste-automatizado', 'ZZ-TESTE-COLD-CALL' where v_camp is not null;

    -- ---------- casos: bloqueio ----------
    select array_agg(pk order by pk), array_agg(dom order by pk) into b, bd from (
      select x.pk, x.dom from (
        select q.pk, q.company, norm_domain(split_part(lower(q.email), '@', 2)) as dom,
               count(*) over (partition by norm_domain(split_part(lower(q.email), '@', 2))) as qtd
          from _sall q) x                               -- dominio unico na fila INTEIRA, nao so em _s0
       where x.qtd = 1 and x.dom is not null and norm_name(x.company) is not null
         and x.pk <> all (u) and x.pk in (select pk from _s0)
         and not exists (select 1 from block_company bc
                          where bc.domain_norm = x.dom or norm_name(bc.company_name) = norm_name(x.company))
       order by x.pk limit 4) y;
    u := u || b;
    select company into comp4 from _s0 where pk = b[4];
    insert into block_company (company_name, domain, market, motivo, blocked, origem, atualizado_por, nota) values
      ('ZZ-TESTE-COLD-CALL A', 'https://www.' || bd[1] || '/sobre', 'us', 'concorrente', true,  'manual', 'teste-automatizado', 'teste cold call'),
      ('ZZ-TESTE-COLD-CALL B', bd[2],                               'us', null,          true,  'manual', 'teste-automatizado', 'teste cold call'),
      ('ZZ-TESTE-COLD-CALL C', bd[3],                               'us', 'cliente',     false, 'manual', 'teste-automatizado', 'teste cold call'),
      (comp4,                  'zz-teste-cold-call.example',        'us', 'parceiro',    true,  'manual', 'teste-automatizado', 'teste cold call');

    -- ---------- casos: HubSpot (espelho) ----------
    select pk into h1 from _s0 q
     where q.people_id is not null and q.nota_hubspot is null and q.pk <> all (u)
       and not exists (select 1 from bdr_handoff bh where bh.person_id = q.people_id)
     order by pk limit 1;
    h1_tem_people := h1 is not null;
    if h1 is null then
      select pk into h1 from _s0 q where q.nota_hubspot is null and q.pk <> all (u) order by pk limit 1;
    end if;
    u := u || h1;
    select array_agg(pk order by pk) into h from (
      select pk from _s0 q where q.nota_hubspot is null and q.pk <> all (u) order by pk limit 3) y;
    u := u || h;
    v_op := coalesce((select operation from hubspot_leads limit 1), 'us');
    insert into hubspot_contacts (hubspot_contact_id, email) values
      ('zz-cc-c1', (select upper(email) from _s0 where pk = h1)),
      ('zz-cc-c2', (select email from _s0 where pk = h[1])),
      ('zz-cc-c3', (select email from _s0 where pk = h[2]));
    insert into hubspot_leads (operation, hubspot_deal_id, deal_name, closed_at_hubspot, ignored) values
      (v_op, 'zz-cc-d1',  'ZZ-TESTE-COLD-CALL', null,  false),
      (v_op, 'zz-cc-d1b', 'ZZ-TESTE-COLD-CALL', null,  false),
      (v_op, 'zz-cc-d2',  'ZZ-TESTE-COLD-CALL', now(), false),
      (v_op, 'zz-cc-d3',  'ZZ-TESTE-COLD-CALL', null,  true);
    insert into hubspot_deal_contacts (hubspot_deal_id, hubspot_contact_id) values
      ('zz-cc-d1', 'zz-cc-c1'), ('zz-cc-d1b', 'zz-cc-c1'), ('zz-cc-d2', 'zz-cc-c2'), ('zz-cc-d3', 'zz-cc-c3');
    if h1_tem_people then
      insert into bdr_handoff (person_id, pushed_at, notes)
      values ((select people_id from _s0 where pk = h1), '2026-09-12 15:00:00+00', 'ZZ-TESTE-COLD-CALL');
    end if;
    insert into meeting_requests (name, email, meeting_date, meeting_time, status) values
      ('ZZ-TESTE-COLD-CALL', (select email from _s0 where pk = h1),   '2026-10-20', '10:00', 'booked'),
      ('ZZ-TESTE-COLD-CALL', (select email from _s0 where pk = h[3]), '2026-10-20', '10:00', 'pending');

    -- ---------- casos: entregas anteriores ----------
    select array_agg(pk order by pk) into l from (
      select pk from _s0 q where q.faixa = 'ligar' and q.pk <> all (u) order by pk limit 5) y;
    u := u || l;
    select pk into c1 from _s0 q where q.faixa = 'cadencia' and q.pk <> all (u) order by pk limit 1;
    u := u || c1;
    select pk into d5 from _s0 q where q.pk <> all (u) order by pk limit 1;
    u := u || d5;
    insert into ob_cold_call_deliveries (pk, lead_id, batch, delivered_at, market, formato, faixa, pts_30d, had_phone, delivered_by)
    select x.pk, q.lead_id, x.batch, now() - make_interval(hours => x.hrs), q.market, 'csv',
           coalesce(x.faixa, q.faixa), q.pts_30d, false, 'teste-automatizado'
      from (values (l[1], l[1], 'zz-fix-1', 48, 'cadencia'), (l[2], l[2], 'zz-fix-1', 48, 'ligar'),
                   (c1,   c1,   'zz-fix-1', 48, 'ligar'),
                   (l[3], l[3], 'zz-fix-0', 72, 'cadencia'), (l[3], l[3], 'zz-fix-1', 24, 'ligar'),
                   (l[4], l[4], 'zz-fix-0', 72, 'ligar'),    (l[4], l[4], 'zz-fix-1', 24, 'aquecer'),
                   ('zz-pk-antigo-entrega', d5, 'zz-fix-1', 48, null)) as x(pk, ref, batch, hrs, faixa)
      join _s0 q on q.pk = x.ref;
    -- empate de data: a linha 'cadencia' tem o MAIOR id de proposito (o desempate antigo, por id, a escolheria)
    insert into ob_cold_call_deliveries (id, pk, lead_id, batch, delivered_at, market, formato, faixa, pts_30d, had_phone, delivered_by)
    select x.id::uuid, q.pk, q.lead_id, x.batch, now() - interval '48 hours', q.market, 'csv', x.faixa, q.pts_30d, false, 'teste-automatizado'
      from (values ('ffffffff-ffff-ffff-ffff-ffffffffffff', 'zz-fix-0', 'cadencia'),
                   ('00000000-0000-0000-0000-000000000001', 'zz-fix-1', 'ligar')) as x(id, batch, faixa)
      join _s0 q on q.pk = l[5];

    create temp table _s1 as select * from ob_cold_call_queue;

    -- ---------- telefone ----------
    res := res || pg_temp.cc(30, 'phone_status: controle pending', (select phone_status from _s1 where pk = s[1]), 'pendente');
    res := res || pg_temp.cc(31, 'phone_status: controle not_found', (select phone_status from _s1 where pk = s[2]), 'nao_encontrado');
    res := res || pg_temp.cc(32, 'phone_status: controle no_match', (select phone_status from _s1 where pk = s[3]), 'nao_encontrado');
    res := res || pg_temp.cc(33, 'phone_status: controle error volta a nao_tentado', (select phone_status from _s1 where pk = s[4]), 'nao_tentado');
    res := res || pg_temp.cc(34, 'phone_status: telefone de reserva do controle, limpo, mesmo com tentativa pending mais nova', (select phone_status || '|' || phone from _s1 where pk = s[5]), 'ok|+1 (555) 010-0000');
    res := res || pg_temp.cc(35, 'phone_status: controle achado por lead_id quando o pk mudou', (select phone_status from _s1 where pk = s[6]), 'pendente');
    res := res || pg_temp.cc(36, 'phone_status: sem linha de controle', (select phone_status from _s1 where pk = s[7]), 'nao_tentado');
    res := res || pg_temp.cc(37, 'phone_status: telefone de people vence controle not_found',
                             (select a.phone_status || '|' || (a.phone = z.phone)::text from _s1 a join _s0 z using (pk) where a.pk = p1), 'ok|true');
    res := res || pg_temp.cc(29, 'phone_status: controle found sem telefone em lugar nenhum volta a nao_tentado', (select phone_status from _s1 where pk = s[8]), 'nao_tentado');
    res := res || pg_temp.cc(38, 'phone_status: ninguem fora dos casos mudou',
                             (select count(*)::text from _s1 a join _sall z using (pk)
                               where a.pk <> all (s || pp) and (a.phone_status <> z.phone_status or a.phone is distinct from z.phone)), '0');
    res := res || pg_temp.cc(39, 'phone_status: controle achado so pelo people_id', (select phone_status from _s1 where pk = pp), 'pendente');

    -- ---------- bloqueio ----------
    res := res || pg_temp.cc(40, 'nota_bloqueio: dominio (certeza), com motivo',
                             (select nota_bloqueio from _s1 where pk = b[1]), 'ZZ-TESTE-COLD-CALL A · concorrente · domínio do e-mail (certeza)');
    res := res || pg_temp.cc(41, 'nota_bloqueio: dominio, motivo vazio vira nao informado',
                             (select nota_bloqueio from _s1 where pk = b[2]), 'ZZ-TESTE-COLD-CALL B · não informado · domínio do e-mail (certeza)');
    res := res || pg_temp.cc(42, 'nota_bloqueio: empresa com blocked=false nao gera nota', (select nota_bloqueio from _s1 where pk = b[3]), null);
    res := res || pg_temp.cc(43, 'nota_bloqueio: nome NAO casa para lead que tem e-mail', (select nota_bloqueio from _s1 where pk = b[4]), null);
    res := res || pg_temp.cc(44, 'nota_bloqueio: so os dois casos ganharam nota',
                             (select count(*)::text from _s1 a join _sall z using (pk) where a.nota_bloqueio is distinct from z.nota_bloqueio), '2');

    -- ---------- mercado (esperado calculado por fora, a partir de TODOS os leads de cada pessoa) ----------
    create temp table _m as
      select f.pk, bool_or(e.campaign_id = v_camp) as em_br, bool_or(e.campaign_id <> v_camp) as em_us
        from (select q.pk, x.id as lead_id from _s1 q join ob_leads x on coalesce(x.people_id::text, x.id::text) = q.pk) f
        join ob_enrollments e on e.lead_id = f.lead_id
       group by f.pk;
    res := res || pg_temp.cc(45, 'mercado: campanha marcada BR no registry produz pessoas br',
                             (select (count(*) filter (where market = 'br') > 0)::text from _s1), 'true');
    res := res || pg_temp.cc(46, 'mercado: br so para quem tem matricula na campanha br; us so para quem tem em campanha us',
                             (select count(*)::text from _s1 q join _m m using (pk)
                               where (q.market = 'br' and not m.em_br) or (q.market = 'us' and not m.em_us)), '0');
    res := res || pg_temp.cc(47, 'mercado: market_ambiguo = matricula nos dois mercados, pessoa a pessoa',
                             (select count(*)::text from _s1 q join _m m using (pk) where q.market_ambiguo <> (m.em_br and m.em_us)), '0');
    res := res || pg_temp.cc(48, 'mercado: o caso ambiguo foi exercitado (ha pelo menos uma pessoa nos dois mercados)',
                             (select (count(*) filter (where market_ambiguo) > 0)::text from _s1), 'true');

    -- ---------- LinkedIn ----------
    res := res || pg_temp.cc(56, 'linkedin: aceite ha 10 dias + abertura soma 2 em 30 e 14 dias e nada em 7',
                             (select concat_ws('|', a.pts_30d - z.pts_30d, a.pts_14d - z.pts_14d, a.pts_7d - z.pts_7d, a.aceitou_li,
                                               a.motivo like '%aceitou convite no LinkedIn')
                                from _s1 a join _s0 z using (pk) where a.pk = g1), '2|2|0|t|t');   -- concat_ws escreve boolean como t/f
    res := res || pg_temp.cc(57, 'linkedin: aceite sem abertura real (so clique) nao soma',
                             (select concat_ws('|', a.pts_30d - z.pts_30d, a.aceitou_li) from _s1 a join _s0 z using (pk) where a.pk = g2), '0|f');
    res := res || pg_temp.cc(58, 'linkedin: ninguem fora dos dois casos mudou de pontos',
                             (select count(*)::text from _s1 a join _sall z using (pk)
                               where a.pk <> all (array[g1, g2]) and (a.pts_30d <> z.pts_30d or a.pts_14d is distinct from z.pts_14d
                                                                     or a.pts_7d is distinct from z.pts_7d or a.aceitou_li <> z.aceitou_li)), '0');

    -- ---------- HubSpot ----------
    v_esp := 'negócio aberto no HubSpot (2)'
             || case when h1_tem_people then ' · passado ao BDR em 12/09/2026' else '' end
             || ' · reunião marcada (20/10/2026)';
    res := res || pg_temp.cc(50, 'nota_hubspot: negocio aberto + bdr_handoff + reuniao booked', (select nota_hubspot from _s1 where pk = h1), v_esp);
    res := res || pg_temp.cc(51, 'nota_hubspot: fonte bdr_handoff exercitada', h1_tem_people::text, 'true');
    res := res || pg_temp.cc(52, 'nota_hubspot: negocio fechado nao gera nota', (select nota_hubspot from _s1 where pk = h[1]), null);
    res := res || pg_temp.cc(53, 'nota_hubspot: negocio ignored nao gera nota', (select nota_hubspot from _s1 where pk = h[2]), null);
    res := res || pg_temp.cc(54, 'nota_hubspot: reuniao nao booked nao gera nota', (select nota_hubspot from _s1 where pk = h[3]), null);
    res := res || pg_temp.cc(55, 'nota_hubspot: ninguem fora do caso mudou',
                             (select count(*)::text from _s1 a join _sall z using (pk) where a.pk <> h1 and a.nota_hubspot is distinct from z.nota_hubspot), '0');

    -- ---------- novo/antigo e subiu_de_faixa (entregas inseridas direto) ----------
    res := res || pg_temp.cc(60, 'subiu_de_faixa: saiu como cadencia, hoje ligar',
                             (select status_lista || '|' || faixa_ultima_entrega || '|' || subiu_de_faixa from _s1 where pk = l[1]), 'antigo|cadencia|true');
    res := res || pg_temp.cc(61, 'subiu_de_faixa: mesma faixa nao destaca',
                             (select status_lista || '|' || faixa_ultima_entrega || '|' || subiu_de_faixa from _s1 where pk = l[2]), 'antigo|ligar|false');
    res := res || pg_temp.cc(62, 'subiu_de_faixa: quem esfriou nao destaca',
                             (select status_lista || '|' || faixa_ultima_entrega || '|' || subiu_de_faixa from _s1 where pk = c1), 'antigo|ligar|false');
    res := res || pg_temp.cc(63, 'subiu_de_faixa: vale a ULTIMA entrega (cadencia, depois ligar)',
                             (select faixa_ultima_entrega || '|' || subiu_de_faixa || '|'
                                     || (extract(epoch from ultima_entrega_em - primeira_entrega_em) / 3600)::int
                                from _s1 where pk = l[3]), 'ligar|false|48');
    res := res || pg_temp.cc(64, 'subiu_de_faixa: vale a ULTIMA entrega (ligar, depois aquecer)',
                             (select faixa_ultima_entrega || '|' || subiu_de_faixa from _s1 where pk = l[4]), 'aquecer|true');
    res := res || pg_temp.cc(65, 'status_lista: entrega achada por lead_id quando o pk mudou', (select status_lista from _s1 where pk = d5), 'antigo');
    res := res || pg_temp.cc(66, 'status_lista: quem nunca saiu segue novo e sem destaque',
                             (select count(*)::text from _s1 a join _sall z using (pk)
                               where a.pk <> all (l || c1 || d5)
                                 and (a.status_lista, a.subiu_de_faixa) is distinct from (z.status_lista, z.subiu_de_faixa)), '0');
    res := res || pg_temp.cc(67, 'subiu_de_faixa: duas entregas na mesma data, vale a faixa mais quente',
                             (select faixa_ultima_entrega || '|' || subiu_de_faixa from _s1 where pk = l[5]), 'ligar|false');

    -- ---------- RPC de registro ----------
    select array_agg(pk order by pk) into r from (select pk from _s0 q where q.pk <> all (u) order by pk limit 5) y;
    u := u || r;
    select pk, lead_id::text into rp, rp_lead from _s0 q where q.people_id is not null and q.pk <> all (u) order by pk limit 1;
    u := u || coalesce(rp, 'zz-sem-caso');
    select pk into r6 from _s0 q where q.pk <> all (u) order by pk limit 1;
    v_i := 69;
    for j in select * from jsonb_array_elements('[
      {"t":"sem nome de quem opera (nulo)","por":null,"batch":"zz-lote-x","fmt":"csv","pks":true},
      {"t":"nome de quem opera em branco","por":"   ","batch":"zz-lote-x","fmt":"csv","pks":true},
      {"t":"lista de pk vazia","por":"Teste","batch":"zz-lote-x","fmt":"csv","pks":false},
      {"t":"formato invalido","por":"Teste","batch":"zz-lote-x","fmt":"xlsx","pks":true},
      {"t":"lote em branco","por":"Teste","batch":" ","fmt":"csv","pks":true}]'::jsonb) loop
      v_i := v_i + 1;
      begin
        perform ob_cold_call_register_delivery(
          case when (j->>'pks')::boolean then r else '{}'::text[] end, j->>'batch', j->>'fmt', j->>'por', false);
        res := res || pg_temp.cc(v_i, 'RPC recusa: ' || (j->>'t'), 'aceitou', 'recusou P0001');
      exception when raise_exception then
        res := res || pg_temp.cc(v_i, 'RPC recusa: ' || (j->>'t'), 'recusou P0001', 'recusou P0001');
      end;
    end loop;
    res := res || pg_temp.cc(75, 'RPC: nenhuma recusa gravou linha',
                             (select count(*)::text from ob_cold_call_deliveries where batch like 'zz-lote%'), '0');

    j := ob_cold_call_register_delivery(r || array['zz-nao-existe'], 'zz-lote-1', 'CSV', '  Teste Automatizado  ');
    res := res || pg_temp.cc(76, 'RPC: dry_run e o padrao e projeta o lote',
                             concat_ws('|', j->>'dry_run', j->>'solicitados', j->>'na_fila', j->>'a_registrar', j->>'registrados', (j->'fora_da_fila')::text),
                             'true|6|5|5|0|["zz-nao-existe"]');
    res := res || pg_temp.cc(77, 'RPC: dry_run nao grava', (select count(*)::text from ob_cold_call_deliveries where batch = 'zz-lote-1'), '0');

    j := ob_cold_call_register_delivery(r || array['zz-nao-existe'], 'zz-lote-1', 'CSV', '  Teste Automatizado  ', false);
    res := res || pg_temp.cc(78, 'RPC: registro real grava so quem esta na fila',
                             concat_ws('|', j->>'dry_run', j->>'na_fila', j->>'ja_registrados', j->>'registrados'), 'false|5|0|5');
    res := res || pg_temp.cc(79, 'RPC: linhas gravadas batem com a fila (faixa, pontos, mercado, telefone, quem opera)',
                             (select count(*)::text from ob_cold_call_deliveries d join _s1 q on q.pk = d.pk
                               where d.batch = 'zz-lote-1' and d.pk = any (r) and d.lead_id = q.lead_id and d.faixa = q.faixa
                                 and d.pts_30d = q.pts_30d and d.market = q.market and d.had_phone = (q.phone is not null)
                                 and d.formato = 'csv' and d.delivered_by = 'Teste Automatizado' and d.delivered_at = now()), '5');

    create temp table _s2 as select * from ob_cold_call_queue;
    res := res || pg_temp.cc(80, 'ciclo: pessoas do lote passam a antigo, com a data',
                             (select count(*)::text from _s2 where pk = any (r) and status_lista = 'antigo'
                                 and primeira_entrega_em = now() and ultima_entrega_em = now() and not subiu_de_faixa), '5');
    res := res || pg_temp.cc(81, 'ciclo: quem nao saiu no lote continua como estava',
                             (select count(*)::text from _s2 a join _sall z using (pk)
                               where a.pk <> all (r || l || c1 || d5) and a.status_lista is distinct from z.status_lista), '0');

    j := ob_cold_call_register_delivery(r, 'zz-lote-1', 'csv', 'Teste Automatizado', false);
    res := res || pg_temp.cc(82, 'RPC: repetir o mesmo lote nao duplica',
                             concat_ws('|', j->>'ja_registrados', j->>'registrados', (select count(*) from ob_cold_call_deliveries where batch = 'zz-lote-1')), '5|0|5');

    j := ob_cold_call_register_delivery(r[1:2], 'zz-lote-2', 'painel', 'Teste Automatizado', false);
    res := res || pg_temp.cc(83, 'RPC: lote novo com as mesmas pessoas grava de novo',
                             concat_ws('|', j->>'registrados', (select count(*) from ob_cold_call_deliveries where pk = r[1] and batch like 'zz-lote%')), '2|2');
    -- o operador confirma com o pk de quando a lista foi lida (o ob_leads.id), e a pessoa ja tem people_id
    j := ob_cold_call_register_delivery(array[rp_lead], 'zz-lote-4', 'csv', 'Teste Automatizado', false);
    res := res || pg_temp.cc(85, 'RPC: pk antigo (ob_leads.id) e resolvido para o pk atual, nao cai em fora_da_fila',
                             concat_ws('|', j->>'na_fila', j->>'registrados', (j->'fora_da_fila')::text,
                                       (select count(*) from ob_cold_call_deliveries where batch = 'zz-lote-4' and pk = rp)), '1|1|[]|1');
    -- a pessoa ja saiu neste lote com outro pk (mesmo lead): nao grava de novo
    insert into ob_cold_call_deliveries (pk, lead_id, batch, market, formato, faixa, pts_30d, had_phone, delivered_by)
    select 'zz-pk-antigo-lote', q.lead_id, 'zz-lote-5', q.market, 'csv', q.faixa, q.pts_30d, false, 'teste-automatizado'
      from _s0 q where q.pk = r6;
    j := ob_cold_call_register_delivery(array[r6], 'zz-lote-5', 'csv', 'Teste Automatizado', false);
    res := res || pg_temp.cc(86, 'RPC: mesmo lote, mesma pessoa com pk diferente (casa pelo lead) nao duplica',
                             concat_ws('|', j->>'ja_registrados', j->>'registrados',
                                       (select count(*) from ob_cold_call_deliveries where batch = 'zz-lote-5')), '1|0|1');
    j := ob_cold_call_register_delivery(r, 'zz-lote-6', 'csv', 'Teste Automatizado', null);
    res := res || pg_temp.cc(87, 'RPC: p_dry_run nulo vale como dry_run',
                             concat_ws('|', j->>'dry_run', (select count(*) from ob_cold_call_deliveries where batch = 'zz-lote-6')), 'true|0');
    res := res || pg_temp.cc(84, 'RPC: o corpo so escreve em ob_cold_call_deliveries',
                             (select ((select count(*) from regexp_matches(p.prosrc, 'insert\s+into\s+ob_cold_call_deliveries', 'gi')) = 1
                                      and (select count(*) from regexp_matches(p.prosrc, 'insert\s+into', 'gi')) = 1
                                      and p.prosrc !~* '\m(update|delete|truncate)\M')::text
                                from pg_proc p where p.oid = 'public.ob_cold_call_register_delivery(text[],text,text,text,boolean)'::regprocedure), 'true');

    -- ---------- acesso com os papeis anon e authenticated ----------
    v_i := 89;
    foreach v_role in array array['anon', 'authenticated'] loop
      foreach v_obj in array array['ob_cold_call_queue', 'ob_cold_call_phone_enrich', 'ob_cold_call_deliveries'] loop
        v_i := v_i + 1;
        begin
          execute format('set local role %I', v_role);
          execute format('select count(*) from public.%I', v_obj) into v_n;
          execute 'reset role';
          res := res || pg_temp.cc(v_i, 'acesso: ' || v_role || ' lendo ' || v_obj, 'leu ' || v_n || ' linhas', 'negado 42501');
        exception when insufficient_privilege then
          res := res || pg_temp.cc(v_i, 'acesso: ' || v_role || ' lendo ' || v_obj, 'negado 42501', 'negado 42501');
        end;
      end loop;
      v_i := v_i + 1;
      begin
        execute format('set local role %I', v_role);
        execute 'select public.ob_cold_call_register_delivery(array[''x''], ''zz-lote-x'', ''csv'', ''x'', true)' into j;
        execute 'reset role';
        res := res || pg_temp.cc(v_i, 'acesso: ' || v_role || ' chamando a RPC de registro', 'executou', 'negado 42501');
      exception when insufficient_privilege then
        res := res || pg_temp.cc(v_i, 'acesso: ' || v_role || ' chamando a RPC de registro', 'negado 42501', 'negado 42501');
      end;
    end loop;

    -- ---------- bloqueio por nome: so existe para lead SEM e-mail ----------
    update ob_leads set email = null where id = (select lead_id from _s0 where pk = b[4]);
    create temp table _s3 as select * from ob_cold_call_queue;
    res := res || pg_temp.cc(100, 'nota_bloqueio: nome (provavel) para lead sem e-mail',
                             (select nota_bloqueio from _s3 where pk = b[4]), comp4 || ' · parceiro · nome parecido (pode ser homônimo)');
    res := res || pg_temp.cc(101, 'nota_bloqueio: o caso por nome nao afetou mais ninguem',
                             (select count(*)::text from _s3 a join _sall z using (pk) where a.nota_bloqueio is distinct from z.nota_bloqueio), '3');

    raise exception 'CC_ROLLBACK';
  exception when others then
    if sqlerrm <> 'CC_ROLLBACK' then
      res := res || jsonb_build_array(jsonb_build_object('n', 999, 'teste', 'a suite abortou antes do fim',
                                                         'resultado', 'FALHOU - ' || sqlstate || ' ' || sqlerrm));
    end if;
  end;
  insert into _cc_rep select (x->>'n')::int, x->>'teste', x->>'resultado' from jsonb_array_elements(res) x;
end $t$;

-- prova do rollback: nenhum residuo dos casos de teste
-- (as duas tabelas de apoio e "fila sem e-mail" contra a impressao digital de antes do bloco, _cc_fp;
--  as demais, pelos marcadores dos casos)
insert into _cc_rep
with dif as (select * from pg_temp.cc_fp() except select * from _cc_fp)
select 110, 'rollback: nenhum residuo dos casos de teste',
       case when t.n = 0 then 'OK - 0'
            else 'FALHOU - ' || t.n || ' residuos' || coalesce(' (mudou: ' || (select string_agg(alvo, ', ') from dif) || ')', '') end
  from (select (select count(*) from dif)
             + (select count(*) from block_company where company_name like 'ZZ-TESTE-COLD-CALL%' or domain = 'zz-teste-cold-call.example' or atualizado_por = 'teste-automatizado')
             + (select count(*) from hubspot_contacts where hubspot_contact_id like 'zz-cc-%')
             + (select count(*) from hubspot_leads where hubspot_deal_id like 'zz-cc-%')
             + (select count(*) from hubspot_deal_contacts where hubspot_deal_id like 'zz-cc-%')
             + (select count(*) from bdr_handoff where notes = 'ZZ-TESTE-COLD-CALL')
             + (select count(*) from meeting_requests where name = 'ZZ-TESTE-COLD-CALL')
             + (select count(*) from li_outbox where linkedin_url = 'zz-teste-cold-call')
             + (select count(*) from ob_campaign_registry where notes = 'ZZ-TESTE-COLD-CALL') as n) t;

select n, teste, resultado from _cc_rep order by n;


-- =============================================================================
-- BLOCO 4 - tempo da leitura completa (subtarefa 1.10). Meta: abaixo de 3.000 ms.
-- Le todas as colunas de todas as linhas, na ordenacao que a skill usa, 6 vezes.
-- =============================================================================
create temp table if not exists _cc_t (n int, ms numeric, linhas int);
truncate _cc_t;
do $$
declare t0 timestamptz; v_n int; i int;
begin
  for i in 1..6 loop
    t0 := clock_timestamp();
    select count(*) into v_n from (
      select q::text from ob_cold_call_queue q
      order by pts_30d desc, (status_lista = 'novo') desc, subiu_de_faixa desc, last_signal_at desc
    ) s;
    insert into _cc_t values (i, round(extract(epoch from clock_timestamp() - t0) * 1000), v_n);
  end loop;
end $$;
select n, ms, linhas from _cc_t order by n;
