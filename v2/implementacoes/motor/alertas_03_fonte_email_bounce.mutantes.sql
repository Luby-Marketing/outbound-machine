-- =============================================================================
-- Mutantes da suíte alertas_03_fonte_email_bounce.test.sql (tarefa 3.0 de prd-alertas-acionaveis).
--
-- Para cada mutante: numa subtransação, recria UMA função com um trecho trocado (a âncora tem de aparecer
-- exatamente uma vez no pg_get_functiondef), roda a suíte inteira (os bytes do arquivo), guarda as asserções que
-- caíram e desfaz tudo. M0 = sem mutação (é a rodada da suíte do arquivo no modo pós, com o md5).
-- "Morto" = caiu a asserção esperada (a P01, md5 dos corpos, cai com qualquer mutante e não conta).
-- Cada resultado também sai num raise warning (MUTANTE …), que fica no log do Postgres mesmo se o cliente desistir
-- de esperar; o resumo final sai no raise exception (MUTANTES … vivos=N).
--
-- Como montar: `PYTHONIOENCODING=utf-8 python alertas_03_fonte_email_bounce.mutantes.py <saida.sql>` troca o
-- marcador da suíte abaixo pelos bytes do .test.sql (LF) e corta este cabeçalho; o texto de saída vai inteiro para
-- o execute_sql. Rodar SÓ depois da parte 2 (modo pós: as âncoras de ob_alert_motivo e do reconcile são as do corpo
-- novo), fora dos minutos 00/15/30/45 e terminando 2 min antes do próximo quarto de hora. ~3 s por mutante, ~12 s o M0.
-- O execute_sql do MCP corta o comando em 120 s (statement_timeout): por isso a rodada vai em TRÊS LOTES, escolhidos
-- pelo 2º argumento do .py — lote 1 = M0 + X*; lote 2 = M0 + L* + N*; lote 3 = M0 + B* + Q* + R* + G*. O md5 da suíte sai já no
-- primeiro raise warning (MUTANTES a03 inicio …), para a prova não depender de o lote terminar.
-- =============================================================================
do $mut$
declare
  v_src text := $A03$__SUITE__$A03$;
  v_res jsonb := '[]'::jsonb;
  m     record;
  v_def text;
  v_n   integer;
  v_msg text;
  v_det text;
  v_pl  jsonb;
  v_vivos integer := 0;
  v_um  jsonb;
  v_lote text[] := __LOTE__;
