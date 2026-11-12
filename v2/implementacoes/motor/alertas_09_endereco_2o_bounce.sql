-- =============================================================================
-- alertas_09_endereco_2o_bounce  |  tarefa 9.0 de prd-alertas-acionaveis (decisão K4 da Karime, 09/11/2026, opção b)
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). Parte do estado da 4.0/8.0b: ob_email_higiene_tick b556affc…,
--   ob_email_higiene_carga(2 args) a8bffb70…, ob_email_higiene_carga(3 args) e0106b0a…, ob_email_excecao_dominio(4 args)
--   4d8c726e… (não muda).
--
-- POR QUÊ (review M2 da 4.0, K4)
--   Na exceção entrega_recente do RF-13 (o domínio recebeu e-mail nos 30 dias antes do bounce ou depois dele), a
--   higiene suprimia o ENDEREÇO já no 1º bounce invalido_dominio. Nesses domínios a falha costuma ser do domínio
--   (intermitência ou região de envio), não da caixa: em mt.gov 1 dos 4 endereços que voltaram recebeu depois do próprio
--   bounce; em flushingbank.com, 1 de 1. Suprimir no 1º bounce perde para sempre, em todas as campanhas, endereço que
--   funciona. Decisão da Karime (09/11, opção b): só suprimir o endereço no 2º bounce invalido_dominio dele.
--
-- A REGRA
--   Na exceção entrega_recente, o endereço é suprimido quando tem ≥ 2 ENVIOS distintos (provider_message_id; sem ele, o
--   id do evento) com bounce invalido_dominio em [ts − 30 dias, ts], contados até o evento (inclusive). Os bounces de
--   outras categorias não contam; os de outro endereço do mesmo domínio também não. As outras exceções
--   (provedor_publico, dominio_luby, revisado_manual, so_regiao_sa) seguem suprimindo o endereço no 1º bounce, e a
--   supressão do domínio inteiro não muda.
--   JANELA DE 30 DIAS, pela medida (email_events de 21/05 a 09/11, 271 endereços com bounce invalido_dominio): 107
--   endereços tiveram um 2º envio com o mesmo bounce; o intervalo entre o 1º e o 2º foi ≤ 7 dias em 78, ≤ 14 em 94,
--   ≤ 30 em 106 e 68 dias no último. Nos domínios com entrega recente (34 endereços), os 22 com 2º bounce o tiveram em
--   ≤ 7 dias: 7, 30, 90 ou 365 dias suprimiriam os mesmos 22. 30 dias é a janela da própria exceção (entrega nos 30 dias
--   antes do bounce), cobre 99% dos pares e não junta duas intermitências isoladas meses depois numa supressão
--   permanente. Um lugar só: ob_email_endereco_limites().
--   O 1º BOUNCE FICA REGISTRADO no email_events (a tabela guarda todos os eventos desde 21/05/2026; nada a apaga), e a
--   rotina o relê: a cada rodada com bounce de domínio morto ela já relê 90 dias para a regra da região (A1), e agora
--   lê também, de uma janela antes do bounce mais antigo da rodada até o fim dela, os bounces dos endereços da rodada.
--   O cursor anda; a releitura não depende dele. Nenhuma cópia nova do endereço é gravada (LGPD): o 1º bounce sai na
--   lista da rodada como 'aguardar_2o_bounce', com o event_id e a contagem, sem o endereço.
--
-- O QUE MUDA
--   ob_email_endereco_limites()                nova, immutable: 2 envios, 30 dias.
--   ob_email_endereco_decisao(excecao, n)      nova, immutable, pura: 'aguardar_2o_bounce' ou 'suprimir_endereco'.
--   ob_email_higiene_tick(…)                   patch âncora-aborta: a contagem por endereço e a decisão; o detalhe da
--                                              supressão ganha bounces_endereco; o retorno, enderecos_aguardando_2o_bounce.
--   ob_email_higiene_carga(…) (2 e 3 args)     patch âncora-aborta: a mesma contagem dentro da janela da carga; só
--                                              grava o endereço que a regra suprime; o resumo conta os que aguardam; o
--                                              mapa por endereço não sai no retorno (LGPD).
-- NÃO MUDA: ob_email_excecao_dominio (a regra do domínio), ob_email_higiene_eventos_v2, ob_email_higiene_vigia,
--   ob_desfazer_supressao_dominio, a fonte email, ob_alert_motivo, ob_engine_alerts, ob_tick, crons, campanhas,
--   matrículas, remetentes, a edge ob-engine-alert. As supressões que já existem não mudam aqui (a migração
--   alertas_09b tira as que a regra nova não teria gravado).
-- ROLLBACK: motor/alertas_09_rollback.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: o estado de partida é o da 4.0 (higiene) e o da 8.0b (o resto)
-- -----------------------------------------------------------------------------
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)', 'b556affcde073a53e03caa8a2f148efc'),
      ('public.ob_email_higiene_carga(timestamptz, boolean)', 'a8bffb700368e82cab710a22742a3f8a'),
      ('public.ob_email_higiene_carga(timestamptz, boolean, text[])', 'e0106b0a725083881f26fc8c93fca800'),
      ('public.ob_email_excecao_dominio(text, timestamptz, timestamptz, boolean)', '4d8c726e020952a36e24cdb5c9747880'),
      ('public.ob_email_higiene_eventos_v2(timestamptz, uuid, timestamptz, integer)', '8da6fbf1823db37a688ace50bbb7252f'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '561c28239bde84ace02390aacea854d9'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '2fd40e72c50afa2d8a3a50eb718d4724'),
      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_09: % mudou (esperado %): migração abortada', r.f, r.m;
    end if;
  end loop;
  if exists (select 1 from pg_proc p
              where p.pronamespace = 'public'::regnamespace
                and p.proname in ('ob_email_endereco_limites', 'ob_email_endereco_decisao')) then
    raise exception 'alertas_09: ob_email_endereco_limites/ob_email_endereco_decisao já existem: migração abortada';
  end if;
