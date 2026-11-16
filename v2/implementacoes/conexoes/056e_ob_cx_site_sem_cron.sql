-- =============================================================================
-- 056e_ob_cx_site_sem_cron.sql — prd-site-empresa-e-ofertas, tarefa 9.8 (decisão D da dona): A NUVEM DESLIGADA, o cron.
--
-- ⚠️ Aplicar SÓ com o "sim" explícito da dona no momento, DEPOIS de publicar o stub 410 na edge `ob-cx-site`
-- (edge-functions/ob-cx-site/stub-410.ts) e ANTES da integração (9.10). Migration sugerida: `ob_cx_site_v9e_sem_cron`.
--
-- O cron `ob_cx_site_poll` (046, `35 * * * *`, só `select public.ob_cx_site_kick()`) sai: a leitura do site passa a ser do
-- leitor local (plugins/.../campanha-conexoes/leitor/), que purga pela edge fina a cada volta. Nenhuma função muda: o kick
-- continua existindo (a skill 0.7.1 o chama; com o stub, a chamada cai no 410 sem efeito; a 11.0 o reescreve).
--
-- A guarda aborta (nada muda) se o cron não for o da 046 — ou já tiver saído — ou se houver job do site em voo (um
-- `poll` da nuvem no meio: esperar o lease vencer, no máximo 420 s, e aplicar de novo).
-- Desfazer: a 046 de novo (`select cron.schedule('ob_cx_site_poll', '35 * * * *', 'select public.ob_cx_site_kick()')`).
-- =============================================================================
do $guarda$
begin
  if not exists (select 1 from cron.job
                  where jobname = 'ob_cx_site_poll' and schedule = '35 * * * *'
                    and command = 'select public.ob_cx_site_kick()') then
    raise exception 'guarda_056e: o cron ob_cx_site_poll nao e o da 046 (ou ja saiu) - nada a fazer';
  end if;
  if exists (select 1 from public.ob_cx_site_jobs where claim_id is not null and lease_ate > now()) then
    raise exception 'guarda_056e: ha job do site em voo (um poll da nuvem no meio) - esperar o lease vencer e aplicar de novo';
  end if;
end $guarda$;

select cron.unschedule('ob_cx_site_poll');
