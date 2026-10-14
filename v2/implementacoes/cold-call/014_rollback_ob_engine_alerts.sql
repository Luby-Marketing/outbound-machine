-- Cold call (tarefa 4.0): ROLLBACK do ramo 19 de ob_engine_alerts() (achado m9 do review).
-- NAO e' migracao aplicada: rodar so para desfazer a emenda da 014. Simetrico a emenda: confere o
-- md5 do corpo vivo, corta o ramo 19, confere que o resultado e' o corpo da engajamento/033 e so
-- entao reaplica. Se qualquer md5 nao bater, aborta sem mudar nada.
-- Depois disso, ob_cold_call_enrich_alerts() pode ser apagada (ver o rollback no README).

do $rollback$
declare
  c_md5_vivo   constant text := 'e3d4dba64da9901519fe4bf9e8af90ee';  -- corpo com o ramo 19 (014)
  c_md5_antes  constant text := '684c0890f6a635647255adead89ef2ef';  -- corpo da engajamento/033
  c_inicio_ramo constant text := chr(10) || '  union all' || chr(10)
    || '  -- =========================================================================' || chr(10)
    || '  -- 19) COLD CALL';
  v_src  text;
  v_novo text;
  v_pos  int;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure;
  if md5(v_src) <> c_md5_vivo then
    raise exception 'ABORTA: o corpo vivo de ob_engine_alerts() nao e'' o da 014 (md5 %).', md5(v_src);
  end if;
  v_pos := position(c_inicio_ramo in v_src);
  if v_pos = 0 then
    raise exception 'ABORTA: ramo 19 nao encontrado.';
  end if;
  v_novo := left(v_src, v_pos - 1) || ';' || chr(10);
  if md5(v_novo) <> c_md5_antes then
    raise exception 'ABORTA: o corpo sem o ramo 19 nao e'' o da 033 (md5 %).', md5(v_novo);
  end if;
  execute 'create or replace function public.ob_engine_alerts()'
       || ' returns table(alert_key text, severity text, title text, detail text, notify boolean)'
       || ' language sql volatile security definer set search_path to ''public'''
       || ' as ' || quote_literal(v_novo);
  comment on function public.ob_engine_alerts() is
    'Detector de saude do motor: 18 condicoes (motor e engajamento, ver engajamento/033).';
end
$rollback$;
