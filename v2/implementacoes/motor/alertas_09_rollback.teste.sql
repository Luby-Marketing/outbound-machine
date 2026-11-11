-- =============================================================================
-- Teste do alertas_09_rollback.sql (tarefa 9.0): numa transação que termina em raise (nada fica).
--   0) fixture: um 1º bounce invalido_dominio de um endereço fictício (zzt-rb09-1@k4-rb09.invalid) num domínio com
--      entrega 5 dias antes (exceção entrega_recente), 5 min atrás; e uma rodada REAL da rotina da 9.0, como o cron 127
--      faria: o endereço fica aguardar_2o_bounce, sem supressão, e o cursor passa por ele (o caso do ME1 do review);
--   1–2) o rollback DUAS vezes; depois de cada uma, o estado (md5 dos 3 corpos, funções novas no nome de produção, as
--      renomeadas, as 10 supressões do lote de volta por id e conteúdo, as linhas entrega_recente), o cursor no ponto
--      (20:19:00 UTC, id zero), uma rodada REAL com o corpo antigo (a próxima do cron) que relê e suprime o endereço da
--      fixture — na 2ª vez ele já vem "já suprimido" — e um ensaio de 3 dias com o corpo antigo;
--   3) o cursor já antes do ponto (20:10:00, id ffff…) não é mexido por uma 3ª execução.
-- Uso: num envelope, o marcador entre $RB$ (no v_rb) trocado pelo texto do rollback (LF). Sem endereço real no retorno (só contagens e a fixture).
-- Quando rodar: fora dos minutos x0 (cron 127: a rodada real segura a trava da higiene até o raise) e de 00/15/30/45.
-- =============================================================================
do $t$
declare
  v_rb    text := $RB$@@RB@@$RB$;
  c_nil   constant uuid := '00000000-0000-0000-0000-000000000000';
  c_ponto constant timestamptz := '2026-11-09 20:19:00+00';
  c_end   constant text := 'zzt-rb09-1@k4-rb09.invalid';
  c_ev    constant uuid := 'a1e0b009-0000-4000-8000-000000000001';
  v_b     timestamptz := date_trunc('second', now()) - interval '5 minutes';
  v_e     text[] := '{}';
  v_j     jsonb;
  v_r     jsonb;
  v_ok    boolean;
  v_x     text;
  v_i     int;
begin
  -- 0) fixture e a rodada da 9.0
  insert into email_events (id, provider, event_type, provider_message_id, email_to, payload, created_at, dedupe_key)
  values ('a1e0b009-0000-4000-8000-0000000000d1', 'resend', 'email.delivered', 'zzt-rb09-d1', 'zzt-rb09-x@k4-rb09.invalid', '{}'::jsonb,
          v_b - interval '5 days', 'zzt-rb09-d1'),
         (c_ev, 'resend', 'email.bounced', 'zzt-rb09-p01', c_end,
          jsonb_build_object('type', 'email.bounced', 'data', jsonb_build_object('to', jsonb_build_array(c_end),
            'bounce', jsonb_build_object('type', 'Transient', 'subType', 'General', 'diagnosticCode', jsonb_build_array(
              'smtp; 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for k4-rb09.invalid>')))),
          v_b, 'zzt-rb09-p01');
  v_r := public.ob_email_higiene_tick(false, null, null);
  select x ->> 'acao' || ':' || coalesce(x ->> 'excecao', '-') || ':' || coalesce(x ->> 'bounces_endereco', '-') into v_x
    from jsonb_array_elements(v_r -> 'lista') x where x ->> 'event_id' = c_ev::text;
  v_e := v_e || format('9.0 no ar: fixture=%s suprimida=%s cursor depois dela=%s',
    coalesce(v_x, 'ausente'), public.ob_is_suppressed(c_end, 'email'),
    (select (c.ultimo_created_at, c.ultimo_id) >= (v_b, c_ev) from ob_email_higiene_cursor c where c.nome = 'principal'));

  -- 1–2) o rollback duas vezes
  for v_i in 1 .. 2 loop
    execute v_rb;
    select c.ultimo_created_at = c_ponto and c.ultimo_id = c_nil into v_ok from ob_email_higiene_cursor c where c.nome = 'principal';
    v_r := public.ob_email_higiene_tick(false, null, null);
    select x ->> 'acao' || ':' || coalesce(x ->> 'excecao', '-') into v_x
      from jsonb_array_elements(v_r -> 'lista') x where x ->> 'event_id' = c_ev::text;
    v_j := public.ob_email_higiene_tick(true, now() - interval '3 days', now() - interval '2 minutes');
    v_e := v_e || format('rodada %s: tick=%s carga2=%s carga3=%s · novas no nome=%s · renomeadas _rb09_=%s · lote de volta=%s/10 · entrega_recente=%s'
                         || ' · cursor no ponto=%s · rodada real com o corpo antigo: de=%s ok=%s aguardando=%s fixture=%s suprimida=%s · ensaio ok=%s aguardando=%s',
      v_i,
      left((select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)'::regprocedure), 8),
      left((select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_email_higiene_carga(timestamptz, boolean)'::regprocedure), 8),
      left((select md5(p.prosrc) from pg_proc p where p.oid = 'public.ob_email_higiene_carga(timestamptz, boolean, text[])'::regprocedure), 8),
      (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('ob_email_endereco_limites', 'ob_email_endereco_decisao')),
      (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'ob_email_endereco_%_rb09_%'
          and not has_function_privilege('service_role', p.oid, 'execute')),
      (select count(*) from ob_email_supressao_desfeita d join ob_suppression s on s.id = d.supressao_id
        where d.lote = 'k4_2026-11-09' and to_jsonb(s) = d.linha),
      (select count(*) from ob_suppression s where s.origem = 'dominio_morto_endereco' and s.detalhe ->> 'excecao' = 'entrega_recente'
          and s.value not like 'zzt-rb09-%'),
      v_ok, v_r ->> 'de', v_r ->> 'ok', coalesce(v_r ->> 'enderecos_aguardando_2o_bounce', 'ausente'), coalesce(v_x, 'ausente'),
      public.ob_is_suppressed(c_end, 'email'),
      v_j ->> 'ok', coalesce(v_j ->> 'enderecos_aguardando_2o_bounce', 'ausente'));
  end loop;

  -- 3) cursor já antes do ponto: fica
  update ob_email_higiene_cursor set ultimo_created_at = '2026-11-09 20:10:00+00', ultimo_id = 'ffffffff-ffff-ffff-ffff-ffffffffffff'
   where nome = 'principal';
  execute v_rb;
  v_e := v_e || format('rodada 3 (cursor antes do ponto): cursor intacto=%s',
    (select c.ultimo_created_at = '2026-11-09 20:10:00+00' and c.ultimo_id = 'ffffffff-ffff-ffff-ffff-ffffffffffff'
       from ob_email_higiene_cursor c where c.nome = 'principal'));
  raise exception 'ROLLBACK 9.0 md5=% · %', md5(v_rb), array_to_string(v_e, ' ║ ');
end
$t$;
