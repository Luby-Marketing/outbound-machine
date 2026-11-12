-- =============================================================================
-- alertas_05c_limite_janela_mais_1h  |  tarefa 5.0 de prd-alertas-acionaveis — decisão K1 da Karime (06/11)
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). O limite do ramo 8 (campaign_stale) passa de "uma janela" para
-- "uma janela + 1 h" (review M1 da 5.0: com "uma janela", a campanha de um lote por dia na abertura da janela fica
-- com margem igual à duração do lote; basta o lote do dia seguinte atrasar uma rodada para sair o par abre/🟢).
-- Reprodução de 30 dias (5_task.md): 1,23–1,55 aberturas por dia útil com "+1 h", contra 1,27–1,86 com "uma
-- janela"; a meta da 5.0 (≤ 1 por dia útil) fica registrada como NÃO atingida.
--
-- Só muda o corpo de ob_motor_limite_sem_envio (o ÚNICO lugar do limite, lido pelo ramo 8 e pelo texto do aviso,
-- "limite Nh"): `select p_janela_horas` → `select p_janela_horas + 1`. Patch âncora-aborta: corpo vivo com md5
-- 1cd86005…, troca do trecho, prova reversa, atributos e grants iguais (só postgres e service_role).
-- ROLLBACK: o mesmo bloco com c_de e c_para trocados e c_md5_antes = o md5 novo (ver motor/alertas_06_rollback.sql,
--   bloco 0, que devolve o corpo 1cd86005).
-- =============================================================================
do $limite$
declare
  c_md5_antes constant text := '1cd86005660318bea553314585d87b91';
  c_de   constant text := $de$
  -- Hoje: UMA janela (decisão K1 da Karime pendente). "Uma janela + 1 h" = p_janela_horas + 1.
  select p_janela_horas
$de$;
  c_para constant text := $para$
  -- Decisão K1 da Karime (06/11/2026): UMA JANELA + 1 H (margem para o lote diário que atrasa; review M1 da 5.0).
  select p_janela_horas + 1
$para$;
  c_sig  constant regprocedure := 'public.ob_motor_limite_sem_envio(numeric)'::regprocedure;
  v_src  text;
  v_novo text;
  v_def  text;
  v_attr text;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p where p.oid = c_sig;
  if md5(v_src) is distinct from c_md5_antes then
    raise exception 'ob_motor_limite_sem_envio mudou (md5 % <> %): patch abortado', md5(v_src), c_md5_antes;
  end if;
  if (length(v_src) - length(replace(v_src, c_de, ''))) / length(c_de) <> 1 then
    raise exception 'ob_motor_limite_sem_envio: âncora não aparece exatamente 1 vez: patch abortado';
  end if;
  v_novo := replace(v_src, c_de, c_para);
  if md5(replace(v_novo, c_para, c_de)) <> c_md5_antes then
    raise exception 'ob_motor_limite_sem_envio: prova reversa falhou: patch abortado';
  end if;
  v_def := pg_get_functiondef(c_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception 'ob_motor_limite_sem_envio: corpo não encontrado 1 vez na definição: patch abortado';
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> md5(v_novo) then
    raise exception 'ob_motor_limite_sem_envio: o corpo gravado não é o corpo novo';
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = c_sig) <> v_attr then
    raise exception 'ob_motor_limite_sem_envio: atributos ou grants mudaram';
  end if;
  if public.ob_motor_limite_sem_envio(9) <> 10 then
    raise exception 'ob_motor_limite_sem_envio: limite(9) <> 10 depois do patch';
  end if;
end;
$limite$;

comment on function public.ob_motor_limite_sem_envio(numeric) is
  'Tarefa 5.0 (review K1): limite do ramo 8 em horas de envio sem enviar o tipo pendente. Decisão K1 da Karime em 06/11/2026: uma janela + 1 h.';
