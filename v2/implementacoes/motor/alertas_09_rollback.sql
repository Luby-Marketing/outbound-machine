-- =============================================================================
-- alertas_09_rollback.sql  |  desfaz a tarefa 9.0 de prd-alertas-acionaveis (K4) — as duas migrações:
--   alertas_09b_tirar_supressao_1_bounce  → recoloca as 10 supressões do lote k4_2026-11-09 (mesmo id, mesma data,
--                                           mesmo detalhe), lidas de ob_email_supressao_desfeita;
--   alertas_09_endereco_2o_bounce         → troca inversa nos 3 corpos (rotina 8a16d920… → b556affc…, carga de 2 args
--                                           14722782… → a8bffb70…, de 3 args 94458aa8… → e0106b0a…) e as 2 funções
--                                           novas RENOMEADAS com o sufixo _rb09_<relógio> e fechadas (o apply_migration
--                                           recusa DROP; o nome livre deixa a 9.0 reaplicável).
--   e, por último, volta o cursor da higiene (ob_email_higiene_cursor 'principal') para antes da publicação, para a
--   rotina antiga RELER o que a 9.0 julgou enquanto esteve no ar: o 1º bounce entrega_recente que ela deixou como
--   aguardar_2o_bounce, e que a regra antiga suprimiria, já ficou atrás do cursor; sem este passo, ninguém o relê.
--   O ponto: 2026-11-09 20:19:00 UTC, o fim da leitura (v_ate = início − 1 min) da última rodada com o corpo antigo
--   (cron 127 de 20:20:00.16; a 9.0 foi publicada às 20:20:36 e a 1ª rodada nova, às 20:30, leu a partir dali).
--   A releitura é idempotente (I01 da 09, I02 da 04): domínio e endereço já suprimidos viram "já", reclamação já
--   registrada é pulada pela alert_key. Só volta se o cursor estiver adiante desse ponto (par created_at, id).
-- REPETÍVEL: cada passo confere o estado antes — corpo já no md5 antigo = pula; função nova já renomeada = pula;
--   supressão já presente = pula (on conflict do nothing); cursor já no ponto ou antes = pula. Corpo num terceiro md5
--   = aborta tudo.
-- LGPD: se um titular pediu exclusão, apagar a linha dele em ob_email_supressao_desfeita ANTES de rodar este arquivo
--   (o passo 1 recoloca em ob_suppression tudo o que está no lote). Canal e ordem: runbook, seção da higiene.
-- A tabela ob_email_supressao_desfeita fica (é o registro do que saiu e voltou); o dono decide o que fazer com ela.
-- Rodar por apply_migration (gesto da Karime) fora de :00/:15/:30/:45 ±2 min e fora dos minutos x0 do cron 127.
-- Nada aqui rematricula ninguém nem toca ob_enrollments, ob_leads, campanhas ou crons (o cursor é da higiene).
-- =============================================================================

-- 1) as supressões do lote voltam (se a 09b rodou)
do $rb_linhas$
declare
  v_n integer := 0;
  v_t integer := 0;
begin
  if to_regclass('public.ob_email_supressao_desfeita') is not null then
    execute $q$
      insert into public.ob_suppression
      select (jsonb_populate_record(null::public.ob_suppression, d.linha)).*
        from public.ob_email_supressao_desfeita d
       where d.lote = 'k4_2026-11-09'
      on conflict do nothing$q$;
    get diagnostics v_n = row_count;
    execute $q$select count(*) from public.ob_email_supressao_desfeita d
                where d.lote = 'k4_2026-11-09'
                  and exists (select 1 from public.ob_suppression s where s.id = (d.linha ->> 'id')::uuid)$q$ into v_t;
    raise warning 'alertas_09_rollback: % supressão(ões) recolocada(s); % do lote presentes', v_n, v_t;
  else
    raise warning 'alertas_09_rollback: sem ob_email_supressao_desfeita (a 09b não rodou): nada a recolocar';
  end if;
end;
$rb_linhas$;