end;
$guarda$;

-- -----------------------------------------------------------------------------
-- 1) A regra, pura, num lugar só
-- -----------------------------------------------------------------------------
create function public.ob_email_endereco_limites()
returns table (bounces_minimos integer, janela interval)
language sql
immutable
parallel safe
set search_path = ''
as $fn$
  -- Higiene de e-mail, exceção entrega_recente (tarefa 9.0, decisão K4 da Karime de 09/11): ÚNICO lugar dos limites.
  --   bounces_minimos 2  o endereço só é suprimido no 2º envio com bounce invalido_dominio;
  --   janela 30 dias     os dois têm de caber em [ts − janela, ts] (medida: 106 de 107 pares em ≤ 30 dias; nos
  --                      domínios com entrega recente, 22 de 22 em ≤ 7 dias; ver o cabeçalho de alertas_09).
  -- Mudar um limite é trocar este corpo (decisão da Karime).
  select 2, interval '30 days'
$fn$;
comment on function public.ob_email_endereco_limites() is
  'Tarefa 9.0 (prd-alertas-acionaveis, K4): na exceção entrega_recente da higiene, o endereço só é suprimido no 2º envio com bounce invalido_dominio dentro de 30 dias. Único lugar dos limites.';

create function public.ob_email_endereco_decisao(p_excecao text, p_bounces integer)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $fn$
  -- A decisão sobre o ENDEREÇO quando o domínio não pode ser suprimido inteiro (a exceção do RF-13, de
  -- ob_email_excecao_dominio). p_bounces = envios distintos do endereço com bounce invalido_dominio na janela de
  -- ob_email_endereco_limites(), até o evento (inclusive). A mesma na rotina e na carga.
  --   entrega_recente com menos de bounces_minimos → 'aguardar_2o_bounce' (não suprime; o bounce fica no email_events
  --                                                   e a próxima rodada o conta);
  --   qualquer outra exceção, ou entrega_recente com o mínimo → 'suprimir_endereco'.
  select case when p_excecao = 'entrega_recente'
               and coalesce(p_bounces, 0) < (select l.bounces_minimos from public.ob_email_endereco_limites() l)
              then 'aguardar_2o_bounce'
              else 'suprimir_endereco' end
$fn$;
comment on function public.ob_email_endereco_decisao(text, integer) is
  'Tarefa 9.0 (prd-alertas-acionaveis, K4): aguardar_2o_bounce ou suprimir_endereco para o endereço de um domínio que fica de fora da supressão (exceção do RF-13). Pura; a mesma na rotina e na carga.';

revoke all on function public.ob_email_endereco_limites() from public, anon, authenticated;
revoke all on function public.ob_email_endereco_decisao(text, integer) from public, anon, authenticated;
grant execute on function public.ob_email_endereco_limites() to service_role;
grant execute on function public.ob_email_endereco_decisao(text, integer) to service_role;

