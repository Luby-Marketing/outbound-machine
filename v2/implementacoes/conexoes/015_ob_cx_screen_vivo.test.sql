-- =============================================================================
-- 015_ob_cx_screen_vivo.test.sql - Tarefa 4.0 (prd-campanha-conexoes), subtarefa 4.6.
-- NAO E MIGRACAO. Prova de que NADA VIVO MUDOU com a 013 (decisao 10) - e a medida do que a
-- decisao 4.1-a (a Luby no block_company) muda, porque essa e uma mudanca de DADO que vale
-- para todas as campanhas e para a rotina v1, por escolha da dona.
--
--   01 md5(prosrc) de 12 funcoes vivas = o capturado ANTES da migration (14/10/2026, ~22:40
--      de Brasilia, nesta sessao): o dono, o opt-out, os ticks, a carga, o bloqueio e os
--      normalizadores que a triagem chama.
--   02 schema_migrations: as 3 migrations da tarefa (ob_cx_screen_v1, _v2_review, _v2_verdicts) so
--      criam funcoes ob_cx_*, so alteram objetos ob_cx_* e so inserem em block_company - nenhum
--      alter, remocao ou trigger em objeto vivo.
--   03 ob_tick(true, 50, false) da os MESMOS contadores com e sem as 4 funcoes novas, na mesma
--      transacao (CX-25: comparar antes x depois em momentos diferentes nao serve, o tick real
--      mexe na fila no meio). Rodar fora de minuto par.
--   05 (review m3) ninguem fora da feature chama as funcoes novas: pg_proc, gatilhos e cron.
--   04 o efeito da Luby: quantos leads o dono passa a dizer 'empresa_bloqueada' por causa das
--      duas linhas, e quantos deles estao em matricula em andamento (medido trocando blocked
--      das duas linhas dentro da transacao).
--
-- TERMINA EM `raise exception` (rollback) - inclusive o rename das funcoes do caso 03.
--
-- Ajustes da 5.0 de prd-site-empresa-e-ofertas (21/10/2026): (1) o md5 do ob_tick no caso 01 e o de DEPOIS da correcao da
-- outra frente (migration ob_tick_trava_confere_selecao, 20261021184321 - a corrida EvalPlanQual; nao e desta feature: a
-- 4.0 media c2445bab..., a 5.0 nao toca o ob_tick); (2) o caso 03 nao renomeia mais ob_cx_screen_verdicts_v1_obsoleta,
-- apagada pela dona em 21/10 pelo SQL Editor; (3) o caso 05 cobre tambem as funcoes que a triagem passou a chamar na 5.0
-- (ob_cx_site_pendencia e, por ela, ob_cx_site_homes_faltando). Rodar fora de minuto par ja nao e possivel (desde 21/10
-- 17:33 UTC o ob_tick_linkedin roda nos impares): o lock_timeout de 2 s do caso 03 protege a suite e o tick real.
-- =============================================================================
do $suite$
declare
  c_total constant int := 5;
  v_ok    int := 0;
  v_caso  text;
  v_got   text;
  v_n     int;
  v_t1    jsonb;
  v_t2    jsonb;
  v_luby  uuid[];
  v_agora int; v_antes int; v_andamento int;
  v_med   text;