-- 2) os corpos voltam ao da 4.0 (troca inversa; prova = md5 de antes)
create or replace function pg_temp._rb09_desfaz(p_sig regprocedure, p_md5_novo text, p_md5_antigo text, p_trocas text[])
returns text
language plpgsql
as $p$
declare
  v_src  text;
  v_rev  text;
  v_def  text;
  v_attr text;
  v_i    int;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p where p.oid = p_sig;
  if md5(v_src) = p_md5_antigo then
    return 'já no corpo antigo';
  end if;
  if md5(v_src) is distinct from p_md5_novo then
    raise exception '%: md5 % não é o da 9.0 (%) nem o antigo (%): rollback abortado', p_sig, md5(v_src), p_md5_novo, p_md5_antigo;
  end if;
  v_rev := v_src;
  for v_i in reverse array_length(p_trocas, 1) / 2 .. 1 loop
    if (length(v_rev) - length(replace(v_rev, p_trocas[2 * v_i], ''))) / length(p_trocas[2 * v_i]) <> 1 then
      raise exception '%: trecho novo % não aparece exatamente 1 vez: rollback abortado', p_sig, v_i;
    end if;
    v_rev := replace(v_rev, p_trocas[2 * v_i], p_trocas[2 * v_i - 1]);
  end loop;
  if md5(v_rev) <> p_md5_antigo then
    raise exception '%: a troca inversa não dá o corpo antigo: rollback abortado', p_sig;
  end if;
  v_def := pg_get_functiondef(p_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception '%: corpo não encontrado 1 vez na definição: rollback abortado', p_sig;
  end if;
  execute replace(v_def, v_src, v_rev);
  if (select md5(p.prosrc) from pg_proc p where p.oid = p_sig) <> p_md5_antigo then
    raise exception '%: o corpo gravado não é o antigo', p_sig;
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = p_sig) <> v_attr then
    raise exception '%: atributos ou grants mudaram', p_sig;
  end if;
  return 'voltou ao corpo antigo';
end;
$p$;

create or replace function pg_temp._rb09_trocas_carga()
returns text[]
language sql
as $tc$
  select array[$c1$  ), dom as (
    select ev.dominio,
$c1$, $d1$  ), endb as (
    -- tarefa 9.0 (K4): por endereço, o maior número de envios distintos com bounce de domínio morto numa janela de
    -- ob_email_endereco_limites() que termina num bounce dele (até ele, inclusive), dentro da janela da carga — a
    -- mesma conta da rotina
    select e1.dominio, e1.endereco, max(e1.n)::int as bounces
      from (select a.dominio, a.endereco,
                   (select count(distinct coalesce(b.provider_message_id, b.event_id::text))
                      from ev b
                     where b.endereco = a.endereco
                       and b.ts >= a.ts - (select l.janela from public.ob_email_endereco_limites() l)
                       and (b.ts, b.event_id) <= (a.ts, a.event_id)) as n
              from ev a) e1
     group by e1.dominio, e1.endereco
  ), dom as (
    select ev.dominio,
$d1$,
  $c2$           array_agg(distinct ev.endereco)                                 as ends
      from ev group by ev.dominio
$c2$, $d2$           array_agg(distinct ev.endereco)                                 as ends,
           (select jsonb_object_agg(b.endereco, b.bounces) from endb b where b.dominio = ev.dominio) as bounces_endereco
      from ev group by ev.dominio
$d2$,
  $c3$           'ends', to_jsonb(x.ends)) order by$c3$, $d3$           'ends', to_jsonb(x.ends),
           'bounces_endereco', x.bounces_endereco) order by$d3$,
  $c4$'excecao', split_part(d ->> 'decisao', ':', 2), 'fonte', 'carga')
      from jsonb_array_elements(v_doms) d
     cross join lateral jsonb_array_elements_text(d -> 'ends') a(endereco)
     where d ->> 'decisao' like 'so_endereco:%'
$c4$, $d4$'excecao', split_part(d ->> 'decisao', ':', 2), 'fonte', 'carga',
                              'bounces_endereco', (d -> 'bounces_endereco' ->> a.endereco)::int)
      from jsonb_array_elements(v_doms) d
     cross join lateral jsonb_array_elements_text(d -> 'ends') a(endereco)
     where d ->> 'decisao' like 'so_endereco:%'
       and public.ob_email_endereco_decisao(split_part(d ->> 'decisao', ':', 2),
                                            (d -> 'bounces_endereco' ->> a.endereco)::int) = 'suprimir_endereco'
$d4$,
  $c5$                 'enderecos_so_endereco', coalesce(sum((d ->> 'enderecos')::int) filter (where d ->> 'decisao' like 'so_endereco:%'), 0),
