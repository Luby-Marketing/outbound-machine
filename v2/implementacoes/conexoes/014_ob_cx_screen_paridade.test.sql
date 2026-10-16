-- =============================================================================
-- 014_ob_cx_screen_paridade.test.sql - Tarefa 4.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- PARIDADE do veredito de empresa: ob_cx_block_match (a regra da triagem para quem nao tem
-- lead) x ob_eng_lead_suppression (o dono unico), linha a linha (contrato CX-10).
--
-- MESMA POPULACAO E MESMO NIVEL: leads SEM e-mail (a definicao do dono:
-- nullif(lower(btrim(email)),'') is null), onde o dono casa por NOME. Comparar nome x
-- dominio passaria por motivo errado. Entrada da regra nova = ob_leads.company, sem site.
--   dono  : motivo = 'empresa_bloqueada' (e o primeiro da prioridade dele, #41 - sai sempre
--           que a empresa casa, com ou sem opt-out)
--   regra : existe linha em ob_cx_block_match(array[company], null)
--
-- Os positivos reais sao poucos (6 antes da Luby entrar na lista), entao a suite tambem:
--   * monta fixtures sinteticas com o veredito ESPERADO dos dois lados (nao so "iguais");
--   * muda o nome de uma empresa bloqueada na fixture: os dois lados mudam JUNTOS (prova que
--     a comparacao e guiada pelo dado, e que os dois leem a mesma fonte);
--   * roda tres MUTANTES da regra (copias em pg_temp do corpo vivo, com uma troca): usar
--     b.name_norm (a armadilha do CX-11), comparar sem norm_name, ignorar blocked. Cada um
--     TEM de divergir - e no lead da fixture que ele deveria pegar.
--
-- TERMINA EM `raise exception` (rollback). Nao apaga linha. So le producao + fixture zzt14.
-- =============================================================================
do $suite$
declare
  c_total  constant int := 6;
  v_ok     int := 0;
  v_caso   text;
  v_src    text;
  v_mut    text;
  v_pop    int; v_pos_d int; v_pos_r int; v_div int;
  v_real   text;
  v_got    text;
  v_exp    text;
  v_m      record;