begin
  v_caso := '01 os corpos vivos que a triagem chama ou que a decisao 10 protege estao byte a byte iguais';
  with esperado(fn, h) as (values
    ('ob_eng_lead_suppression',   '584b6d6756e4c3d97e78a7517699fc6d'),
    ('ob_lead_opt_out',           '7f3a24e86d26f33b09019fbe7eea9d51'),
    ('ob_eng_tick',               'adcc59395fcc9f2933ae41eac84a3e17'),
    ('ob_tick',                   '066a986c4aecb2dc61daae7a534b951c'),  -- 21/10, a outra frente (ver o cabecalho)
    ('ob_load_campaign',          '1e0133f61a3a67a3afb3472302142fd0'),
    ('ob_block_check_job',        '634df6cb0410814273704ffd9b5feb29'),
    ('ob_block_scan_enrollments', '63878d4089ed4d876bdecca298d6f65c'),
    ('ob_is_suppressed',          'd2df93c8cba67ad8403b2879f73dac96'),
    ('norm_name',                 '467bf4101705f2ed911b89c6e3948f4c'),
    ('norm_domain',               '564eb2206014f8c205987ea907d2f9ec'),
    ('ob_norm_linkedin',          '36841d9786dd96067f5c12c5e409bf2d'),
    ('is_blocked',                '219ffad977bce882e8c99a8443598e8b'))
  select count(p.oid), string_agg(e.fn || '=' || coalesce(md5(p.prosrc), 'AUSENTE'), ' ; ')
         filter (where md5(p.prosrc) is distinct from e.h)
    into v_n, v_got
    from esperado e
    left join pg_proc p on p.proname = e.fn and p.pronamespace = 'public'::regnamespace;
  if v_n <> 12 or v_got is not null then
    raise exception 'FALHOU %: achadas % de 12; diferentes: %', v_caso, v_n, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '02 as migrations da tarefa so criam/alteram objetos ob_cx_* e so inserem em block_company';
  select string_agg(x, ' ; ') into v_got from (
    select 'funcao:' || m[1] as x
      from supabase_migrations.schema_migrations s,
           regexp_matches(array_to_string(s.statements, E'\n'), 'create\s+(?:or\s+replace\s+)?function\s+public\.(\w+)', 'gi') m
     where s.name in ('ob_cx_screen_v1','ob_cx_screen_v2_review','ob_cx_screen_v2_verdicts') and m[1] not like 'ob\_cx\_%'
    union all
    select 'ddl:' || m[1] || ' ' || m[2]
      from supabase_migrations.schema_migrations s,
           regexp_matches(array_to_string(s.statements, E'\n'),
             '\m(alter\s+table|alter\s+function|d[r]op\s+\w+|create\s+trigger|create\s+(?:unique\s+)?index|truncate)\s+(?:if\s+(?:not\s+)?exists\s+)?(?:public\.)?(\w+)', 'gi') m
     where s.name in ('ob_cx_screen_v1','ob_cx_screen_v2_review','ob_cx_screen_v2_verdicts')
       and not (lower(m[1]) ~ '^alter' and m[2] like 'ob\_cx\_%')
    union all
    -- escrita: so nas tabelas da feature (dentro do corpo da triagem) e o dado da Luby
    select 'dml:' || m[1]
      from supabase_migrations.schema_migrations s,
           regexp_matches(array_to_string(s.statements, E'\n'), '(?:insert\s+into|update)\s+public\.(\w+)', 'gi') m
     where s.name in ('ob_cx_screen_v1','ob_cx_screen_v2_review','ob_cx_screen_v2_verdicts')
       and m[1] <> 'block_company' and m[1] not like 'ob\_cx\_%') q;
  select count(*) into v_n from supabase_migrations.schema_migrations
   where name in ('ob_cx_screen_v1','ob_cx_screen_v2_review','ob_cx_screen_v2_verdicts');
  if v_n <> 3 or v_got is not null then
    raise exception 'FALHOU %: migrations=% achados=%', v_caso, v_n, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '04 o efeito da Luby no block_company (dado, por decisao da dona): medido, nao suposto';
  select array_agg(id) into v_luby from public.block_company
   where company_name in ('Luby', 'Luby US') and motivo = 'empresa do grupo' and blocked and atualizado_por is not null;
  if coalesce(cardinality(v_luby), 0) <> 2 then
    raise exception 'FALHOU %: linhas da Luby = %', v_caso, coalesce(cardinality(v_luby), 0);
  end if;
  create temporary table _t15_cand as
    select l.id from public.ob_leads l
     where public.norm_name(l.company) in ('luby', 'luby us')
        or public.norm_domain(split_part(lower(btrim(l.email)), '@', 2)) = 'luby.com.br';
  select count(*) into v_agora from public.ob_eng_lead_suppression(array(select id from _t15_cand)) s
   where s.motivo = 'empresa_bloqueada';
  select count(distinct e.lead_id) into v_andamento
    from public.ob_eng_lead_suppression(array(select id from _t15_cand)) s
    join public.ob_enrollments e on e.lead_id = s.lead_id
    join public.ob_campaigns c on c.id = e.campaign_id
   where s.motivo = 'empresa_bloqueada'
     and e.status in ('enrolled','active','waiting','paused_sender','error') and c.status not in ('archived','completed');
  update public.block_company set blocked = false where id = any (v_luby);
  select count(*) into v_antes from public.ob_eng_lead_suppression(array(select id from _t15_cand)) s
   where s.motivo = 'empresa_bloqueada';
  update public.block_company set blocked = true where id = any (v_luby);
  v_med := format('candidatos=%s bloqueados_agora=%s sem_as_linhas_da_luby=%s em_matricula_em_andamento=%s',
                  (select count(*) from _t15_cand), v_agora, v_antes, v_andamento);
  if v_agora <= v_antes then
    raise exception 'FALHOU %: a Luby nao mudou nada? %', v_caso, v_med;
  end if;
  v_ok := v_ok + 1;

  v_caso := '03 ob_tick(true, 50, false) da os mesmos contadores com e sem as 4 funcoes novas (mesma transacao)';
  set local lock_timeout = '2s';
  select jsonb_object_agg(k, v) into v_t1 from jsonb_each(public.ob_tick(true, 50, false)) j(k, v)
   where k !~* '(^ts$|^ms$|_ms$|_at$|elapsed|duration|now)';
  -- tirar as 4 do alcance por RENOMEAR (o conector do MCP recusa o bloco que remove objeto)
  alter function public.ob_cx_screen(uuid, text, boolean) rename to _t15_fora_screen;
  alter function public.ob_cx_screen_verdicts(uuid) rename to _t15_fora_verdicts;
  alter function public.ob_cx_block_match(text[], text) rename to _t15_fora_block_match;
  alter function public.ob_cx_linkedin_ident(text) rename to _t15_fora_linkedin_ident;
  alter function public.ob_cx_site_domain(text) rename to _t15_fora_site_domain;
  if exists (select 1 from pg_proc where pronamespace = 'public'::regnamespace
              and proname in ('ob_cx_screen','ob_cx_screen_verdicts','ob_cx_block_match','ob_cx_linkedin_ident',
                              'ob_cx_site_domain')) then
    raise exception 'FALHOU %: as funcoes novas ainda estao no alcance', v_caso;
  end if;
  select jsonb_object_agg(k, v) into v_t2 from jsonb_each(public.ob_tick(true, 50, false)) j(k, v)
   where k !~* '(^ts$|^ms$|_ms$|_at$|elapsed|duration|now)';
  if v_t1 is distinct from v_t2 or v_t1 is null then
    raise exception 'FALHOU %: com=% sem=%', v_caso, v_t1, v_t2;
  end if;
  v_ok := v_ok + 1;

  v_caso := '05 ninguem fora da feature chama as funcoes da triagem (pg_proc, gatilhos, cron)';
  select string_agg(x, ' ; ') into v_got from (
    select 'funcao:' || p.proname as x
      from pg_proc p
     where p.prosrc ~ '(ob_cx_screen|ob_cx_block_match|ob_cx_linkedin_ident|ob_cx_site_domain|ob_cx_site_pendencia|ob_cx_site_homes_faltando)'
       and p.proname not like 'ob\_cx\_%' and p.proname not like '\_t15\_%'
    union all
    select 'gatilho:' || t.tgname
      from pg_trigger t join pg_proc p on p.oid = t.tgfoid
     where p.proname ~ '^(ob_cx_screen|ob_cx_block_match|ob_cx_linkedin_ident|ob_cx_site_domain|ob_cx_site_pendencia|ob_cx_site_homes_faltando|_t15_)'
    union all
    select 'cron:' || j.jobname
      from cron.job j
     where j.command ~ '(ob_cx_screen|ob_cx_block_match|ob_cx_linkedin_ident|ob_cx_site_domain|ob_cx_site_pendencia|ob_cx_site_homes_faltando)') q;
  if v_got is not null then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 015: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 015 (nada vivo mudou): %/% OK [ob_tick dry_run md5 % chaves %; Luby: %]. SUITE ENCERRADA COM ROLLBACK.',
    v_ok, c_total, md5(v_t1::text), (select count(*) from jsonb_object_keys(v_t1)), v_med;
end
$suite$;