$c5$, $d5$                 'enderecos_so_endereco', coalesce(sum((d ->> 'enderecos')::int) filter (where d ->> 'decisao' like 'so_endereco:%'), 0),
                 'enderecos_aguardando_2o_bounce', (select count(*)::int from jsonb_array_elements(v_doms) d2
                     cross join lateral jsonb_each_text(coalesce(d2 -> 'bounces_endereco', '{}'::jsonb)) b
                    where d2 ->> 'decisao' like 'so_endereco:%'
                      and public.ob_email_endereco_decisao(split_part(d2 ->> 'decisao', ':', 2), b.value::int) = 'aguardar_2o_bounce'),
$d5$,
  $c6$jsonb_agg(d - 'ends')$c6$, $d6$jsonb_agg(d - 'ends' - 'bounces_endereco')$d6$]
$tc$;

select pg_temp._rb09_desfaz('public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)'::regprocedure,
  '8a16d92034aca0baaa772a962f2591c2', 'b556affcde073a53e03caa8a2f148efc',
  array[$t1$  v_falhou_us jsonb := '{}'::jsonb;
$t1$, $u1$  v_falhou_us jsonb := '{}'::jsonb;
  -- tarefa 9.0 (K4): os bounces de domínio morto de cada endereço da rodada, inclusive os de rodadas anteriores
  v_bounces_end jsonb := '{}'::jsonb;
  v_janela_end interval := (select l.janela from public.ob_email_endereco_limites() l);
  v_nb      integer;
  v_aguarda integer := 0;
$u1$,
  $t2$                                  where x ->> 'categoria' = 'invalido_dominio')) f;
  end if;
$t2$, $u2$                                  where x ->> 'categoria' = 'invalido_dominio')) f;
    -- tarefa 9.0 (K4): os bounces de domínio morto dos endereços da rodada desde uma janela antes do mais antigo
    -- deles até o fim da leitura. O 1º bounce de um endereço fica no email_events (que guarda tudo); o cursor já
    -- passou por ele, e é esta releitura que o encontra. Fica só na memória da rodada (nenhum endereço gravado).
    select coalesce(jsonb_object_agg(b.endereco, b.envios), '{}'::jsonb) into v_bounces_end
      from (select e.endereco,
                   jsonb_agg(jsonb_build_object('ts', e.ts, 'id', e.event_id,
                                                'envio', coalesce(e.provider_message_id, e.event_id::text))
                             order by e.ts, e.event_id) as envios
              from public.ob_email_higiene_eventos_v2(
                     (select min((x ->> 'ts')::timestamptz) from jsonb_array_elements(v_evs) x
                       where x ->> 'categoria' = 'invalido_dominio') - v_janela_end,
                     null, v_ate, 1000000) e
             where e.tipo = 'bounce' and e.categoria = 'invalido_dominio'
               and e.endereco in (select x ->> 'endereco' from jsonb_array_elements(v_evs) x
                                   where x ->> 'categoria' = 'invalido_dominio')
             group by e.endereco) b;
  end if;
$u2$,
  $t3$'acao', 'endereco_ja_suprimido', 'excecao', v_exc);
          continue;
        end if;
$t3$, $u3$'acao', 'endereco_ja_suprimido', 'excecao', v_exc);
          continue;
        end if;
        -- tarefa 9.0 (K4): envios distintos deste endereço com bounce de domínio morto em [r.ts − janela, r.ts], até
        -- este evento (inclusive). Na exceção entrega_recente só o 2º suprime; o 1º fica na lista e no email_events.
        v_nb := (select count(distinct b ->> 'envio')::int
                   from jsonb_array_elements(coalesce(v_bounces_end -> r.endereco, '[]'::jsonb)) b
                  where (b ->> 'ts')::timestamptz >= r.ts - v_janela_end
                    and ((b ->> 'ts')::timestamptz, (b ->> 'id')::uuid) <= (r.ts, r.event_id));
        if public.ob_email_endereco_decisao(v_exc, v_nb) = 'aguardar_2o_bounce' then
          v_aguarda := v_aguarda + 1;
          v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'ts', r.ts, 'dominio', r.dominio, 'acao', 'aguardar_2o_bounce',
                                                   'excecao', v_exc, 'bounces_endereco', v_nb, 'regiao', r.regiao);
          continue;
        end if;