-- -----------------------------------------------------------------------------
-- 2) Patches âncora-aborta: cada par (de, para) aparece 1 vez antes e depois; prova reversa = md5 de antes
-- -----------------------------------------------------------------------------
create or replace function pg_temp._a09_patch(p_sig regprocedure, p_md5_antes text, p_trocas text[])
returns text
language plpgsql
as $p$
declare
  v_src  text;
  v_novo text;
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
  if md5(v_src) is distinct from p_md5_antes then
    raise exception '%: mudou (md5 % <> %): patch abortado', p_sig, md5(v_src), p_md5_antes;
  end if;
  v_novo := v_src;
  for v_i in 1 .. array_length(p_trocas, 1) / 2 loop
    if (length(v_novo) - length(replace(v_novo, p_trocas[2 * v_i - 1], ''))) / length(p_trocas[2 * v_i - 1]) <> 1 then
      raise exception '%: âncora % não aparece exatamente 1 vez: patch abortado', p_sig, v_i;
    end if;
    v_novo := replace(v_novo, p_trocas[2 * v_i - 1], p_trocas[2 * v_i]);
  end loop;
  v_rev := v_novo;
  for v_i in reverse array_length(p_trocas, 1) / 2 .. 1 loop
    if (length(v_rev) - length(replace(v_rev, p_trocas[2 * v_i], ''))) / length(p_trocas[2 * v_i]) <> 1 then
      raise exception '%: trecho novo % não aparece exatamente 1 vez: patch abortado', p_sig, v_i;
    end if;
    v_rev := replace(v_rev, p_trocas[2 * v_i], p_trocas[2 * v_i - 1]);
  end loop;
  if md5(v_rev) <> p_md5_antes then
    raise exception '%: prova reversa falhou: patch abortado', p_sig;
  end if;
  v_def := pg_get_functiondef(p_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception '%: corpo não encontrado 1 vez na definição: patch abortado', p_sig;
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = p_sig) <> md5(v_novo) then
    raise exception '%: o corpo gravado não é o corpo novo', p_sig;
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = p_sig) <> v_attr then
    raise exception '%: atributos ou grants mudaram', p_sig;
  end if;
  return md5(v_novo);
end;
$p$;

-- 2a) a rotina de 10 min
select pg_temp._a09_patch('public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)'::regprocedure,
  'b556affcde073a53e03caa8a2f148efc',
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

-- 2b) a carga (as duas sobrecargas têm os mesmos trechos)
create or replace function pg_temp._a09_trocas_carga()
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

select pg_temp._a09_patch('public.ob_email_higiene_carga(timestamptz, boolean)'::regprocedure,
  'a8bffb700368e82cab710a22742a3f8a', pg_temp._a09_trocas_carga());
select pg_temp._a09_patch('public.ob_email_higiene_carga(timestamptz, boolean, text[])'::regprocedure,
  'e0106b0a725083881f26fc8c93fca800', pg_temp._a09_trocas_carga());

-- -----------------------------------------------------------------------------
-- 3) Conferência: corpos gravados, grants e as peças intocadas
-- -----------------------------------------------------------------------------
do $confere$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_endereco_limites()', '3e66b5324b3ac08b286cea00316edd08'),
      ('public.ob_email_endereco_decisao(text, integer)', 'd4efedc13fd96fe755ee7dfb30adb2ec'),
      ('public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)', '8a16d92034aca0baaa772a962f2591c2'),
      ('public.ob_email_higiene_carga(timestamptz, boolean)', '14722782d1a2901f782906ce88cdd868'),
      ('public.ob_email_higiene_carga(timestamptz, boolean, text[])', '94458aa89f0c9cf6633d1499246a29cc'),
      ('public.ob_email_excecao_dominio(text, timestamptz, timestamptz, boolean)', '4d8c726e020952a36e24cdb5c9747880'),
      ('public.ob_email_excecao_dominio(text, timestamptz, timestamptz)', '16416f151f99ad9dccbdc29b75eefd37'),
      ('public.ob_email_higiene_eventos_v2(timestamptz, uuid, timestamptz, integer)', '8da6fbf1823db37a688ace50bbb7252f'),
      ('public.ob_email_higiene_vigia(timestamptz)', 'c0c5cbecffaf41efcd1dd750d9a0b0e0'),
      ('public.ob_email_ultima_entrega(text[], timestamptz, timestamptz)', 'dcafc4bc78dc2d53b51a9eedb23a0af9'),
      ('public.ob_desfazer_supressao_dominio(text)', '3a75f47022bf85855602e01f35b251d7'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '561c28239bde84ace02390aacea854d9'),
      ('public.ob_email_events_parado(timestamptz, boolean)', '252f5a92d85d73dbb2e41be766fd5ae2'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '2fd40e72c50afa2d8a3a50eb718d4724'),
      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_09: % com md5 % (esperado %)', r.f,
        (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure), r.m;
    end if;
  end loop;
  if (select p.proacl::text from pg_proc p where p.oid = 'public.ob_email_endereco_limites()'::regprocedure)
       is distinct from '{postgres=X/postgres,service_role=X/postgres}'
     or (select p.proacl::text from pg_proc p where p.oid = 'public.ob_email_endereco_decisao(text, integer)'::regprocedure)
       is distinct from '{postgres=X/postgres,service_role=X/postgres}' then
    raise exception 'alertas_09: grants diferentes do esperado';
  end if;
end;
$confere$;
