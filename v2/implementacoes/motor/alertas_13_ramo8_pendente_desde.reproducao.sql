-- =============================================================================
-- alertas_13_ramo8_pendente_desde.reproducao.sql  |  SO LEITURA (pg_temp + selects). Nao muda o banco.
--   A) paridade: ob_motor_pendentes_por_tipo_desde (copia em pg_temp) x ob_motor_pendentes_por_tipo, n por tipo
--      em TODAS as campanhas. Esperado: difs = 0. 17/11/2026 18:20 UTC: 19 linhas, 0 diferencas.
--   B) as aberturas de "Campanha sem envio" desde 06/11: horas de janela com o piso novo no instante da abertura.
--      "pend" = menor "pendente desde" das matriculas que enviaram o tipo entre a abertura e o 🟢 (+15 min),
--      calculado como na funcao nova. 17/11: 9 de 10 com 0-0,07 h (limite 10-12 h); a de 06/11 20:30
--      (Talent Pool US (offer), convites) nao tem matricula reconstruivel.
-- Rodar cada bloco numa chamada so (pg_temp vive na sessao).
-- =============================================================================

-- A) ---------------------------------------------------------------------------------------------------------
-- Cole aqui a funcao do bloco 1 de alertas_13_ramo8_pendente_desde.sql trocando
-- "create or replace function public.ob_motor_pendentes_por_tipo_desde" por
-- "create function pg_temp.ob_motor_pendentes_por_tipo_desde" (sem o revoke/grant), e depois:
with velho as (select c.id, p.familia, p.n from ob_campaigns c cross join lateral public.ob_motor_pendentes_por_tipo(c.id) p),
     novo  as (select c.id, p.familia, p.n from ob_campaigns c cross join lateral pg_temp.ob_motor_pendentes_por_tipo_desde(c.id) p)
select count(*) filter (where v.n is distinct from n.n) as difs, count(*) as linhas
  from velho v full join novo n on n.id = v.id and n.familia = v.familia;

-- B) ---------------------------------------------------------------------------------------------------------
with o as (
  select l.ts, c.id as cid, c.name, c.created_at as c_created,
         (select min(r.ts) from ob_alert_log r
           where r.alert_key = l.alert_key and r.transition = 'recover' and r.ts > l.ts) as rec,
         (select sv.desde from ob_campaign_status_visto sv where sv.campaign_id = c.id and sv.status = 'active') as svd,
         substring(l.detail from 'envio parado: ([^ ]+) \(') as rotulo,
         substring(l.detail from '(\d+)h de janela') as horas_aviso
    from ob_alert_log l
    join ob_campaigns c on l.alert_key = 'campaign_stale:' || c.id
   where l.alert_key like 'campaign_stale:%' and l.transition = 'open' and l.title = 'Campanha sem envio'
), ot as (
  select o.*, tp.familia, tp.canal, tp.eventos from o join ob_motor_tipos_envio() tp on tp.rotulo = o.rotulo
), alvo as (
  select ot.ts, ot.cid, ot.familia, e.id as eid, e.enrolled_at
    from ot
    join ob_activities a on a.campaign_id = ot.cid and a.event_type = any (ot.eventos)
                        and a.created_at > ot.ts and a.created_at <= coalesce(ot.rec, now()) + interval '15 minutes'
    join ob_enrollments e on e.id = a.enrollment_id
   group by 1, 2, 3, 4, 5
), pd as (
  select al.*,
         greatest(al.enrolled_at,
           (select max(case when a.event_type = 'wait_started' then (a.payload ->> 'resumes_at')::timestamptz
                            else a.created_at end)
              from ob_activities a
             where a.enrollment_id = al.eid and a.created_at <= al.ts
               and (a.event_type in ('enrollment_started', 'wait_started', 'step_skipped', 'enrollment_sender_reassigned')
                    or a.event_type in (select unnest(eventos) from ob_motor_tipos_envio()))),
           case when al.familia = 'linkedin_message'
                then (select lo.connection_accepted_at from li_outbox lo where lo.ob_enrollment_id = al.eid
                       order by lo.created_at desc limit 1) end) as desde
    from alvo al
), r as (
  select ot.*, (select count(*) from pd where pd.ts = ot.ts and pd.cid = ot.cid) as n_reconstr,
         (select min(pd.desde) from pd where pd.ts = ot.ts and pd.cid = ot.cid) as pend,
         (select max(a.created_at) from ob_activities a
           where a.campaign_id = ot.cid and a.event_type = any (ot.eventos) and a.created_at < ot.ts) as ultimo
    from ot
)
select r.ts, r.name, r.rotulo, r.horas_aviso, r.n_reconstr, r.ultimo, r.pend,
       round(extract(epoch from (r.rec - r.ts)) / 60) as min_aberto,
       case when r.pend is null then null
            else (select h.horas from ob_motor_horas_envio_canal(r.cid, r.canal,
                    coalesce(greatest(r.ultimo, r.svd, least(r.pend, r.ts)), r.c_created), r.ts) h) end as horas_novo,
       (select ob_motor_limite_sem_envio(h.janela) from ob_motor_horas_envio_canal(r.cid, r.canal, r.ts, r.ts) h) as limite
  from r
 order by r.ts;