begin
  -- Veredito dos dois lados para TODA a populacao sem e-mail; p_fn = a regra a comparar.
  create function pg_temp._t14_par(p_fn text)
  returns table (lead_id uuid, tag text, dono boolean, regra boolean)
  language plpgsql as $f$
  begin
    return query execute format($q$
      with pop as (
        select l.id, l.company, substring(l.linkedin_url from 'zzt14-(l\d+)') as tag
          from public.ob_leads l
         where nullif(lower(btrim(l.email)), '') is null
      ),
      dono as (
        select s.lead_id from public.ob_eng_lead_suppression(array(select id from pop)) s
         where s.motivo = 'empresa_bloqueada'
      )
      select p.id, p.tag,
             exists (select 1 from dono d where d.lead_id = p.id),
             exists (select 1 from %s(array[p.company], null))
        from pop p $q$, p_fn);
  end $f$;

  create function pg_temp._t14_tags(p_fn text, p_lado text) returns text
  language sql as $f$
    select coalesce(string_agg(tag, ',' order by tag), '-')
      from pg_temp._t14_par(p_fn)
     where tag is not null and case p_lado when 'dono' then dono when 'regra' then regra
                                           else dono is distinct from regra end
  $f$;

  -- ============================ a populacao real ============================
  v_caso := '01 populacao REAL sem e-mail: veredito de empresa identico ao do dono, linha a linha';
  select count(*), count(*) filter (where dono), count(*) filter (where regra), count(*) filter (where dono is distinct from regra)
    into v_pop, v_pos_d, v_pos_r, v_div
    from pg_temp._t14_par('public.ob_cx_block_match');
  v_real := format('populacao=%s positivos_dono=%s positivos_regra=%s divergentes=%s', v_pop, v_pos_d, v_pos_r, v_div);
  if v_div <> 0 or v_pos_d < 6 or v_pop < 2000 then
    raise exception 'FALHOU %: %', v_caso, v_real;
  end if;
  v_ok := v_ok + 1;

  -- ============================ fixture ============================
  insert into public.block_company (company_name, domain, motivo, market, blocked, origem, atualizado_por) values
    ('Zzt14 Alfa Holdings S.A.', 'zzt14alfa.com', 'cliente',    'br', true,  'manual', 'suite-014'),
    ('Zzt14 Beta',               null,            'parceiro',   'us', true,  'manual', 'suite-014'),
    ('Zzt14 Gama',               'zzt14gama.com', 'ex-cliente', 'us', false, 'manual', 'suite-014');
  insert into public.ob_leads (linkedin_url, email, company) values
    ('https://www.linkedin.com/in/zzt14-l1', null, 'ZZT14 ALFA, Inc.'),        -- sim (sufixo, caixa, pontuacao)
    ('https://www.linkedin.com/in/zzt14-l2', null, 'zzt14-alfa'),              -- sim (hifen vira espaco)
    ('https://www.linkedin.com/in/zzt14-l3', null, 'Zzt14 Alfa Brasil'),       -- nao (outro nome)
    ('https://www.linkedin.com/in/zzt14-l4', null, 'Zzt14 Beta LLC'),          -- sim (linha sem dominio)
    ('https://www.linkedin.com/in/zzt14-l5', null, 'Zzt14 Gama'),              -- nao (desbloqueada)
    ('https://www.linkedin.com/in/zzt14-l6', null, null),                      -- nao (sem empresa)
    ('https://www.linkedin.com/in/zzt14-l7', null, '   '),                     -- nao (empresa em branco)
    ('https://www.linkedin.com/in/zzt14-l8', '  ', 'Zzt14 Beta'),              -- sim (e-mail em branco = sem e-mail)
    ('https://www.linkedin.com/in/zzt14-l9', 'x@zzt14alfa.com', 'Outra');      -- FORA da populacao (tem e-mail)

  v_caso := '02 fixture: os dois lados dao o veredito ESPERADO (l1,l2,l4,l8), e o lead com e-mail fica fora da populacao';
  v_exp := 'l1,l2,l4,l8';
  v_got := pg_temp._t14_tags('public.ob_cx_block_match', 'dono') || ' | ' || pg_temp._t14_tags('public.ob_cx_block_match', 'regra')
           || ' | ' || pg_temp._t14_tags('public.ob_cx_block_match', 'diverge');
  if v_got <> v_exp || ' | ' || v_exp || ' | -'
     or exists (select 1 from pg_temp._t14_par('public.ob_cx_block_match') where tag = 'l9') then
    raise exception 'FALHOU %: dono | regra | diverge = %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '03 mudar o nome em block_company muda os DOIS lados juntos (a comparacao e guiada pelo dado)';
  update public.block_company set company_name = 'Zzt14 Omega' where company_name = 'Zzt14 Alfa Holdings S.A.';
  v_got := pg_temp._t14_tags('public.ob_cx_block_match', 'dono') || ' | ' || pg_temp._t14_tags('public.ob_cx_block_match', 'regra')
           || ' | ' || pg_temp._t14_tags('public.ob_cx_block_match', 'diverge');
  if v_got <> 'l4,l8 | l4,l8 | -' then
    raise exception 'FALHOU %: dono | regra | diverge = %', v_caso, v_got;
  end if;
  update public.block_company set company_name = 'Zzt14 Alfa Holdings S.A.' where company_name = 'Zzt14 Omega';
  v_ok := v_ok + 1;

  -- ============================ mutantes ============================
  select prosrc into v_src from pg_proc where oid = 'public.ob_cx_block_match(text[], text)'::regprocedure;
  for v_m in
    select * from (values
      ('04', 'b.name_norm no lugar de norm_name(b.company_name) (armadilha do CX-11)',
             'public.norm_name(b.company_name) = any (e.nomes)', 'b.name_norm = any (e.nomes)', 'l1,l2'),
      ('05', 'entrada so com lower/btrim, sem norm_name',
             'select public.norm_name(u.x) as n', 'select lower(btrim(u.x)) as n', 'l1,l2,l4'),
      ('06', 'ignora blocked (empresa liberada volta a bloquear)',
             'where b.blocked', 'where true', 'l5')
    ) t(n, nome, de, para, pega)
  loop
    v_caso := v_m.n || ' MUTANTE: ' || v_m.nome || ' - a paridade TEM de divergir em ' || v_m.pega;
    v_mut := replace(v_src, v_m.de, v_m.para);
    if v_mut = v_src then
      raise exception 'FALHOU %: o trecho a trocar nao existe no corpo vivo (mutante vazio)', v_caso;
    end if;
    execute format('create function pg_temp._t14_m%s(p_names text[], p_website text default null) '
                   'returns table (block_company_id uuid, nivel text) language sql stable as %L', v_m.n, v_mut);
    v_got := pg_temp._t14_tags('pg_temp._t14_m' || v_m.n, 'diverge');
    if v_got <> v_m.pega then
      raise exception 'FALHOU %: divergiu em [%]', v_caso, v_got;
    end if;
    v_ok := v_ok + 1;
  end loop;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 014: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 014 (paridade empresa: triagem x dono): %/% OK [real: %; corpo md5 %]. SUITE ENCERRADA COM ROLLBACK.',
    v_ok, c_total, v_real, md5(v_src);
end
$suite$;
