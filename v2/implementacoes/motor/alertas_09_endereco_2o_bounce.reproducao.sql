-- =============================================================================
-- Reprodução da tarefa 9.0 (K4): desde o início da higiene (carga de 06/11 16:22:57 UTC, cursor em 16:21:57.978333)
-- até agora, o que a regra nova (endereço da exceção entrega_recente só no 2º bounce) teria suprimido ou deixado de
-- suprimir, comparado com a regra atual. Só leitura: tudo num do-bloco que termina em raise exception 'REPRO …'.
--
-- Uso (pré-publicação): no MESMO bloco, v_mig = o texto de alertas_09_endereco_2o_bounce.sql; o bloco
--   1) guarda as 12 supressões entrega_recente numa tabela temporária e as ESCONDE (value trocado, desfeito no raise),
--      para a rotina decidir de novo os bounces que as gravaram (sem isso ela diria só "endereço já suprimido");
--   2) roda a rotina de HOJE em ensaio, de 06/11 16:21:57.978333 até now() − 1 min;
--   3) executa a migração e roda a rotina NOVA em ensaio na mesma janela;
--   4) refaz a carga de 06/11 pelos endereços que ela gravou: os envios de cada um com bounce invalido_dominio na
--      janela dela [2026-08-08 14:08, 2026-11-06 16:21:57.978333) e a decisão nova (ob_email_endereco_decisao);
--   5) compara. O retorno não traz endereço (LGPD): ids, domínios, contagens.
-- =============================================================================
do $repro$
declare
  v_mig  text := $MIG$@@MIG@@$MIG$;
  c_ini  constant timestamptz := '2026-11-06 16:21:57.978333+00';
  c_carga_de constant timestamptz := '2026-08-08 14:08:00+00';
  v_ate  timestamptz := now() - interval '2 minutes';
  v_old  jsonb;
  v_new  jsonb;
  v_n    integer;
  v_res  jsonb;
begin
  create temp table _a09_rep on commit drop as
    select s.id, s.value, s.detalhe ->> 'dominio' as dominio, s.detalhe ->> 'fonte' as fonte, s.created_at
      from ob_suppression s
     where s.type = 'email' and s.origem = 'dominio_morto_endereco' and s.detalhe ->> 'excecao' = 'entrega_recente';
  update ob_suppression s set value = 'zzt-a09-repro:' || s.id::text where s.id in (select id from _a09_rep);
  get diagnostics v_n = row_count;

  v_old := public.ob_email_higiene_tick(true, c_ini, v_ate);
  execute v_mig;
  v_new := public.ob_email_higiene_tick(true, c_ini, v_ate);

  with o as (select x ->> 'event_id' as ev, x ->> 'dominio' as dom, x ->> 'acao' as acao, x ->> 'excecao' as exc
               from jsonb_array_elements(v_old -> 'lista') x),
       n as (select x ->> 'event_id' as ev, x ->> 'acao' as acao, (x ->> 'bounces_endereco')::int as nb
               from jsonb_array_elements(v_new -> 'lista') x),
       carga as (
         select r.id, r.dominio,
                (select max(z.n) from (
                   select (select count(distinct coalesce(b.provider_message_id, b.event_id::text))
                             from public.ob_email_higiene_eventos_v2(c_carga_de, null, c_ini, 1000000) b
                            where b.tipo = 'bounce' and b.categoria = 'invalido_dominio' and b.endereco = a.endereco
                              and b.ts >= a.ts - (select l.janela from public.ob_email_endereco_limites() l)
                              and (b.ts, b.event_id) <= (a.ts, a.event_id)) as n
                     from public.ob_email_higiene_eventos_v2(c_carga_de, null, c_ini, 1000000) a
                    where a.tipo = 'bounce' and a.categoria = 'invalido_dominio' and a.endereco = r.value) z)::int as nb
           from _a09_rep r where r.fonte = 'carga')
  select jsonb_build_object(
           'escondidas', v_n,
           'janela_rotina', jsonb_build_object('de', c_ini, 'ate', v_ate, 'eventos_hoje', v_old -> 'eventos', 'eventos_nova', v_new -> 'eventos',
                                               'restante', (v_old ->> 'restante')::boolean or (v_new ->> 'restante')::boolean),
           'rotina_hoje', jsonb_build_object('enderecos', v_old -> 'enderecos', 'dominios', v_old -> 'dominios', 'excecoes', v_old -> 'excecoes'),
           'rotina_nova', jsonb_build_object('enderecos', v_new -> 'enderecos', 'dominios', v_new -> 'dominios',
                                             'aguardando', v_new -> 'enderecos_aguardando_2o_bounce', 'excecoes', v_new -> 'excecoes'),
           'rotina_diferencas', (select coalesce(jsonb_agg(jsonb_build_object('event_id', o.ev, 'dominio', o.dom, 'hoje', o.acao || ':' || coalesce(o.exc, '-'),
                                                                               'nova', n.acao, 'bounces_endereco', n.nb) order by o.dom, o.ev), '[]'::jsonb)
                                   from o join n using (ev) where o.acao is distinct from n.acao),
           'rotina_iguais_fora_da_excecao', (select count(*) from o join n using (ev) where o.acao is not distinct from n.acao),
           'rotina_entrega_recente_hoje', (select jsonb_object_agg(k.acao, k.c) from (select o.acao, count(*) c from o where o.exc = 'entrega_recente' group by 1) k),
           'carga_9', (select jsonb_agg(jsonb_build_object('supressao', left(c.id::text, 8), 'dominio', c.dominio, 'bounces_janela_30d', c.nb,
                                                           'nova', public.ob_email_endereco_decisao('entrega_recente', c.nb)) order by c.dominio, c.id) from carga c),
           'carga_9_resumo', (select jsonb_object_agg(k.d, k.c) from (select public.ob_email_endereco_decisao('entrega_recente', c.nb) d, count(*) c from carga c group by 1) k),
           'rotina_3', (select jsonb_agg(jsonb_build_object('supressao', left(r.id::text, 8), 'dominio', r.dominio, 'criada', r.created_at) order by r.created_at)
                          from _a09_rep r where r.fonte = 'higiene'),
           'lgpd_arroba', position('@' in v_old::text) + position('@' in v_new::text))
    into v_res;
  raise exception 'REPRO 9.0 %', v_res;
end
$repro$;