$u3$,
  $t4$'dominio', r.dominio, 'excecao', v_exc, 'regiao', r.regiao, 'fonte', 'higiene'))$t4$,
  $u4$'dominio', r.dominio, 'excecao', v_exc, 'bounces_endereco', v_nb, 'regiao', r.regiao, 'fonte', 'higiene'))$u4$,
  $t5$    'excecoes', v_exc_n,
$t5$, $u5$    'excecoes', v_exc_n,
    'enderecos_aguardando_2o_bounce', v_aguarda,
$u5$,
  $t6$'acao', 'suprimir_endereco', 'excecao', v_exc, 'regiao', r.regiao);$t6$,
  $u6$'acao', 'suprimir_endereco', 'excecao', v_exc, 'bounces_endereco', v_nb, 'regiao', r.regiao);$u6$]);
select pg_temp._rb09_desfaz('public.ob_email_higiene_carga(timestamptz, boolean)'::regprocedure,
  '14722782d1a2901f782906ce88cdd868', 'a8bffb700368e82cab710a22742a3f8a', pg_temp._rb09_trocas_carga());
select pg_temp._rb09_desfaz('public.ob_email_higiene_carga(timestamptz, boolean, text[])'::regprocedure,
  '94458aa89f0c9cf6633d1499246a29cc', 'e0106b0a725083881f26fc8c93fca800', pg_temp._rb09_trocas_carga());

-- 3) as 2 funções novas saem do nome de produção (renomeadas e fechadas), depois de nenhum corpo chamá-las
do $rb_funcoes$
declare
  v_suf text := '_rb09_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS');
begin
  if to_regprocedure('public.ob_email_endereco_decisao(text, integer)') is not null then
    revoke all on function public.ob_email_endereco_decisao(text, integer) from service_role;
    execute format('alter function public.ob_email_endereco_decisao(text, integer) rename to %I', 'ob_email_endereco_decisao' || v_suf);
  end if;
  if to_regprocedure('public.ob_email_endereco_limites()') is not null then
    revoke all on function public.ob_email_endereco_limites() from service_role;
    execute format('alter function public.ob_email_endereco_limites() rename to %I', 'ob_email_endereco_limites' || v_suf);
  end if;
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)'::regprocedure)
       is distinct from 'b556affcde073a53e03caa8a2f148efc'
     or (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_email_higiene_carga(timestamptz, boolean)'::regprocedure)
       is distinct from 'a8bffb700368e82cab710a22742a3f8a'
     or (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_email_higiene_carga(timestamptz, boolean, text[])'::regprocedure)
       is distinct from 'e0106b0a725083881f26fc8c93fca800'
     or to_regprocedure('public.ob_email_endereco_decisao(text, integer)') is not null
     or to_regprocedure('public.ob_email_endereco_limites()') is not null then
    raise exception 'alertas_09_rollback: a conferência final falhou';
  end if;
end;
$rb_funcoes$;

-- 4) as decisões que a 9.0 tomou no ar voltam a ser tomadas pela regra antiga: o cursor volta ao fim da leitura da
--    última rodada com o corpo antigo, e a próxima rodada do cron 127 relê dali (idempotente)
do $rb_cursor$
declare
  c_ponto constant timestamptz := '2026-11-09 20:19:00+00';
  c_nil   constant uuid := '00000000-0000-0000-0000-000000000000';
  v_antes timestamptz;
  v_n     integer;
begin
  select c.ultimo_created_at into v_antes from public.ob_email_higiene_cursor c where c.nome = 'principal';
  update public.ob_email_higiene_cursor c
     set ultimo_created_at = c_ponto, ultimo_id = c_nil, atualizado_em = now()
   where c.nome = 'principal'
     and (c.ultimo_created_at, c.ultimo_id) > (c_ponto, c_nil);
  get diagnostics v_n = row_count;
  if (select (c.ultimo_created_at, c.ultimo_id) > (c_ponto, c_nil) from public.ob_email_higiene_cursor c where c.nome = 'principal') then
    raise exception 'alertas_09_rollback: o cursor da higiene não voltou';
  end if;
  raise warning 'alertas_09_rollback: cursor da higiene %', case when v_n = 1 then format('voltou de %s para %s', v_antes, c_ponto)
                                                                 else format('já em %s (ponto %s): não mexido', v_antes, c_ponto) end;
end;
$rb_cursor$;
