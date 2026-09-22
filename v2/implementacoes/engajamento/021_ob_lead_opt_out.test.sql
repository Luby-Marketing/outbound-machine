-- =============================================================================
-- 021_ob_lead_opt_out.test.sql - Tarefa 3.0 (prd-comentarios-linkedin)
-- ob_lead_opt_out: o dono unico de "pediu para parar" (contrato #35).
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48).
-- >>> Leads, campanha, empresas, supressoes, mercado, conta e rotina sinteticos;
--     nenhuma linha real e escrita. Nao chama o tick nem escreve em rotina real,
--     entao NAO precisa da guarda do #60 e roda com rotina no ar.
--
-- CADA FONTE SOZINHA (01-10). Cada lead desses tem UMA fonte ligada e as outras
-- tres desligadas por construcao: booleanos de ob_leads em false, sem matricula de
-- parada, sem evento de parada e sem supressao - salvo a fonte em teste. E a licao
-- do #35: um teste que liga duas fontes no mesmo lead nao prova que cada uma basta.
--
-- O QUE NAO E OPT-OUT (11-18 e 33) e tao contrato quanto o que e: resposta e bounce
-- sao outras familias (#45), e a supressao so conta por E-MAIL com os tres motivos.
-- As asercoes 16 e 17 fixam o "sem mais nem menos" da tarefa: alargar as fontes e
-- decisao que muda os DOIS lados do par simetrico (#53), nao so este. Elas usam o
-- valor natural de cada tipo (URL, dominio), que nunca e igual ao e-mail do lead -
-- por isso sozinhas nao provam o filtro type='email'. Quem prova e a 33 (review da
-- 3.0, m1): uma linha de tipo domain cujo valor E o e-mail do lead.
--
-- UMA LINHA POR LEAD (22 e 26) e load-bearing: o ob_eng_tick cria indice unico
-- sobre o retorno da supressao, que faz left join no dono. Duplicata aqui aborta
-- o tick.
--
-- O LEAD DE EMPRESA BLOQUEADA (19-21) e a razao de a funcao existir: na
-- ob_eng_lead_suppression ele sai como 'empresa_bloqueada' (#41) e o opt-out some
-- atras do bloqueio. Aqui ele volta.
--
-- PAR SIMETRICO (28): a ob_eng_load_targets (008) guarda uma copia do predicado de
-- proposito (#53). A asercao roda o mesmo lote pela carga em dry-run e por esta
-- funcao e exige a mesma contagem - e a contagem esperada, para o empate nao ser
-- zero contra zero.
-- =============================================================================
do $suite$
declare
  c_total constant int := 33;

  c_camp constant uuid := '00000000-0000-4000-8000-0000000c2101';
  c_mkt  constant text := '_t21';
  c_acc  constant text := '_t21_conta';

  v_l   uuid[] := array(select gen_random_uuid() from generate_series(1, 24));
  v_seq uuid; v_rot uuid; v_id uuid;
  v_enr uuid[] := array_fill(null::uuid, array[24]);
  v_esperado uuid[]; v_sem_bloq uuid[];
  v_j jsonb;
  v_n int; v_n2 int; v_txt text; v_b boolean;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t21_res(name text, ok boolean, detail text) on commit drop;
  delete from _t21_res;

  -- a funcao devolve o lead?
  create or replace function pg_temp._t21_volta(p_ids uuid[], p_lead uuid)
  returns boolean language sql stable as $h$
    select exists (select 1 from public.ob_lead_opt_out(p_ids) x where x = p_lead)
  $h$;

  -- ============================ CENARIO SINTETICO ===========================
  insert into public.ob_leads (id, first_name, last_name, email, company, linkedin_url)
  select v_l[i], '_t21', 'lead ' || i, '_t21_' || i || '@t21.invalid', 'T21 Corp ' || i,
         'https://www.linkedin.com/in/_t21_' || i
    from generate_series(1, 24) i;

  insert into public.ob_campaigns (id, name, status) values (c_camp, '_t21 campanha', 'paused');
  insert into public.ob_sequences (campaign_id, name, version)
  values (c_camp, '_t21 seq', 'A') returning id into v_seq;

  -- matricula de cada lead que precisa de uma. Status 'active' e o neutro: nao e
  -- fonte de nada. So as de 3, 4, 15, 16, 22 e 23 mudam abaixo. (INTO nao aceita
  -- elemento de array como destino: passa por v_id.)
  for i in 1..24 loop
    if i in (3, 4, 5, 6, 11, 15, 16, 20, 22, 23) then
      insert into public.ob_enrollments (campaign_id, sequence_id, lead_id, status)
      values (c_camp, v_seq, v_l[i], 'active') returning id into v_id;
      v_enr[i] := v_id;
    end if;
  end loop;

  -- 1-2: os booleanos de ob_leads, cada um sozinho
  update public.ob_leads set unsubscribed   = true where id = v_l[1];
  update public.ob_leads set do_not_contact = true where id = v_l[2];
  -- 3-4: a matricula
  update public.ob_enrollments set status = 'unsubscribed'   where id = v_enr[3];
  update public.ob_enrollments set status = 'do_not_contact' where id = v_enr[4];
  -- 5-6: o evento de parada, sobre matricula 'active'
  insert into public.ob_activities (enrollment_id, campaign_id, lead_id, channel, event_type) values
    (v_enr[5], c_camp, v_l[5], 'email', 'enrollment_stopped_unsubscribe'),
    (v_enr[6], c_camp, v_l[6], 'email', 'enrollment_stopped_complaint');
  -- 7-9: a supressao por e-mail, um motivo cada
  insert into public.ob_suppression (type, value, reason) values
    ('email', '_t21_7@t21.invalid', 'unsubscribe'),
    ('email', '_t21_8@t21.invalid', 'complaint'),
    ('email', '_t21_9@t21.invalid', 'manual');
  -- 10: o e-mail do LEAD vem sujo (maiusculas e espaco); a lista guarda minusculas
  update public.ob_leads set email = '  _T21_10@T21.INVALID  ' where id = v_l[10];
  insert into public.ob_suppression (type, value, reason) values ('email', '_t21_10@t21.invalid', 'unsubscribe');
  -- 11: limpo, com matricula e envio normais
  insert into public.ob_activities (enrollment_id, campaign_id, lead_id, channel, event_type)
  values (v_enr[11], c_camp, v_l[11], 'email', 'email_sent');
  -- 12-14: supressao por e-mail com motivo que NAO e opt-out
  insert into public.ob_suppression (type, value, reason) values
    ('email', '_t21_12@t21.invalid', 'bounce'),
    ('email', '_t21_13@t21.invalid', 'concorrente'),
    ('email', '_t21_14@t21.invalid', null);
  -- 15: a familia "ja respondeu", pelas tres fontes
  update public.ob_enrollments set status = 'replied' where id = v_enr[15];
  insert into public.ob_activities (enrollment_id, campaign_id, lead_id, channel, event_type)
  values (v_enr[15], c_camp, v_l[15], 'email', 'enrollment_stopped_reply');
  insert into public.messages_received (lead_id, reply_key) values (v_l[15]::text, '_t21_reply');
  -- 16: a familia bounce (#45)
  update public.ob_enrollments set status = 'bounced' where id = v_enr[16];
  update public.ob_leads set hard_bounced = true where id = v_l[16];
  -- 17-18: supressao com motivo de opt-out, mas de tipo que NAO e e-mail
  insert into public.ob_suppression (type, value, reason) values
    ('linkedin_url', 'https://www.linkedin.com/in/_t21_17', 'unsubscribe'),
    ('domain', 't21dom.invalid', 'manual');
  update public.ob_leads set email = '_t21_18@t21dom.invalid' where id = v_l[18];
  -- 19: e-mail em branco nunca casa, nem com um valor vazio na lista
  update public.ob_leads set email = '   ' where id = v_l[19];
  insert into public.ob_suppression (type, value, reason) values ('email', '', 'manual');
  -- 20: empresa bloqueada por DOMINIO + evento de descadastro
  insert into public.block_company (company_name, domain, blocked, motivo)
  values ('T21 Bloqueada Dominio', 't21bloq.invalid', true, 'cliente');
  update public.ob_leads set email = '_t21_20@t21bloq.invalid' where id = v_l[20];
  insert into public.ob_activities (enrollment_id, campaign_id, lead_id, channel, event_type)
  values (v_enr[20], c_camp, v_l[20], 'email', 'enrollment_stopped_unsubscribe');
  -- 21: empresa bloqueada por NOME (sem e-mail) + booleano
  insert into public.block_company (company_name, blocked, motivo)
  values ('T21 Bloqueada Nome', true, 'cliente');
  update public.ob_leads set email = null, company = 'T21 Bloqueada Nome', unsubscribed = true
   where id = v_l[21];
  -- 22: as quatro fontes no mesmo lead
  update public.ob_leads set unsubscribed = true where id = v_l[22];
  update public.ob_enrollments set status = 'unsubscribed' where id = v_enr[22];
  insert into public.ob_activities (enrollment_id, campaign_id, lead_id, channel, event_type)
  values (v_enr[22], c_camp, v_l[22], 'email', 'enrollment_stopped_unsubscribe');
  insert into public.ob_suppression (type, value, reason) values ('email', '_t21_22@t21.invalid', 'unsubscribe');
  -- 23: sem e-mail, com fonte que nao depende de e-mail
  update public.ob_leads set email = null where id = v_l[23];
  update public.ob_enrollments set status = 'do_not_contact' where id = v_enr[23];
  -- 24: linha de tipo NAO-email cujo valor E o e-mail do lead: o tipo e parte da fonte
  insert into public.ob_suppression (type, value, reason) values ('domain', '_t21_24@t21.invalid', 'unsubscribe');

  -- ############################ CADA FONTE SOZINHA ###########################
  insert into _t21_res values ('01 ob_leads.unsubscribed sozinho marca o lead',
    pg_temp._t21_volta(array[v_l[1]], v_l[1]), null);
  insert into _t21_res values ('02 ob_leads.do_not_contact sozinho marca o lead',
    pg_temp._t21_volta(array[v_l[2]], v_l[2]), null);
  insert into _t21_res values ('03 matricula unsubscribed sozinha marca o lead',
    pg_temp._t21_volta(array[v_l[3]], v_l[3]), null);
  insert into _t21_res values ('04 matricula do_not_contact sozinha marca o lead',
    pg_temp._t21_volta(array[v_l[4]], v_l[4]), null);
  insert into _t21_res values ('05 evento enrollment_stopped_unsubscribe sozinho marca o lead',
    pg_temp._t21_volta(array[v_l[5]], v_l[5]), null);
  insert into _t21_res values ('06 evento enrollment_stopped_complaint sozinho marca o lead',
    pg_temp._t21_volta(array[v_l[6]], v_l[6]), null);
  insert into _t21_res values ('07 ob_suppression email/unsubscribe sozinha marca o lead',
    pg_temp._t21_volta(array[v_l[7]], v_l[7]), null);
  insert into _t21_res values ('08 ob_suppression email/complaint sozinha marca o lead',
    pg_temp._t21_volta(array[v_l[8]], v_l[8]), null);
  insert into _t21_res values ('09 ob_suppression email/manual sozinha marca o lead',
    pg_temp._t21_volta(array[v_l[9]], v_l[9]), null);
  insert into _t21_res values ('10 a supressao casa o e-mail do lead normalizado (maiusculas e espacos)',
    pg_temp._t21_volta(array[v_l[10]], v_l[10]), null);

  -- ############################ O QUE NAO E OPT-OUT ##########################
  insert into _t21_res values ('11 lead limpo, com matricula active e envio, nao volta',
    not pg_temp._t21_volta(array[v_l[11]], v_l[11]), null);
  insert into _t21_res values ('12 ob_suppression email/bounce nao e opt-out (#45)',
    not pg_temp._t21_volta(array[v_l[12]], v_l[12]), null);
  insert into _t21_res values ('13 ob_suppression email com motivo concorrente ou nulo nao e opt-out',
    not pg_temp._t21_volta(array[v_l[13]], v_l[13]) and not pg_temp._t21_volta(array[v_l[14]], v_l[14]), null);
  insert into _t21_res values ('14 ja respondeu (matricula, evento e messages_received) nao e opt-out',
    not pg_temp._t21_volta(array[v_l[15]], v_l[15]), null);
  insert into _t21_res values ('15 bounce (matricula bounced e hard_bounced) nao e opt-out',
    not pg_temp._t21_volta(array[v_l[16]], v_l[16]), null);
  insert into _t21_res values ('16 ob_suppression de tipo linkedin_url nao e fonte (sem mais nem menos, #53)',
    not pg_temp._t21_volta(array[v_l[17]], v_l[17]), null);
  insert into _t21_res values ('17 ob_suppression de tipo domain nao e fonte (sem mais nem menos, #53)',
    not pg_temp._t21_volta(array[v_l[18]], v_l[18]), null);
  insert into _t21_res values ('18 e-mail em branco nao casa com valor vazio na lista',
    not pg_temp._t21_volta(array[v_l[19]], v_l[19]), null);
  insert into _t21_res values ('33 ob_suppression so conta por type=email, mesmo com o valor igual ao e-mail do lead',
    not pg_temp._t21_volta(array[v_l[24]], v_l[24]), null);

  -- ######################## EMPRESA BLOQUEADA COM OPT-OUT ####################
  insert into _t21_res values ('19 lead de empresa bloqueada por DOMINIO com opt-out volta',
    pg_temp._t21_volta(array[v_l[20]], v_l[20]), null);
  insert into _t21_res values ('20 lead de empresa bloqueada por NOME, sem e-mail, com opt-out volta',
    pg_temp._t21_volta(array[v_l[21]], v_l[21]), null);

  select string_agg(motivo, ',' order by motivo), count(*)
    into v_txt, v_n
    from public.ob_eng_lead_suppression(array[v_l[20], v_l[21]]);
  insert into _t21_res values
    ('21 ...e a ob_eng_lead_suppression os devolve como empresa_bloqueada: o motivo unico esconde o opt-out',
     v_n = 2 and v_txt = 'empresa_bloqueada,empresa_bloqueada', format('n=%s motivos=%s', v_n, v_txt));

  -- ################################ ENTRADAS #################################
  select count(*) into v_n from public.ob_lead_opt_out(array[v_l[22]]);
  insert into _t21_res values ('22 lead com as quatro fontes volta uma vez so', v_n = 1, v_n::text);

  insert into _t21_res values ('23 lead sem e-mail com fonte que nao depende de e-mail volta',
    pg_temp._t21_volta(array[v_l[23]], v_l[23]), null);

  v_esperado := array[v_l[1], v_l[2], v_l[3], v_l[4], v_l[5], v_l[6], v_l[7], v_l[8], v_l[9], v_l[10],
                      v_l[20], v_l[21], v_l[22], v_l[23]];
  select count(*) into v_n
    from ((select x from public.ob_lead_opt_out(v_l) x
           except select unnest(v_esperado))
          union all
          (select unnest(v_esperado)
           except select x from public.ob_lead_opt_out(v_l) x)) d;
  select count(*) into v_n2 from public.ob_lead_opt_out(v_l);
  insert into _t21_res values ('24 o lote dos 24 devolve EXATAMENTE os 14 esperados',
    v_n = 0 and v_n2 = 14, format('diferenca=%s devolvidos=%s', v_n, v_n2));

  select count(*) into v_n  from public.ob_lead_opt_out('{}'::uuid[]);
  select count(*) into v_n2 from public.ob_lead_opt_out(null);
  insert into _t21_res values ('25 array vazio e NULL devolvem nada', v_n = 0 and v_n2 = 0,
    format('vazio=%s null=%s', v_n, v_n2));

  select count(*), count(distinct x) into v_n, v_n2
    from public.ob_lead_opt_out(array[v_l[1], v_l[1], v_l[3], v_l[3], v_l[11]]) x;
  insert into _t21_res values ('26 ids repetidos na entrada: um por lead', v_n = 2 and v_n2 = 2,
    format('linhas=%s distintos=%s', v_n, v_n2));

  select count(*), bool_and(x = v_l[1]) into v_n, v_b
    from public.ob_lead_opt_out(array[gen_random_uuid(), null, v_l[1]]) x;
  insert into _t21_res values ('27 id inexistente e elemento NULL sao ignorados', v_n = 1 and v_b,
    format('linhas=%s so_o_lead_1=%s', v_n, v_b));

  -- ############################# PAR SIMETRICO (#53) #########################
  -- O lote sem os dois leads bloqueados: na carga o bloqueio vem antes do opt-out
  -- (#41), e o que se compara aqui sao as FONTES, nao a prioridade. Todos tem
  -- linkedin_url e e-mail distinto, e nenhum e alvo da rotina: nenhum motivo
  -- exclusivo da carga (ja_no_alvo, sem_linkedin, duplicado_pessoa) interfere.
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values (c_mkt, 'America/Sao_Paulo', 9, 18, true, false);
  insert into public.li_senders (unipile_account_id, display_name, market, active, daily_react_cap)
  values (c_acc, '_t21 conta', c_mkt, true, 80);
  insert into public.ob_eng_routines (name, status, market, duration_days, starts_at, max_per_lead, max_per_lead_per_day)
  values ('_t21 rotina', 'paused', c_mkt, 7, now(), 3, 1) returning id into v_rot;
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_rot, c_acc);

  v_sem_bloq := array(select v_l[i] from generate_series(1, 24) i where i not in (20, 21));
  v_j := public.ob_eng_load_targets(v_rot, v_sem_bloq, true);
  select count(*) into v_n from public.ob_lead_opt_out(v_sem_bloq);
  insert into _t21_res values ('28 PAR SIMETRICO: a carga (008) e o dono dao o mesmo opt-out no mesmo lote (12)',
    (v_j#>>'{suprimidos,opt_out}')::int = v_n and v_n = 12,
    format('carga=%s dono=%s resposta=%s', v_j#>>'{suprimidos,opt_out}', v_n, left(v_j::text, 300)));

  -- ############################### CATALOGO ##################################
  select count(*) into v_n
    from pg_proc p join pg_language lg on lg.oid = p.prolang
   where p.oid = 'public.ob_lead_opt_out(uuid[])'::regprocedure
     and lg.lanname = 'sql' and p.provolatile = 's' and p.prosecdef
     and p.proretset and p.prorettype = 'uuid'::regtype
     and exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%');
  insert into _t21_res values ('29 assinatura: sql, stable, security definer, setof uuid, search_path fixo',
    v_n = 1, v_n::text);

  select array_to_string(p.proacl, ' ') into v_txt
    from pg_proc p where p.oid = 'public.ob_lead_opt_out(uuid[])'::regprocedure;
  insert into _t21_res values ('30 grants: service_role executa; anon, authenticated e PUBLIC nao',
    has_function_privilege('service_role', 'public.ob_lead_opt_out(uuid[])', 'EXECUTE')
    and not has_function_privilege('anon', 'public.ob_lead_opt_out(uuid[])', 'EXECUTE')
    and not has_function_privilege('authenticated', 'public.ob_lead_opt_out(uuid[])', 'EXECUTE')
    and not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                     where p.oid = 'public.ob_lead_opt_out(uuid[])'::regprocedure
                       and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
    v_txt);

  -- chamar de verdade com o papel. O `raise` final desfaz o SET LOCAL ROLE junto
  -- com a subtransacao; as variaveis plpgsql sobrevivem ao desfazer.
  v_txt := null;
  begin
    set local role anon;
    perform public.ob_lead_opt_out(array[v_l[1]]);
    v_txt := 'SEM_ERRO';
    raise exception '_t21_desfaz';
  exception when others then
    if sqlerrm <> '_t21_desfaz' then v_txt := sqlstate; end if;
  end;
  insert into _t21_res values ('31 anon chamando recebe 42501', v_txt = '42501', v_txt);

  v_n := null; v_txt := null;
  begin
    set local role service_role;
    select count(*) into v_n from public.ob_lead_opt_out(v_l);
    v_txt := 'SEM_ERRO';
    raise exception '_t21_desfaz';
  exception when others then
    if sqlerrm <> '_t21_desfaz' then v_txt := sqlstate || ' :: ' || sqlerrm; end if;
  end;
  insert into _t21_res values ('32 service_role chamando recebe os 14 (o security definer le por cima do RLS)',
    v_txt = 'SEM_ERRO' and v_n = 14, format('%s n=%s', v_txt, v_n));

  -- ============================ PLACAR (#48) ================================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _t21_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t21_res where not ok;
  raise exception E'PLACAR 021 (ob_lead_opt_out): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
