-- =============================================================================
-- 042c_ob_cx_site_presumido_cancelado.sql  -  migration ob_cx_site_v3c_causa_cancelado (tarefa 3.0)
-- O cancelamento da fila do site (ob_cx_site_cancel, 042b) prende a reserva de um job em voo como PRESUMIDO, com a causa
-- nova 'cancelado' (CX-97: nunca volta ao saldo o que pode ter sido pago). Aplicada SOZINHA porque e a unica parte da
-- 3.0 com DROP CONSTRAINT (o conector aceitou na 041c). As linhas que existirem ja tem uma das quatro causas antigas.
-- =============================================================================

alter table public.ob_cx_site_presumidos
  drop constraint ob_cx_site_presumidos_causa_check,
  add constraint ob_cx_site_presumidos_causa_check
    check (causa in ('reentregue', 'esgotado', 'reaproveitado', 'sem_home', 'cancelado'));
