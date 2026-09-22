-- =============================================================================
-- 022_ob_eng_lead_suppression_opt_out.test.sql - Tarefa 3.0 (prd-comentarios-linkedin)
-- A refatoracao da ob_eng_lead_suppression: so o predicado de opt-out mudou, e o
-- resultado e o mesmo de antes para todo lead.
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48).
-- >>> Leads, campanha, empresas, supressao, mercado, conta e rotina sinteticos. Le
--     leads reais (asercoes 11 e 12) e nao escreve em nenhuma linha real. Nao chama
--     o tick, entao NAO precisa da guarda do #60 e roda com rotina no ar.
--
-- A COPIA CONGELADA. pg_temp._t22_antes e o corpo da ob_eng_lead_suppression ANTES
-- do patch, byte a byte como estava no banco em 2026-09-16. A asercao 01 prova isso
-- pelo md5 normalizado (679718446b7b4d28...), o mesmo que a guarda da migration 022
-- exigiu. E contra ela que o corpo vivo e comparado LINHA A LINHA (lead e motivo):
--   08-10 num lote sintetico com toda combinacao de bloqueio, opt-out e resposta,
--         cada fonte de opt-out e de resposta aparecendo pelo menos uma vez;
--   11    nos leads de todas as rotinas, somados ao lote sintetico - para a
--         comparacao nunca ser vazia contra vazia, seja qual for o dado real;
--   12    em TODOS os leads reais de ob_leads (o lote sintetico fica fora).
-- As duas versoes rodam NUM STATEMENT SO, e portanto no mesmo snapshot (review da
-- 3.0, m5). E isso que torna a prova imune a dado real que mude no meio: comparar
-- em dois statements deixaria uma escrita concorrente reprovar a suite a toa. O
-- custo e rodar cada funcao duas vezes, mais uma para o detalhe.
--
-- O CANARIO (14): um mutante que troca opt_out por ja_respondeu tem de ser acusado
-- pelo mesmo comparador. Sem isso, um comparador quebrado diria "igual" (#100).
--
-- PAR SIMETRICO (13): a carga (008) em dry-run e o corpo vivo dao a mesma contagem
-- nos tres motivos - o #53 da asercao 77 da 009, num lote com mais combinacoes.
-- =============================================================================
do $suite$
declare
  c_total constant int := 14;

  c_antes  constant text := '679718446b7b4d28d86d053153fc02d1';
  c_depois constant text := 'b9fc849155a062b4bbaf8b51bc636561';
  c_camp   constant uuid := '00000000-0000-4000-8000-0000000c2201';
  c_mkt    constant text := '_t22';
  c_acc    constant text := '_t22_conta';

  v_s   uuid[] := array(select gen_random_uuid() from generate_series(1, 16));
  v_seq uuid; v_rot uuid; v_id uuid;
  v_enr uuid[] := array_fill(null::uuid, array[16]);
  v_ids uuid[];
  v_vivo text; v_antes text;
  v_j jsonb;
  v_n int; v_n2 int; v_n3 int; v_txt text; v_b boolean;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t22_res(name text, ok boolean, detail text) on commit drop;
  delete from _t22_res;
  create temporary table if not exists _t22_a(lead_id uuid, motivo text) on commit drop;

  -- normalizacao do #111 e o recorte "fora do predicado de opt-out" da migration 022
  create or replace function pg_temp._t22_norm(p_src text) returns text
  language sql immutable as $h$
    select btrim(regexp_replace(regexp_replace(p_src, '--[^\n]*', '', 'g'), '\s+', ' ', 'g'))
  $h$;
  create or replace function pg_temp._t22_fora(p_norm text) returns text
  language sql immutable as $h$
    select regexp_replace(
             replace(p_norm, '(l.do_not_contact or l.unsubscribed) as opt_out, ', ''),
             '(where b\.email_norm is null \), ).*?(respondeu as \()', '\1\2')
  $h$;

  -- quantas linhas (lead, motivo) diferem entre duas funcoes no mesmo lote. A
  -- comparacao e UM statement (um snapshot); `except all` pega duplicata. Depois,
  -- o resultado de p_a vai para _t22_a, so para as asercoes lerem o detalhe.
  create or replace function pg_temp._t22_diff(p_a text, p_b text, p_ids uuid[])
  returns int language plpgsql as $h$
  declare v int;
  begin
    execute format(
      'select count(*)::int from ((select lead_id, motivo from %1$s($1) except all select lead_id, motivo from %2$s($1))'
      ' union all (select lead_id, motivo from %2$s($1) except all select lead_id, motivo from %1$s($1))) d',
      p_a, p_b) into v using p_ids;
    delete from _t22_a;
    execute format('insert into _t22_a select lead_id, motivo from %s($1)', p_a) using p_ids;
    return v;
  end $h$;

  -- A COPIA CONGELADA: o corpo vivo antes do patch, sem tirar nem por.
  create or replace function pg_temp._t22_antes(p_lead_ids uuid[])
  returns table (lead_id uuid, motivo text)
  language sql stable as $$
  with base as (
    select l.id,
           (l.do_not_contact or l.unsubscribed) as opt_out,
           nullif(lower(btrim(l.email)), '') as email_norm,
           public.norm_domain(split_part(lower(btrim(l.email)), '@', 2)) as email_dom,
           public.norm_name(l.company) as comp_norm
      from public.ob_leads l
     where l.id = any(p_lead_ids)
  ),
  bc as (
    -- NUNCA use a coluna gerada block_company.name_norm: ela e NULL sempre que a
    -- empresa tem dominio (52 de 54), entao o nivel "provavel" nunca casaria e a
    -- consulta devolveria zero PARECENDO que ninguem esta bloqueado.
    select public.norm_name(company_name) as nome_norm, domain_norm
      from public.block_company where blocked
  ),
  bloq as (
    -- os dois niveis da secao 4 de bloqueio-empresas.md: com e-mail casa por
    -- DOMINIO (certeza), sem e-mail casa por NOME (provavel).
    select b.id as lead_id from base b join bc on bc.domain_norm = b.email_dom
     where b.email_norm is not null
    union
    select b.id from base b join bc on bc.nome_norm = b.comp_norm
     where b.email_norm is null
  ),
  sup as (
    select value, reason from public.ob_suppression where type = 'email'
  ),
  parou as (
    -- QUATRO fontes (contrato #35). Os booleanos de ob_leads nao sao preenchidos
    -- sempre. 'bounce' NAO entra: e-mail morto nao e recusa de contato (#45).
    select b.id as lead_id from base b where b.opt_out
    union
    select b.id from base b join public.ob_enrollments en on en.lead_id = b.id
     where en.status in ('unsubscribed', 'do_not_contact')
    union
    select b.id from base b join public.ob_activities ac on ac.lead_id = b.id
     where ac.event_type in ('enrollment_stopped_unsubscribe', 'enrollment_stopped_complaint')
    union
    select b.id from base b join sup on sup.value = b.email_norm
     where sup.reason in ('unsubscribe', 'complaint', 'manual')
  ),
  respondeu as (
    -- TRES fontes (contrato #35). messages_received.lead_id e TEXT e boa parte
    -- das linhas nem e uuid: o cast tem de ser b.id::text, nunca m.lead_id::uuid,
    -- que estoura com 22P02 (contrato #34).
    select b.id as lead_id
      from base b join public.ob_activities ac on ac.lead_id = b.id
     where ac.event_type in ('enrollment_stopped_reply', 'reply_received_no_stop')
    union
    select b.id
      from base b join public.ob_enrollments en on en.lead_id = b.id
     where en.status = 'replied'
    union
    select b.id
      from base b join public.messages_received m on m.lead_id = b.id::text
     where coalesce(m.reply_type, '') not in ('auto_reply', 'bounce_report')
  )
  -- mesma prioridade da 5.0 (contrato #41): bloqueio > opt-out > respondeu.
  select b.id,
         case when bl.lead_id is not null then 'empresa_bloqueada'
              when pa.lead_id is not null then 'opt_out'
              else 'ja_respondeu'
         end
    from base b
    left join bloq      bl on bl.lead_id = b.id
    left join parou     pa on pa.lead_id = b.id
    left join respondeu rp on rp.lead_id = b.id
   where bl.lead_id is not null or pa.lead_id is not null or rp.lead_id is not null;
$$;

  -- o canario: igual ao vivo, salvo que todo opt_out vira ja_respondeu
  create or replace function pg_temp._t22_mutante(p_lead_ids uuid[])
  returns table (lead_id uuid, motivo text)
  language sql stable as $h$
    select s.lead_id, case when s.motivo = 'opt_out' then 'ja_respondeu' else s.motivo end
      from public.ob_eng_lead_suppression(p_lead_ids) s
  $h$;

  select p.prosrc into v_vivo  from pg_proc p where p.oid = 'public.ob_eng_lead_suppression(uuid[])'::regprocedure;
  select p.prosrc into v_antes from pg_proc p where p.oid = 'pg_temp._t22_antes(uuid[])'::regprocedure;

  -- ############################ O PATCH, NO TEXTO #############################
  insert into _t22_res values ('01 a copia congelada e o corpo de ANTES do patch (md5 normalizado)',
    md5(pg_temp._t22_norm(v_antes)) = c_antes, md5(pg_temp._t22_norm(v_antes)));

  insert into _t22_res values ('02 o corpo vivo e o da migration 022 (md5 normalizado)',
    md5(pg_temp._t22_norm(v_vivo)) = c_depois, md5(pg_temp._t22_norm(v_vivo)));

  insert into _t22_res values ('03 fora do predicado de opt-out, o corpo vivo e igual ao de antes (e o recorte nao e vazio)',
    pg_temp._t22_fora(pg_temp._t22_norm(v_vivo)) = pg_temp._t22_fora(pg_temp._t22_norm(v_antes))
    and pg_temp._t22_norm(v_vivo) <> pg_temp._t22_norm(v_antes)
    and length(pg_temp._t22_fora(pg_temp._t22_norm(v_antes))) < length(pg_temp._t22_norm(v_antes)),
    format('fora vivo=%s antes=%s', md5(pg_temp._t22_fora(pg_temp._t22_norm(v_vivo))),
           md5(pg_temp._t22_fora(pg_temp._t22_norm(v_antes)))));

  select count(*) into v_n from regexp_matches(pg_temp._t22_norm(v_vivo), 'public\.ob_lead_opt_out\(', 'g');
  v_txt := pg_temp._t22_norm(v_vivo);
  insert into _t22_res values ('04 o corpo vivo chama ob_lead_opt_out uma vez e nao carrega nenhuma fonte de opt-out',
    v_n = 1
    and v_txt not like '%enrollment_stopped_unsubscribe%' and v_txt not like '%enrollment_stopped_complaint%'
    and v_txt not like '%do_not_contact%' and v_txt not like '%unsubscribed%' and v_txt not like '%ob_suppression%',
    format('chamadas=%s', v_n));

  select count(*) into v_n
    from pg_proc p join pg_language lg on lg.oid = p.prolang
   where p.oid = 'public.ob_eng_lead_suppression(uuid[])'::regprocedure
     and lg.lanname = 'sql' and p.provolatile = 's' and p.prosecdef
     and p.proconfig = array['search_path=public']
     and pg_get_function_result(p.oid) = 'TABLE(lead_id uuid, motivo text)'
     and pg_get_function_arguments(p.oid) = 'p_lead_ids uuid[]'
     and has_function_privilege('service_role', p.oid, 'EXECUTE')
     and not has_function_privilege('anon', p.oid, 'EXECUTE')
     and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and not exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0)
     and obj_description(p.oid, 'pg_proc') like '%ob_lead_opt_out%';
  select array_to_string(p.proacl, ' ') into v_txt
    from pg_proc p where p.oid = 'public.ob_eng_lead_suppression(uuid[])'::regprocedure;
  insert into _t22_res values ('05 assinatura, atributos e grants preservados; o comentario aponta o dono',
    v_n = 1, v_txt);

  -- UM dono (#53): o predicado de quatro fontes existe em dois lugares, o dono e a
  -- copia registrada da carga. Texto sem comentario, para citacao nao contar.
  select string_agg(p.proname, ',' order by p.proname) into v_txt
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public'
     and pg_temp._t22_norm(p.prosrc) like '%enrollment_stopped_unsubscribe%'
     and pg_temp._t22_norm(p.prosrc) like '%enrollment_stopped_complaint%'
     and pg_temp._t22_norm(p.prosrc) like '%do_not_contact%'
     and pg_temp._t22_norm(p.prosrc) like '%ob_suppression%';
  insert into _t22_res values ('06 o predicado de quatro fontes mora so no dono e na copia registrada da carga (#53)',
    v_txt = 'ob_eng_load_targets,ob_lead_opt_out', v_txt);

  select count(*) into v_n
    from pg_proc p, regexp_matches(pg_temp._t22_norm(p.prosrc), 'public\.ob_eng_lead_suppression\(', 'g')
   where p.oid = 'public.ob_eng_tick(boolean,integer,boolean)'::regprocedure;
  select pg_temp._t22_norm(p.prosrc) like '%enrollment_stopped_unsubscribe%' into v_b
    from pg_proc p where p.oid = 'public.ob_eng_tick(boolean,integer,boolean)'::regprocedure;
  insert into _t22_res values ('07 o tick continua chamando a supressao uma vez, sem copia propria do opt-out',
    v_n = 1 and not v_b, format('chamadas=%s copia=%s', v_n, v_b));

  -- ############################ CENARIO SINTETICO ###########################
  insert into public.ob_leads (id, first_name, last_name, email, company, linkedin_url)
  select v_s[i], '_t22', 'lead ' || i, '_t22_' || i || '@t22.invalid', 'T22 Corp ' || i,
         'https://www.linkedin.com/in/_t22_' || i
    from generate_series(1, 16) i;
  insert into public.ob_campaigns (id, name, status) values (c_camp, '_t22 campanha', 'paused');
  insert into public.ob_sequences (campaign_id, name, version)
  values (c_camp, '_t22 seq', 'A') returning id into v_seq;
  for i in 1..16 loop
    if i in (4, 5, 7, 8, 12, 13, 14) then
      insert into public.ob_enrollments (campaign_id, sequence_id, lead_id, status)
      values (c_camp, v_seq, v_s[i], 'active') returning id into v_id;
      v_enr[i] := v_id;
    end if;
  end loop;
  insert into public.block_company (company_name, domain, blocked, motivo)
  values ('T22 Bloq Dominio', 't22bloq.invalid', true, 'cliente');
  insert into public.block_company (company_name, blocked, motivo)
  values ('T22 Bloq Nome', true, 'cliente');

  -- S1 bloqueio por dominio, so
  update public.ob_leads set email = '_t22_1@t22bloq.invalid' where id = v_s[1];
  -- S2 bloqueio por nome (sem e-mail), so
  update public.ob_leads set email = null, company = 'T22 Bloq Nome' where id = v_s[2];
  -- S3-S6 opt-out, uma fonte cada
  update public.ob_leads set unsubscribed = true where id = v_s[3];
  update public.ob_enrollments set status = 'unsubscribed' where id = v_enr[4];
  insert into public.ob_activities (enrollment_id, campaign_id, lead_id, channel, event_type)
  values (v_enr[5], c_camp, v_s[5], 'email', 'enrollment_stopped_complaint');
  insert into public.ob_suppression (type, value, reason) values ('email', '_t22_6@t22.invalid', 'manual');
  -- S7-S9 ja respondeu, uma fonte cada
  insert into public.ob_activities (enrollment_id, campaign_id, lead_id, channel, event_type)
  values (v_enr[7], c_camp, v_s[7], 'email', 'reply_received_no_stop');
  update public.ob_enrollments set status = 'replied' where id = v_enr[8];
  insert into public.messages_received (lead_id, reply_key) values (v_s[9]::text, '_t22_reply_9');
  -- S10 bloqueio + opt-out
  update public.ob_leads set email = '_t22_10@t22bloq.invalid' where id = v_s[10];
  insert into public.ob_suppression (type, value, reason) values ('email', '_t22_10@t22bloq.invalid', 'unsubscribe');
  -- S11 bloqueio + resposta
  update public.ob_leads set email = null, company = 'T22 Bloq Nome' where id = v_s[11];
  insert into public.messages_received (lead_id, reply_key) values (v_s[11]::text, '_t22_reply_11');
  -- S12 opt-out + resposta
  update public.ob_enrollments set status = 'do_not_contact' where id = v_enr[12];
  insert into public.ob_activities (enrollment_id, campaign_id, lead_id, channel, event_type)
  values (v_enr[12], c_camp, v_s[12], 'email', 'enrollment_stopped_reply');
  -- S13 bloqueio + opt-out + resposta
  update public.ob_leads set email = '_t22_13@t22bloq.invalid', do_not_contact = true where id = v_s[13];
  update public.ob_enrollments set status = 'replied' where id = v_enr[13];
  -- S14 limpo
  insert into public.ob_activities (enrollment_id, campaign_id, lead_id, channel, event_type)
  values (v_enr[14], c_camp, v_s[14], 'email', 'email_sent');
  -- S15 so resposta automatica (nao e resposta de gente)
  insert into public.messages_received (lead_id, reply_key, reply_type) values (v_s[15]::text, '_t22_reply_15', 'auto_reply');
  -- S16 so bounce (#45)
  insert into public.ob_suppression (type, value, reason) values ('email', '_t22_16@t22.invalid', 'bounce');
  update public.ob_leads set hard_bounced = true where id = v_s[16];

  -- ########################### LOTE SINTETICO ##############################
  v_n := pg_temp._t22_diff('public.ob_eng_lead_suppression', 'pg_temp._t22_antes', v_s);
  select count(*) into v_n2 from _t22_a;
  insert into _t22_res values ('08 lote sintetico: o corpo vivo devolve EXATAMENTE as linhas do corpo de antes (13)',
    v_n = 0 and v_n2 = 13, format('diferenca=%s linhas=%s', v_n, v_n2));

  select count(*) filter (where motivo = 'empresa_bloqueada'),
         count(*) filter (where motivo = 'opt_out'),
         count(*) filter (where motivo = 'ja_respondeu')
    into v_n, v_n2, v_n3 from _t22_a;
  insert into _t22_res values ('09 lote sintetico por motivo: 5 bloqueados, 5 opt-out, 3 responderam',
    v_n = 5 and v_n2 = 5 and v_n3 = 3, format('bloq=%s opt=%s resp=%s', v_n, v_n2, v_n3));

  select string_agg(i || '=' || coalesce(a.motivo, '-'), ' ' order by i) into v_txt
    from generate_series(10, 16) i left join _t22_a a on a.lead_id = v_s[i];
  insert into _t22_res values ('10 prioridade #41 intacta: bloqueio vence opt-out e resposta, opt-out vence resposta; limpo, auto_reply e bounce ficam fora',
    v_txt = '10=empresa_bloqueada 11=empresa_bloqueada 12=opt_out 13=empresa_bloqueada 14=- 15=- 16=-', v_txt);

  -- ############################# LEADS REAIS ###############################
  -- 11: os leads das rotinas MAIS o lote sintetico. Sem o lote, um dia em que nenhum
  -- lead das rotinas estiver suprimido compararia vazio com vazio (review da 3.0, m6).
  v_ids := array(select distinct t.lead_id from public.ob_eng_targets t);
  v_n3 := cardinality(v_ids);
  v_ids := v_ids || v_s;
  v_n := pg_temp._t22_diff('public.ob_eng_lead_suppression', 'pg_temp._t22_antes', v_ids);
  select count(*) into v_n2 from _t22_a;
  insert into _t22_res values ('11 leads de todas as rotinas (+ lote sintetico): vivo = antes, linha a linha',
    v_n = 0 and v_n3 > 0 and v_n2 >= 13,
    format('leads_das_rotinas=%s suprimidos_com_o_lote=%s diferenca=%s', v_n3, v_n2, v_n));

  -- 12: so leads REAIS. Os sinteticos ja estao em ob_leads nesta transacao.
  v_ids := array(select l.id from public.ob_leads l where l.id <> all (v_s));
  v_n := pg_temp._t22_diff('public.ob_eng_lead_suppression', 'pg_temp._t22_antes', v_ids);
  select count(*) into v_n2 from _t22_a;
  select jsonb_object_agg(motivo, n) into v_j from (select motivo, count(*) n from _t22_a group by 1) z;
  insert into _t22_res values ('12 TODOS os leads reais de ob_leads: vivo = antes, linha a linha',
    v_n = 0 and cardinality(v_ids) > 0 and v_n2 > 0,
    format('leads=%s suprimidos=%s por_motivo=%s diferenca=%s', cardinality(v_ids), v_n2, v_j, v_n));

  -- ############################ PAR SIMETRICO (#53) ##########################
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values (c_mkt, 'America/Sao_Paulo', 9, 18, true, false);
  insert into public.li_senders (unipile_account_id, display_name, market, active, daily_react_cap)
  values (c_acc, '_t22 conta', c_mkt, true, 80);
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_t22 rotina', 'paused', c_mkt, 7, now(), 3, 1) returning id into v_rot;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_rot, c_acc);

  v_j := public.ob_eng_load_targets(v_rot, v_s, true);
  select count(*) filter (where motivo = 'empresa_bloqueada'),
         count(*) filter (where motivo = 'opt_out'),
         count(*) filter (where motivo = 'ja_respondeu')
    into v_n, v_n2, v_n3 from public.ob_eng_lead_suppression(v_s);
  insert into _t22_res values ('13 PAR SIMETRICO: a carga (008) e a supressao de runtime dao 5/5/3 no mesmo lote',
    (v_j#>>'{suprimidos,empresa_bloqueada}')::int = v_n
    and (v_j#>>'{suprimidos,opt_out}')::int = v_n2
    and (v_j#>>'{suprimidos,ja_respondeu}')::int = v_n3
    and v_n = 5 and v_n2 = 5 and v_n3 = 3,
    format('carga=%s/%s/%s runtime=%s/%s/%s', v_j#>>'{suprimidos,empresa_bloqueada}',
           v_j#>>'{suprimidos,opt_out}', v_j#>>'{suprimidos,ja_respondeu}', v_n, v_n2, v_n3));

  -- ################################ CANARIO ##################################
  v_n := pg_temp._t22_diff('pg_temp._t22_mutante', 'pg_temp._t22_antes', v_s);
  insert into _t22_res values ('14 canario: o comparador acusa um mutante que troca opt_out por ja_respondeu (10 linhas)',
    v_n = 10, format('diferenca=%s', v_n));

  -- ============================ PLACAR (#48) ================================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _t22_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;

  -- lista TODAS as asercoes com o detalhe: os numeros dos leads reais (11 e 12) sao
  -- a evidencia da equivalencia, e nao so a falta de falha.
  select string_agg(case when ok then 'ok    ' else 'FALHA ' end || name || coalesce(' :: ' || detail, ''),
                    E'\n' order by name)
    into v_msgs from _t22_res;
  raise exception E'PLACAR 022 (ob_eng_lead_suppression com dono unico do opt-out): %/% PASS\nDETALHE:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhum)');
end $suite$;
