-- Unificação dos alertas MOTOR + WARM-UP no mesmo mecanismo caiu→voltou (29/07/2026).
--
-- Antes: o motor (ob-engine-alert) era stateful (open/recover via ob_engine_alert_reconcile),
-- mas o warm-up (warmup-alert) postava TODO problema a cada ciclo do cron (spam). Agora os dois
-- usam o MESMO reconcile genérico, escopado por `source`, sobre as tabelas ob_alert_state/ob_alert_log.
--
-- ⚠️ Escopo por source é OBRIGATÓRIO: sem ele, o reconcile de uma fonte apagaria (recover) os
-- alertas abertos da outra (o DELETE "não está no atual" varreria a tabela inteira).

ALTER TABLE public.ob_alert_state ADD COLUMN IF NOT EXISTS source text NOT NULL DEFAULT 'engine';
ALTER TABLE public.ob_alert_log   ADD COLUMN IF NOT EXISTS source text;

-- Adaptador: mapeia warmup_health_alerts() (severity, domain, reason, detail) p/ o formato
-- comum do reconcile (alert_key, severity, title, detail, notify). Chaves prefixadas 'warmup:'.
CREATE OR REPLACE FUNCTION public.warmup_alerts_common()
 RETURNS TABLE(alert_key text, severity text, title text, detail text, notify boolean)
 LANGUAGE sql SECURITY DEFINER SET search_path TO 'public'
AS $function$
  select
    'warmup:' || reason || case when domain <> '*' then ':' || domain else '' end,
    severity,
    case reason
      when 'send_errors' then 'Warm-up — falha de envio (' || domain || ')'
      when 'engine_down' then 'Warm-up — envio parado'
      else 'Warm-up — ' || reason end,
    detail,
    true
  from warmup_health_alerts();
$function$;
REVOKE ALL ON FUNCTION public.warmup_alerts_common() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.warmup_alerts_common() TO service_role;

-- Reconciliador GENÉRICO por source. p_source ∈ {'engine','warmup'} escolhe o detector.
-- Diff estado × atual → transições (open/recover) + atualiza estado + loga — tudo escopado por source.
-- DROP IF EXISTS dos temp tables no início: re-chamável na mesma transação (ON COMMIT DROP só cai no commit).
CREATE OR REPLACE FUNCTION public.ob_alert_reconcile(p_source text)
 RETURNS TABLE(transition text, alert_key text, severity text, title text, detail text, notify boolean)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN
  DROP TABLE IF EXISTS _cur;
  DROP TABLE IF EXISTS _out;
  CREATE TEMP TABLE _cur (alert_key text, severity text, title text, detail text, notify boolean) ON COMMIT DROP;
  IF p_source = 'engine' THEN
    INSERT INTO _cur SELECT alert_key, severity, title, detail, notify FROM ob_engine_alerts();
  ELSIF p_source = 'warmup' THEN
    INSERT INTO _cur SELECT alert_key, severity, title, detail, notify FROM warmup_alerts_common();
  ELSE
    RAISE EXCEPTION 'unknown alert source: %', p_source;
  END IF;

  CREATE TEMP TABLE _out (transition text, alert_key text, severity text, title text, detail text, notify boolean) ON COMMIT DROP;

  WITH del AS (
    DELETE FROM ob_alert_state s
    WHERE s.source = p_source
      AND NOT EXISTS (SELECT 1 FROM _cur c WHERE c.alert_key = s.alert_key)
    RETURNING s.alert_key, s.severity, s.title, s.detail, s.notify
  )
  INSERT INTO _out SELECT 'recover', del.alert_key, del.severity, del.title, del.detail, del.notify FROM del;

  WITH ins AS (
    INSERT INTO ob_alert_state (alert_key, severity, title, detail, notify, source)
    SELECT c.alert_key, c.severity, c.title, c.detail, c.notify, p_source
    FROM _cur c
    WHERE NOT EXISTS (SELECT 1 FROM ob_alert_state s WHERE s.alert_key = c.alert_key)
    RETURNING ob_alert_state.alert_key, ob_alert_state.severity, ob_alert_state.title, ob_alert_state.detail, ob_alert_state.notify
  )
  INSERT INTO _out SELECT 'open', ins.alert_key, ins.severity, ins.title, ins.detail, ins.notify FROM ins;

  UPDATE ob_alert_state s SET detail = c.detail, last_seen_at = now()
  FROM _cur c WHERE s.alert_key = c.alert_key AND s.source = p_source;

  INSERT INTO ob_alert_log (transition, alert_key, severity, title, detail, source)
  SELECT o.transition, o.alert_key, o.severity, o.title, o.detail, p_source FROM _out o;

  RETURN QUERY SELECT o.transition, o.alert_key, o.severity, o.title, o.detail, o.notify FROM _out o;
END;
$function$;
REVOKE ALL ON FUNCTION public.ob_alert_reconcile(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ob_alert_reconcile(text) TO service_role;

-- Motor: o reconcile específico vira WRAPPER do genérico (a edge ob-engine-alert não muda).
CREATE OR REPLACE FUNCTION public.ob_engine_alert_reconcile()
 RETURNS TABLE(transition text, alert_key text, severity text, title text, detail text, notify boolean)
 LANGUAGE sql SECURITY DEFINER SET search_path TO 'public'
AS $function$
  SELECT * FROM public.ob_alert_reconcile('engine');
$function$;
REVOKE ALL ON FUNCTION public.ob_engine_alert_reconcile() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ob_engine_alert_reconcile() TO service_role;

-- edges: ob-engine-alert chama ob_engine_alert_reconcile() (= source 'engine');
--        warmup-alert chama ob_alert_reconcile('warmup'). Ambas postam só as transições notify=true.