begin
  raise warning 'MUTANTES a03 inicio suite_md5=% bytes=% lote=%', md5(v_src), octet_length(convert_to(v_src, 'UTF8')), v_lote;
  for m in select * from (values
    ('M0 sem mutacao', null, null, null, null),
    -- detector
    ('X1 200 envios nao mede (> no lugar de >=)', 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', 'when a.env >= a.min_envios', 'when a.env > a.min_envios', 'D01'),
    ('X2 campanha fora de active emite', 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', '       and coalesce(p_status ->> b.campaign_id::text, c.status) = ''active''', '       and true', 'D05'),
    ('X3 p_status ignorado', 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', 'coalesce(p_status ->> b.campaign_id::text, c.status) = ''active''', 'c.status = ''active''', 'D06'),
    ('X4 estado de qualquer fonte vale como aberto', 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', '     where s.source = ''email'';', '     where true;', 'D12'),
    ('X5 p_abertos ignorado (sem histerese pelo parametro)', 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', '    v_abertos := p_abertos;', '    v_abertos := ''{}''::jsonb;', 'D11'),
    ('X6 outro conta como invalido', 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', 'sum(case f.familia when ''bounce_invalido'' then b.inexistente + b.dominio else b.bloqueio end)::int', 'sum(case f.familia when ''bounce_invalido'' then b.inexistente + b.dominio + b.outro else b.bloqueio end)::int', 'D04'),
    ('X7 conta sem o que esta fora do motor', 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', '0)::int as cnt
      from base b
', '0)::int as cnt
      from base b where b.campaign_id is not null
', 'C01'),
    ('X8 conta so com invalido', 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', 'coalesce(sum(b.inexistente + b.dominio + b.bloqueio + b.outro), 0)::int as cnt', 'coalesce(sum(b.inexistente + b.dominio), 0)::int as cnt', 'C01'),
    ('X9 detalhe da conta sem a linha de fora do motor', 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', 'case when t.fora > 0', 'case when false', 'C03'),
    ('X10 estado lido pelo maior nivel avisado, nao pelo atual (review B4)', 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', 'jsonb_object_agg(s.alert_key, s.severity)', 'jsonb_object_agg(s.alert_key, case when s.nivel_avisado >= 2 then ''error'' else s.severity end)', 'R09'),
    ('X11 conta volta a dizer "abaixo de" na borda (review B2)', 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', 'else format(case when n.estrito then', 'else format(case when false then', 'C03'),
    -- limites e banda
    ('L1 sem banda no invalido', 'public.ob_email_bounce_limites()', '(''bounce_invalido'',     2.0, 3.0, false, 0.75, 200)', '(''bounce_invalido'',     2.0, 3.0, false, 0, 200)', 'Y02'),
    ('L2 sem banda na conta', 'public.ob_email_bounce_limites()', '(''resend_conta_bounce'', 3.0, 3.5, true,  0.5,  200)', '(''resend_conta_bounce'', 3.0, 3.5, true,  0,  200)', 'C04'),
    ('L3 sem banda no bloqueio', 'public.ob_email_bounce_limites()', '(''bounce_bloqueio'',     1.0, 2.0, false, 0.5,  200)', '(''bounce_bloqueio'',     1.0, 2.0, false, 0,  200)', 'D11'),
    ('L4 invalido abre em 2,5%', 'public.ob_email_bounce_limites()', '(''bounce_invalido'',     2.0, 3.0,', '(''bounce_invalido'',     2.5, 3.0,', 'D01'),
    ('L5 conta "a partir de" no lugar de "acima de"', 'public.ob_email_bounce_limites()', '(''resend_conta_bounce'', 3.0, 3.5, true,', '(''resend_conta_bounce'', 3.0, 3.5, false,', 'C01'),
    ('L6 minimo de 199 envios', 'public.ob_email_bounce_limites()', 'false, 0.75, 200)', 'false, 0.75, 199)', 'D02'),
    ('L7 janela de 8 dias', 'public.ob_email_bounce_limites()', 'interval ''7 days''', 'interval ''8 days''', 'Y01'),
    ('N1 sem banda de descida da acao', 'public.ob_alert_nivel_banda(numeric,numeric,numeric,boolean,integer,numeric)', '             when coalesce(p_nivel_antes, 0) >= 2
', '             when false
', 'H05'),
    ('N2 sem banda de permanencia da atencao', 'public.ob_alert_nivel_banda(numeric,numeric,numeric,boolean,integer,numeric)', '             when coalesce(p_nivel_antes, 0) >= 1
', '             when false
', 'Y02'),
    ('N3 conta sem o "acima de" na atencao', 'public.ob_alert_nivel_banda(numeric,numeric,numeric,boolean,integer,numeric)', '             when (p_estrito and p_taxa > p_warn)  or (not p_estrito and p_taxa >= p_warn)  then 1
', '             when p_taxa >= p_warn then 1
', 'H03'),
    ('N4 campanha com > no limite de acao', 'public.ob_alert_nivel_banda(numeric,numeric,numeric,boolean,integer,numeric)', '(not p_estrito and p_taxa >= p_error) then 2', '(not p_estrito and p_taxa > p_error) then 2', 'H01'),
    ('N5 a banda deixa subir de nivel', 'public.ob_alert_nivel_banda(numeric,numeric,numeric,boolean,integer,numeric)', '             when coalesce(p_nivel_antes, 0) >= 2
', '             when coalesce(p_nivel_antes, 0) >= 1
', 'H04'),
    -- envios e bounces
    ('B1 janela invertida aceita', 'public.ob_email_envios_bounces(timestamp with time zone,timestamp with time zone)', '  if p_desde is null or p_ate is null or p_ate < p_desde then', '  if false then', 'E03'),
    ('B2 inexistente e dominio trocados', 'public.ob_email_envios_bounces(timestamp with time zone,timestamp with time zone)', 'count(*) filter (where b.categoria = ''invalido_inexistente'')::int as inexistente,
           count(*) filter (where b.categoria = ''invalido_dominio'')::int     as dominio,', 'count(*) filter (where b.categoria = ''invalido_dominio'')::int as inexistente,
           count(*) filter (where b.categoria = ''invalido_inexistente'')::int     as dominio,', 'D14'),
    -- motivo
    ('Q1 campanha fora de active nao e conferida', 'public.ob_alert_motivo(text,text,timestamp with time zone)', '      elsif v_familia <> ''resend_conta_bounce'' and v_status <> ''active'' then', '      elsif false then', 'M04'),
    ('Q2 poucos envios nao e conferido', 'public.ob_alert_motivo(text,text,timestamp with time zone)', '        if v_env < v_lim.min_envios then', '        if false then', 'M03'),
    ('Q3 resolvido sem conferir a taxa', 'public.ob_alert_motivo(text,text,timestamp with time zone)', '        elsif public.ob_alert_nivel_banda(v_taxa, v_lim.warn, v_lim.error, v_lim.estrito, 0, v_lim.banda) = 0 then', '        elsif true then', 'M10'),
    ('Q4 bloqueio soma invalido no motivo', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'when ''bounce_bloqueio'' then b.bloqueio
', 'when ''bounce_bloqueio'' then b.bloqueio + b.inexistente
', 'M02'),
    ('Q5 conta medida so pela campanha', 'public.ob_alert_motivo(text,text,timestamp with time zone)', '         where v_familia = ''resend_conta_bounce'' or b.campaign_id = v_cid;', '         where b.campaign_id = v_cid;', 'M11'),
    -- reconcile
    ('R1 fonte email volta a ser vazia', 'public.ob_alert_reconcile_v2(text)', '    select coalesce(jsonb_agg(to_jsonb(a)), ''[]''::jsonb) into v_atual from public.ob_email_health_alerts(now()) a;', '    v_atual := ''[]''::jsonb;', 'R07'),
    -- gravação de posted_at (review M2)
    ('G1 marca tambem a linha recusada pelo Discord', 'public.ob_alert_marcar_postado(text,jsonb)', '       and l.discord_recusou_em is null
', '', 'G01'),
    ('G2 marca a linha mais antiga', 'public.ob_alert_marcar_postado(text,jsonb)', '     order by l.id desc', '     order by l.id', 'G01'),
    ('G3 marca linha de outra fonte', 'public.ob_alert_marcar_postado(text,jsonb)', '     where l.source = p_source
', '     where true
', 'G02')
  ) as t(id, sig, de, para, esperado)
   where t.sig is null or left(t.id, 1) = any (v_lote)
  loop
    v_msg := null;
    begin
      if m.sig is not null then
        v_def := pg_get_functiondef(to_regprocedure(m.sig));
        v_n := (length(v_def) - length(replace(v_def, m.de, ''))) / length(m.de);
        if v_n <> 1 then
          raise exception using errcode = 'ZM002', message = 'ancora aparece ' || v_n || ' vez(es)';
        end if;
        execute replace(v_def, m.de, m.para);
      end if;
      begin
        execute v_src;
      exception when others then
        v_msg := sqlerrm;
      end;
      raise exception using errcode = 'ZM001', message = coalesce(v_msg, 'a suite nao terminou em PLACAR');
    exception
      when sqlstate 'ZM001' then
        get stacked diagnostics v_det = message_text;
        if v_det like 'PLACAR {%' then
          v_pl := substr(v_det, 8)::jsonb;
          v_um := jsonb_build_object(
            'id', left(m.id, 3),
            'placar', (v_pl ->> 'passaram') || '/' || (v_pl ->> 'asserts'),
            'modo', v_pl ->> 'modo',
            'cairam', (select coalesce(jsonb_agg(left(f, 3)), '[]'::jsonb) from jsonb_array_elements_text(v_pl -> 'falhas') f),
            'morto', case when m.esperado is null then null
                          else exists (select 1 from jsonb_array_elements_text(v_pl -> 'falhas') f where left(f, 3) = m.esperado) end);
          if m.esperado is not null and not exists (select 1 from jsonb_array_elements_text(v_pl -> 'falhas') f where left(f, 3) = m.esperado) then
            v_vivos := v_vivos + 1;
          end if;
        else
          v_um := jsonb_build_object('id', left(m.id, 3), 'erro', left(v_det, 300));
          v_vivos := v_vivos + 1;
        end if;
      when others then
        get stacked diagnostics v_det = message_text;
        v_um := jsonb_build_object('id', left(m.id, 3), 'erro', left(v_det, 300));
        v_vivos := v_vivos + 1;
    end;
    v_res := v_res || v_um;
    raise warning 'MUTANTE a03 %', v_um;
  end loop;
  raise exception 'MUTANTES a03 suite_md5=% bytes=% lote=% vivos=% %', md5(v_src), octet_length(convert_to(v_src, 'UTF8')), v_lote, v_vivos, v_res;
end $mut$;
