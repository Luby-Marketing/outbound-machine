-- =============================================================================
-- alertas_14c_openrouter_alertas_rollback.sql  |  desfaz alertas_14c_openrouter_alertas.sql (tarefa 13.0, 13.6)
--
-- Sem DROP (o apply_migration do MCP recusa): devolve o corpo de antes do detector e do motivo por patch âncora-aborta
-- (tira a peça 20 e os três ramos openrouter_*, conferindo o md5 de partida e o de chegada) e aposenta as funções novas
-- tirando o EXECUTE de service_role (o detector, dono postgres, deixa de chamá-las). Para apagá-las de vez, pelo SQL
-- Editor: drop function public.ob_openrouter_alerts(timestamptz), public.ob_openrouter_saldo_limites(),
-- public.ob_openrouter_config_limites(), public.ob_openrouter_sonda_limites(),
-- public.ob_openrouter_alvo(text, text, text, uuid), public.ob_openrouter_codigo_do_motivo(text);
--
-- Efeito: os avisos openrouter_* deixam de aparecer; os que estiverem abertos fecham na rodada seguinte como ⚪ ("A
-- condição deixou de aparecer, sem prova de solução"), porque o motivo também perde os ramos. Nada mais muda.
-- ⚠️ Aplicar com um aviso openrouter_* aberto POSTA esse ⚪ no Discord na rodada seguinte do cron 38.
-- Ordem: depois da 14d, primeiro alertas_14d_openrouter_ajustes_rollback.sql (este aborta se o motivo não for o da 14c).
-- Review da B1 (O3): a mesma guarda da migração — corpo 1 vez em pg_get_functiondef e atributos/ACL iguais antes e depois.
-- =============================================================================
do $rb$
declare
  c_det   constant regprocedure := 'public.ob_engine_alerts()'::regprocedure;
  c_mot   constant regprocedure := 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure;
  c_det_novo  constant text := 'b6a79aace867cd33bf609561284f8f02';
  c_det_antes constant text := '95932fce92c9a1451dd9ed998cc3263b';
  c_mot_novo  constant text := '9bb1507c18ce91b1462308784859aa86';
  c_mot_antes constant text := '87741e39937b6609fecb35706c893bfd';
  c_peca      constant text := $p20$
  union all
  -- =========================================================================
  -- 20) OPENROUTER - saldo da conta, falha de configuracao da conta/chave/modelo e sonda de saldo parada - NOTIFICA
  --     condicoes em ob_openrouter_alerts() (tarefa 13.0 de prd-alertas-acionaveis, 13.6), que nunca lanca
  select o.alert_key, o.severity, o.title, o.detail, o.notify from public.ob_openrouter_alerts() o$p20$;
  v_src  text;
  v_novo text;
  v_def  text;
  v_attr text;
  v_ini  int;
  v_fim  int;
begin
  -- detector: tira a peça 20 (do "\n  union all\n  -- ===\n  -- 20) OPENROUTER" até o fim do select dela)
  select p.prosrc, format('%s %s %s %s %s %s', p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.proowner::regrole, p.proacl)
    into v_src, v_attr from pg_proc p where p.oid = c_det;
  if md5(v_src) is distinct from c_det_novo then
    raise exception 'rollback 14c: ob_engine_alerts não é o da 14c (md5 %): abortado', md5(v_src);
  end if;
  if (length(v_src) - length(replace(v_src, c_peca, ''))) / length(c_peca) <> 1 then
    raise exception 'rollback 14c: peça 20 não aparece 1 vez: abortado';
  end if;
  v_novo := replace(v_src, c_peca, '');
  if md5(v_novo) <> c_det_antes then
    raise exception 'rollback 14c: o detector sem a peça 20 não volta a % (deu %): abortado', c_det_antes, md5(v_novo);
  end if;
  v_def := pg_get_functiondef(c_det);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'rollback 14c: corpo do detector não aparece 1 vez na definição: abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select format('%s %s %s %s %s %s', p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_det) is distinct from v_attr then
    raise exception 'rollback 14c: atributos ou grants do detector mudaram';
  end if;

  -- motivo: tira o bloco que começa na linha do comentário da 14c e termina antes do "else" final
  select p.prosrc, format('%s %s %s %s %s %s', p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.proowner::regrole, p.proacl)
    into v_src, v_attr from pg_proc p where p.oid = c_mot;
  if md5(v_src) is distinct from c_mot_novo then
    raise exception 'rollback 14c: ob_alert_motivo não é o da 14c (md5 %): abortado', md5(v_src);
  end if;
  v_ini := strpos(v_src, E'\n\n    -- tarefa 13.0 (OpenRouter, alertas_14c)');
  v_fim := strpos(v_src, E'\n\n    else\n      classe := ''encerrado'';\n      motivo := ''A condição deixou de aparecer, sem prova de solução.'';');
  if v_ini = 0 or v_fim <= v_ini then
    raise exception 'rollback 14c: âncoras do motivo não encontradas: abortado';
  end if;
  v_novo := left(v_src, v_ini - 1) || substr(v_src, v_fim);
  if md5(v_novo) <> c_mot_antes then
    raise exception 'rollback 14c: o motivo sem os ramos não volta a % (deu %): abortado', c_mot_antes, md5(v_novo);
  end if;
  v_def := pg_get_functiondef(c_mot);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'rollback 14c: corpo do motivo não aparece 1 vez na definição: abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select format('%s %s %s %s %s %s', p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_mot) is distinct from v_attr then
    raise exception 'rollback 14c: atributos ou grants do motivo mudaram';
  end if;

  if (select md5(p.prosrc) from pg_proc p where p.oid = c_det) <> c_det_antes
     or (select md5(p.prosrc) from pg_proc p where p.oid = c_mot) <> c_mot_antes then
    raise exception 'rollback 14c: corpos gravados não são os de antes';
  end if;
  raise warning 'rollback 14c: ob_engine_alerts % -> %, ob_alert_motivo % -> %', c_det_novo, c_det_antes, c_mot_novo, c_mot_antes;
end;
$rb$;

revoke execute on function public.ob_openrouter_alerts(timestamptz) from service_role;
revoke execute on function public.ob_openrouter_saldo_limites() from service_role;
revoke execute on function public.ob_openrouter_config_limites() from service_role;
revoke execute on function public.ob_openrouter_sonda_limites() from service_role;
revoke execute on function public.ob_openrouter_alvo(text, text, text, uuid) from service_role;
revoke execute on function public.ob_openrouter_codigo_do_motivo(text) from service_role;
