-- =============================================================================
-- alertas_09b_tirar_supressao_1_bounce  |  tarefa 9.0 de prd-alertas-acionaveis (decisão K4 da Karime, 09/11/2026)
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). Depois de alertas_09_endereco_2o_bounce (20261109202036): a regra nova já
-- está no ar. Aqui saem da supressão os endereços que estavam suprimidos SÓ pela exceção entrega_recente com um único
-- bounce invalido_dominio — os que a regra nova não teria gravado.
--
-- QUAIS: as 12 linhas de ob_suppression com origem 'dominio_morto_endereco' e detalhe->>'excecao' = 'entrega_recente'
--   (9 da carga de 06/11 16:22:57, 3 da rotina em 06–07/11). Pela regra nova (ob_email_endereco_decisao com a contagem
--   de envios distintos com bounce invalido_dominio em 30 dias, sobre todo o email_events desde 05/2026):
--     ficam 2  (2 envios com bounce em 30 dias): 18030982-… (flushingbank.com) e 5b92d646-… (acante.ai);
--     saem 10  (1 envio com bounce): 4 domínios — mt.gov 6, bitsofstock.com 1, cerebrae.com 1, conceptcompany.com 1,
--              tcrest.com 1.
-- COMO: o caminho existente (ob_desfazer_supressao_dominio) só desfaz supressão de DOMÍNIO; não há coluna de lote nem
--   de status em ob_suppression (ob_is_suppressed lê a existência da linha). Então: as 10 linhas inteiras vão antes para
--   ob_email_supressao_desfeita (tabela nova, de lote: o rollback as recoloca com o mesmo id e a mesma data), e só então
--   saem de ob_suppression. A migração confere ANTES: (1) a regra recalculada dá exatamente estes 10 ids e estes 2;
--   (2) o md5 do conteúdo das 10 linhas é o medido em 09/11 (bc73aed8…); (3) as contagens. Qualquer diferença aborta.
-- O QUE NÃO FAZ: não rematricula ninguém, não mexe em ob_enrollments, ob_leads, campanhas ou crons. Uma matrícula ainda
--   viva (waiting) volta a receber o próximo e-mail dela no próximo tick em que vencer (ver 9_task.md).
-- LGPD: ob_email_supressao_desfeita guarda o endereço (é o que permite recolocar a supressão). RLS ligada, sem
--   privilégio para public/anon/authenticated; service_role só lê e insere. Ao apagar um lead por pedido do titular,
--   apagar também a linha dele aqui. Nenhum endereço neste arquivo nem no retorno.
-- ROLLBACK: motor/alertas_09_rollback.sql (recoloca as 10 linhas; repetível).
-- =============================================================================
do $guarda$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_email_endereco_decisao(text, integer)'::regprocedure)
       is distinct from 'd4efedc13fd96fe755ee7dfb30adb2ec'
     or (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_email_endereco_limites()'::regprocedure)
       is distinct from '3e66b5324b3ac08b286cea00316edd08'
     or (select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)'::regprocedure)
       is distinct from '8a16d92034aca0baaa772a962f2591c2' then
    raise exception 'alertas_09b: a regra nova (alertas_09) não está no ar: migração abortada';
  end if;
  if to_regclass('public.ob_email_supressao_desfeita') is not null then
    raise exception 'alertas_09b: ob_email_supressao_desfeita já existe: migração abortada';
  end if;
end;
$guarda$;

create table public.ob_email_supressao_desfeita (
  lote          text        not null,
  supressao_id  uuid        not null,
  desfeito_em   timestamptz not null default now(),
  motivo        text        not null,
  linha         jsonb       not null,
  primary key (lote, supressao_id)
);
comment on table public.ob_email_supressao_desfeita is
  'Linhas de ob_suppression tiradas em lote, inteiras (to_jsonb), para o rollback recolocá-las. Tarefa 9.0 (K4): lote k4_2026-11-09. Guarda o endereço: apagar a linha junto com o lead num pedido do titular (LGPD).';
alter table public.ob_email_supressao_desfeita enable row level security;
revoke all on table public.ob_email_supressao_desfeita from public, anon, authenticated;
revoke all on table public.ob_email_supressao_desfeita from service_role;
grant select, insert on table public.ob_email_supressao_desfeita to service_role;

do $tira$
declare
  c_lote constant text := 'k4_2026-11-09';
  c_sai  constant uuid[] := array[
    '37da0b3d-e6d0-4258-b8da-06a3ecb2d2ea', '4c653bb9-8e6b-4a4b-b9ca-bdf573d80e42', '5f0b6dbe-ed9e-4b48-a594-96b718deb22a',
    '64ac747a-3336-4884-b1bf-d016fa36ac09', '6ccf9c02-6f0b-4e06-9682-1f0bbcf82fa1', '730c9038-6c52-4837-8b65-479f0dd46ad2',
    '9388416d-b2cf-48b0-928d-e5b06f587108', 'a6d0cb9a-3166-4881-b0fc-20fc873d5b9b', 'b2460c5c-7de1-43d6-8a12-0431c04b04aa',
    'cd1885a3-3d63-45a1-a217-6bfaa703c95f']::uuid[];
  c_fica constant uuid[] := array['18030982-c037-4b09-8eff-05ef3a3356f3', '5b92d646-6090-4350-bca8-d3821131032b']::uuid[];
  c_md5_sai constant text := 'bc73aed82eccac42b92c145a320d2120';
  v_sai  uuid[];
  v_fica uuid[];
  v_md5  text;
  v_n    integer;
begin
  -- (1) a regra nova recalculada sobre todo o histórico: quem aguardaria o 2º bounce e quem fica
  with s as (
    select x.* from ob_suppression x
     where x.type = 'email' and x.origem = 'dominio_morto_endereco' and x.detalhe ->> 'excecao' = 'entrega_recente'
  ), ev as materialized (
    select e.* from public.ob_email_higiene_eventos_v2('2026-05-01', null, now(), 1000000) e
     where e.tipo = 'bounce' and e.categoria = 'invalido_dominio' and e.endereco in (select s.value from s)
  ), c as (
    select s.id,
           public.ob_email_endereco_decisao('entrega_recente',
             (select max((select count(distinct coalesce(b.provider_message_id, b.event_id::text))
                            from ev b
                           where b.endereco = a.endereco
                             and b.ts >= a.ts - (select l.janela from public.ob_email_endereco_limites() l)
                             and (b.ts, b.event_id) <= (a.ts, a.event_id)))
                from ev a where a.endereco = s.value)::int) as decisao
      from s
  )
  select array_agg(c.id order by c.id) filter (where c.decisao = 'aguardar_2o_bounce'),
         array_agg(c.id order by c.id) filter (where c.decisao = 'suprimir_endereco')
    into v_sai, v_fica
    from c;
  if v_sai is distinct from c_sai or v_fica is distinct from c_fica then
    raise exception 'alertas_09b: a regra recalculada não dá os 10/2 esperados (saem %, ficam %): migração abortada',
      coalesce(cardinality(v_sai), 0), coalesce(cardinality(v_fica), 0);
  end if;

  -- (2) o conteúdo das 10 linhas é o medido (nenhuma mudou desde a medição)
  select md5(string_agg(to_jsonb(s)::text, '|' order by s.id)), count(*) into v_md5, v_n
    from ob_suppression s where s.id = any (c_sai);
  if v_n <> 10 or v_md5 is distinct from c_md5_sai then
    raise exception 'alertas_09b: as 10 linhas não são as medidas (% linhas, md5 %): migração abortada', v_n, v_md5;
  end if;

  -- (3) a cópia inteira, depois a saída; as duas contam 10
  insert into ob_email_supressao_desfeita (lote, supressao_id, motivo, linha)
  select c_lote, s.id, 'K4 (09/11): suprimido só pela exceção entrega_recente com 1 bounce invalido_dominio; a regra nova suprime no 2º',
         to_jsonb(s)
    from ob_suppression s where s.id = any (c_sai);
  get diagnostics v_n = row_count;
  if v_n <> 10 then raise exception 'alertas_09b: cópia com % linhas (esperado 10): migração abortada', v_n; end if;

  delete from ob_suppression s
   where s.id = any (c_sai) and s.type = 'email' and s.origem = 'dominio_morto_endereco'
     and s.detalhe ->> 'excecao' = 'entrega_recente';
  get diagnostics v_n = row_count;
  if v_n <> 10 then raise exception 'alertas_09b: saíram % linhas (esperado 10): migração abortada', v_n; end if;

  -- (4) conferência: ficaram só as 2; a cópia bate com o md5 medido
  select count(*) into v_n from ob_suppression s
   where s.type = 'email' and s.origem = 'dominio_morto_endereco' and s.detalhe ->> 'excecao' = 'entrega_recente';
  if v_n <> 2 or exists (select 1 from ob_suppression s where s.id = any (c_sai)) then
    raise exception 'alertas_09b: depois da saída restam % linhas entrega_recente: migração abortada', v_n;
  end if;
  if (select md5(string_agg(d.linha::text, '|' order by d.supressao_id)) from ob_email_supressao_desfeita d where d.lote = c_lote)
       is distinct from c_md5_sai then
    raise exception 'alertas_09b: a cópia não bate com o md5 medido: migração abortada';
  end if;
end;
$tira$;
