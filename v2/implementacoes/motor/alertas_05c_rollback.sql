-- =============================================================================
-- alertas_05c_rollback  |  desfaz a alertas_05c_limite_janela_mais_1h (decisão K1, 06/11)
--
-- ob_motor_limite_sem_envio ee20aee4… → 1cd86005… ("uma janela"), com âncora-aborta no md5 publicado pela 05c e
-- conferência do md5 de chegada; atributos e grants iguais. O comentário da função volta ao texto da 05b.
-- Testado numa transação desfeita em 06/11 (ver 5_task.md).
-- =============================================================================
do $rollback$
declare
  c_md5_depois constant text := 'ee20aee4096e228bed32bdcdedfa7829';
  c_md5_antes  constant text := '1cd86005660318bea553314585d87b91';
  c_de   constant text := $de$
  -- Decisão K1 da Karime (06/11/2026): UMA JANELA + 1 H (margem para o lote diário que atrasa; review M1 da 5.0).
  select p_janela_horas + 1
$de$;
  c_para constant text := $para$
  -- Hoje: UMA janela (decisão K1 da Karime pendente). "Uma janela + 1 h" = p_janela_horas + 1.
  select p_janela_horas
$para$;
  c_sig  constant regprocedure := 'public.ob_motor_limite_sem_envio(numeric)'::regprocedure;
  v_src  text;
  v_novo text;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = c_sig;
  if md5(v_src) is distinct from c_md5_depois then
    raise exception 'rollback 05c: ob_motor_limite_sem_envio não está no corpo da 05c (md5 %): abortado', md5(v_src);
  end if;
  v_novo := replace(v_src, c_de, c_para);
  if md5(v_novo) <> c_md5_antes then
    raise exception 'rollback 05c: o corpo não volta a 1cd86005 (md5 %): abortado', md5(v_novo);
  end if;
  execute replace(pg_get_functiondef(c_sig), v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> c_md5_antes then
    raise exception 'rollback 05c: gravado com md5 inesperado';
  end if;
end;
$rollback$;

comment on function public.ob_motor_limite_sem_envio(numeric) is
  'Tarefa 5.0 (review K1): limite do ramo 8 em horas de envio sem enviar o tipo pendente. Hoje: uma janela.';
