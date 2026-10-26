-- =============================================================================
-- 049b_ob_cx_site_deep_da_oferta.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 6.0 (prd-site-empresa-e-ofertas), subtarefa 6.2 - decisao 16 da dona
--
-- "RESUMO DE VERSAO DE OFERTA DIFERENTE GERA O DEEP DE NOVO PARA A OFERTA" (o "opcional" do m8 do review da 4.0, decidido
-- pela dona em 21/10). O resumo guarda a versao_oferta de cada oferta NO MOMENTO do deep e vale 90 dias; a rodada usa o
-- offer_snapshot congelado (RF-06). Ate aqui, a empresa ja aprofundada era reaproveitada para sempre (enquanto valida),
-- mesmo quando o resumo nao trazia a oferta da rodada (catalogo editado depois do deep, ou oferta nova): a nota e a mensagem
-- ficavam "sem resumo" para ela (049: "nao da para saber"). Agora:
--
--   * ob_cx_site_resumo_cobre(resumo, oferta) - imutavel: o resumo tem a oferta com o oferta_id E a versao_oferta do
--     snapshot;
--   * ob_cx_site_deep_da_oferta(round_id, company_slug) - verdadeiro quando a empresa tem leitura valida com decisao, foi
--     aprofundada (resumo presente, aprofundar) e o resumo NAO cobre a oferta da rodada, E a oferta do catalogo (ativa, no
--     formato 2 - as mesmas que a ob-cx-site le para o deep) esta HOJE na versao do snapshot. Sem a ultima condicao, um deep
--     novo nao cobriria a versao da rodada (o deep resume as ofertas do catalogo de agora): pagar seria jogar fora;
--   * ob_cx_site_deeps_faltando (CX-99): alem do "home feito e sem resumo", tambem o "home feito e o resumo nao cobre a
--     oferta da rodada" (deep_da_oferta). O resto da regra fica (rodada ativa, nenhum deep da empresa andando, nenhum deep
--     DESTA rodada para a empresa - no maximo um por rodada, como antes);
--   * ob_cx_site_destino: o deep de empresa ja aprofundada so e "reaproveitar" quando o resumo cobre a oferta da rodada (ou
--     quando um deep novo nao a cobriria) - senao o deep e entregue, como um deep normal.
-- O apply nao muda: o deep concluido grava o resumo novo por cima (ligado a TODAS as ofertas ativas, com as versoes de
-- agora) e o Markdown sobe por upsert no mesmo prefixo da leitura. Quem le deeps_faltando (claim, has_work, pendencia) e
-- destino (claim, has_work) passa a enxergar esse deep sem mudar. Corpos de antes (troca reversa): destino 7853a72a...
-- (= 041), deeps_faltando 46769865... (= 041d).
-- =============================================================================

create or replace function public.ob_cx_site_resumo_cobre(p_resumo jsonb, p_oferta jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p_resumo -> 'ofertas') = 'array'
              then exists (select 1 from jsonb_array_elements(p_resumo -> 'ofertas') as o(x)
                            where o.x ->> 'oferta_id' = p_oferta ->> 'id'
                              and o.x -> 'versao_oferta' = p_oferta -> 'version')
              else false end
$$;

create or replace function public.ob_cx_site_deep_da_oferta(p_round_id uuid, p_company_slug text)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select coalesce((
    select not public.ob_cx_site_resumo_cobre(s.resumo, r.offer_snapshot)
       and exists (select 1 from public.ob_offers_luby o
                    where o.id = r.offer_snapshot ->> 'id' and o.active and o.setores is not null
                      and to_jsonb(o.version) = r.offer_snapshot -> 'version')
      from public.ob_cx_rounds r
      join public.ob_cx_sites s on s.company_slug = p_company_slug
     where r.id = p_round_id
       and s.resumo is not null and s.aprofundar and s.valido_ate > now() and s.situacao = 'lido' and s.decisao is not null),
    false)
$$;

create or replace function public.ob_cx_site_destino(p_job public.ob_cx_site_jobs)
returns text
language sql
stable
set search_path = public, pg_temp
as $$
  select case
    when not ((p_job.status = 'pendente' and (p_job.proxima_em is null or p_job.proxima_em <= now()))
              or (p_job.status = 'em_voo' and p_job.lease_ate <= now())) then null
    when p_job.etapa = 'home' and s.valido then 'reaproveitar'
    when p_job.etapa = 'deep' and s.valido and s.aprofundado_em is not null
         and not public.ob_cx_site_deep_da_oferta(p_job.round_id, p_job.company_slug) then 'reaproveitar'
    when p_job.etapa = 'deep' and not coalesce(s.valido and s.situacao = 'lido' and s.decisao is not null, false)
      then 'sem_home'
    when p_job.status = 'em_voo'
         and p_job.tentativas + 1 >= (public.ob_cx_site_parametros() ->> 'tentativas_max')::int then 'esgotar'
    else 'entregar'
  end
    from (select 1) um
    left join lateral (select x.valido_ate > now() as valido, x.situacao, x.decisao, x.aprofundado_em
                         from public.ob_cx_sites x where x.company_slug = p_job.company_slug) s on true
$$;

create or replace function public.ob_cx_site_deeps_faltando(p_rounds uuid[] default null)
returns table (round_id uuid, company_slug text)
language sql
stable
set search_path = public, pg_temp
as $$
  select distinct on (h.company_slug) h.round_id, h.company_slug
    from public.ob_cx_site_jobs h
    join public.ob_cx_sites s on s.company_slug = h.company_slug
   where h.etapa = 'home' and h.status = 'feito'
     and (p_rounds is null or h.round_id = any (p_rounds))
     and s.valido_ate > now() and s.aprofundar
     and (s.aprofundado_em is null or public.ob_cx_site_deep_da_oferta(h.round_id, h.company_slug))
     and public.ob_cx_site_rodada_ativa(h.round_id)
     and not exists (select 1 from public.ob_cx_site_jobs d
                      where d.company_slug = h.company_slug and d.etapa = 'deep'
                        and ((d.status = 'pendente' and public.ob_cx_site_rodada_ativa(d.round_id))
                             or (d.status = 'em_voo' and (d.lease_ate > now() or public.ob_cx_site_rodada_ativa(d.round_id)))))
     and not exists (select 1 from public.ob_cx_site_jobs d
                      where d.round_id = h.round_id and d.company_slug = h.company_slug and d.etapa = 'deep')
   order by h.company_slug, h.created_at, h.round_id
$$;

revoke all on function public.ob_cx_site_resumo_cobre(jsonb, jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_deep_da_oferta(uuid, text) from public, anon, authenticated, service_role;
