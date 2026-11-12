-- =============================================================================
-- Mutantes da suíte alertas_02_reconcile_v2.test.sql (tarefa 2.0 de prd-alertas-acionaveis).
--
-- Para cada mutante: numa subtransação, recria UMA função nova com um trecho trocado (a âncora tem
-- de aparecer exatamente uma vez no corpo), roda a suíte inteira (os bytes do arquivo), guarda as
-- asserções que caíram e desfaz tudo. M0 = sem mutação (é a rodada da suíte do arquivo, com o md5).
-- "Morto" = caiu a asserção esperada (a P01, md5 dos corpos, cai com qualquer mutante e não conta).
--
-- Como montar: `PYTHONIOENCODING=utf-8 python alertas_02_reconcile_v2.mutantes.py <saida.sql>` troca o
-- marcador da suíte abaixo pelos bytes do .test.sql (LF) e corta este cabeçalho; o texto de saída vai
-- inteiro para o execute_sql. O md5 da suíte volta na mensagem final, para conferir com o md5sum.
-- Rodar fora dos minutos 00/15/30/45 e 10 (ver o cabeçalho da suíte). Tempo: ~2 s por mutante.
-- =============================================================================
do $mut$
declare
  v_src text := $A02$__SUITE__$A02$;
  v_res jsonb := '[]'::jsonb;
  m     record;
  v_def text;
  v_n   integer;
  v_msg text;
  v_det text;
  v_pl  jsonb;
  v_vivos integer := 0;
begin
  for m in select * from (values
    ('M0 sem mutacao', null, null, null, null),
    ('S1 envio antes da abertura conta', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'and a.created_at > p_opened_at) then', 'and a.created_at > p_opened_at - interval ''1 day'') then', 'M02'),
    ('S2 convite LinkedIn nao conta como envio', 'public.ob_alert_motivo(text,text,timestamp with time zone)', '''li_invite_sent'', ''li_message_sent'',', '''li_message_sent'',', 'M11'),
    ('S3 pausada tratada como ativa', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'elsif v_camp.status <> ''active'' then', 'elsif v_camp.status not in (''active'', ''paused'') then', 'M03'),
    ('S4 qualquer passo conta como envio pendente', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'and (s.type = ''email'' or s.type like ''linkedin\_%'')) then', 'and true) then', 'M08'),
    ('S5 janela fechada nao e conferida', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'elsif not public.ob_in_window(v_camp.timezone, v_camp.active_days, v_camp.start_hour, v_camp.end_hour) then', 'elsif false then', 'M09'),
    ('S6 erro interno vira resolvido', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'classe := ''encerrado'';
    motivo := ''Não foi possível', 'classe := ''resolvido'';
    motivo := ''Não foi possível', 'M15'),
    ('S7 cold call sem o limite do periodo do alerta (fixture, review B2)', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'and c.attempted_at <= now() - interval ''7 days''
              and c.attempted_at >  p_opened_at - interval ''7 days'') then', 'and c.attempted_at <= now() - interval ''7 days''
              and true) then', 'C02'),
    ('S8 fila LinkedIn so conta campanha ativa', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'where e.assigned_linkedin_account = v_conta
           and e.status in (''active'', ''waiting'');', 'where e.assigned_linkedin_account = v_conta and c.status = ''active''
           and e.status in (''active'', ''waiting'');', 'S03'),
    ('S9 fonte aposentada ignorada', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'if p_source = ''ob_bounce_watch'' then', 'if false then', 'D03'),
    ('S10 remetente ativo/inativo invertido', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'elsif v_ativo then', 'elsif not v_ativo then', 'S01'),
    ('Q1 fila de campanha suspensa vira cadencia terminada (M2)', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'motivo := case when v_suspensas > 0
                         then format(''A fila da campanha', 'motivo := case when false
                         then format(''A fila da campanha', 'M16'),
    ('Q2 fila de remetente suspensa vira fila terminada (M2)', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'motivo := case when v_suspensas > 0
                       then format(''A fila foi suspensa', 'motivo := case when false
                       then format(''A fila foi suspensa', 'S09'),
    ('Q3 cold call pendente na janela vira resolvido (M3)', 'public.ob_alert_motivo(text,text,timestamp with time zone)', '        classe := ''encerrado'';
        motivo := ''Encerrado sem prova de solução: ainda há pedido', '        classe := ''resolvido'';
        motivo := ''Encerrado sem prova de solução: ainda há pedido', 'C03'),
    ('Q4 webhook sem prova de evento novo (M3)', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'and exists (select 1 from li_webhook_raw w where w.received_at > p_opened_at))', 'and true)', 'W02'),
    ('Q5 conta desativada nao e conferida (M3)', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'elsif not v_ativo then', 'elsif false then', 'L02'),
    ('Q6 conta sem prova de envio novo (M3)', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'where o.unipile_account_id = v_resto and o.connection_sent_at > p_opened_at)', 'where o.unipile_account_id = v_resto)', 'L03'),
    ('Q7 rotina sem prova de reacao nova (M3)', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'and ev.created_at > p_opened_at) then', 'and true) then', 'E02'),
    ('Q8 engajamento sem prova de acao nova (M3)', 'public.ob_alert_motivo(text,text,timestamp with time zone)', 'and g.done_at > p_opened_at', 'and true', 'E04'),
    ('Q9 demais volta a ser resolvido (M3)', 'public.ob_alert_motivo(text,text,timestamp with time zone)', '      classe := ''encerrado'';
      motivo := ''A condição deixou de aparecer, sem prova de solução.'';', '      classe := ''resolvido'';
      motivo := ''A condição deixou de aparecer, sem prova de solução.'';', 'D01'),
    ('A1 descida nao atualiza o estado', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', '<> public.ob_alert_severidade_nivel(s.severity)', '> public.ob_alert_severidade_nivel(s.severity)', 'R09'),
    ('A2 fonte aposentada fecha com mensagem', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', '''notify'', del.notify and not v_aposentada,', '''notify'', del.notify,', 'R23'),
    ('A3 fechamento sem motivo', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', '''motivo_classe'', del.f_classe, ''motivo'', del.f_motivo)', '''motivo_classe'', null, ''motivo'', null)', 'R12'),
    ('A4 chave repetida pega o nivel mais baixo', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', 'public.ob_alert_severidade_nivel(x.severity) desc) d;', 'public.ob_alert_severidade_nivel(x.severity)) d;', 'R15'),
    ('A5 rodada boa sem contagem', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', '          jsonb_array_length(v_out))', '          0)', 'R16'),
    ('A6 descida fora da auditoria', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', 'from jsonb_to_recordset(v_out || v_desce)', 'from jsonb_to_recordset(v_out)', 'R09'),
    ('A7 escalada vira reescalada', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', '                  then ''escalate''
', '                  then ''reescalate''
', 'R05'),
    ('A8 conjunto nulo aceito (fecha tudo calado)', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', 'if p_atual is null or jsonb_typeof(p_atual) <> ''array'' then', 'if false then', 'R19'),
    ('A9 descida e reescalada viram mensagem', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', 'where e ->> ''transition'' = ''escalate''), ''[]''::jsonb);', 'where e ->> ''transition'' in (''escalate'', ''deescalate'', ''reescalate'')), ''[]''::jsonb);', 'R09'),
    ('Y1 sem histerese: escala acima do nivel atual (A1)', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', '> greatest(public.ob_alert_severidade_nivel(s.severity),
                                coalesce(s.nivel_avisado, public.ob_alert_severidade_nivel(s.severity)))', '> public.ob_alert_severidade_nivel(s.severity)', 'Y01'),
    ('Y2 escalada nao grava o nivel avisado (A1)', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', 'nivel_avisado = case when mud.tipo = ''escalate'' and mud.s_notify', 'nivel_avisado = case when false', 'Y01'),
    ('Y3 abertura sem nivel avisado (A1)', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', 'case when c.notify then public.ob_alert_severidade_nivel(c.severity) end', 'null::integer', 'R01'),
    ('Y4 log sem o estado de antes (B3)', 'public.ob_alert_reconcile_v2_aplicar(text,jsonb)', 'o.motivo_classe, o.motivo, o.antes
', 'o.motivo_classe, o.motivo, null::jsonb
', 'Y02'),
    ('U2 desfazer nao devolve o nivel avisado (A1/B3)', 'public.ob_alert_desfazer(jsonb)', 'nivel_avisado = (v_log.antes ->> ''nivel_avisado'')::integer', 'nivel_avisado = s.nivel_avisado', 'Y02'),
    ('U3 desfazer nao devolve o titulo (B3)', 'public.ob_alert_desfazer(jsonb)', 'title         = coalesce(v_log.antes ->> ''title'', s.title),', 'title         = s.title,', 'Y02'),
    ('U4 desfazer nao marca o log (B3)', 'public.ob_alert_desfazer(jsonb)', 'update ob_alert_log l set discord_recusou_em = now() where l.id = v_log.id;', 'null;', 'Y04'),
    ('U5 desfazer engole a linha que falta (B3)', 'public.ob_alert_desfazer(jsonb)', '      v_falhas := v_falhas || jsonb_build_object(''alert_key'', r.alert_key, ''transition'', r.transition,
                                                 ''erro'', ''linha do log não encontrada'');', '      null;', 'Y06'),
    ('V1 engine sem status visto', 'public.ob_alert_reconcile_v2(text)', '    perform public.ob_campaign_status_visto_atualizar();', '    null;', 'V06'),
    ('V2 fonte desconhecida aceita', 'public.ob_alert_reconcile_v2(text)', 'if p_source is null or p_source not in (''engine'', ''email'', ''ob_bounce_watch'', ''warmup'') then', 'if p_source is null then', 'R21'),
    ('T1 status mudou e o desde fica', 'public.ob_campaign_status_visto_atualizar()', 'set status = c.status, desde = now(), visto_em = now()', 'set status = c.status, visto_em = now()', 'V05'),
    ('T2 campanha nova com desde = now() (review B1)', 'public.ob_campaign_status_visto_atualizar()', 'select c.id, c.status, coalesce(c.updated_at, c.created_at, now()), now()
    from ob_campaigns c
  on conflict', 'select c.id, c.status, now(), now()
    from ob_campaigns c
  on conflict', 'V02'),
    ('T3 linha orfa fica', 'public.ob_campaign_status_visto_atualizar()', 'where not exists (select 1 from ob_campaigns c where c.id = v.campaign_id);', 'where false;', 'V03'),
    ('O1 claim sem a lista de notificaveis', 'public.ob_alert_oneshot_claim(integer,interval)', 'or public.ob_eng_lifecycle_notifiable(split_part(l.alert_key, '':'', 2)))', 'or true)', 'O01'),
    ('O2 claim so com o prefixo antigo', 'public.ob_alert_oneshot_claim(integer,interval)', 'and (starts_with(l.alert_key, ''eng_lifecycle:'') or starts_with(l.alert_key, ''spam_complaint:''))
       and l.ts', 'and starts_with(l.alert_key, ''eng_lifecycle:'')
       and l.ts', 'O01'),
    ('O3 idade maxima nula some calado', 'public.ob_alert_oneshot_claim(integer,interval)', 'coalesce(p_max_age, interval ''24 hours'')', 'p_max_age', 'O09'),
    ('O4 spam com 24 h como o ciclo de vida (B8)', 'public.ob_alert_oneshot_claim(integer,interval)', 'case when starts_with(l.alert_key, ''spam_complaint:'') then interval ''7 days''', 'case when false then interval ''7 days''', 'O01'),
    ('O5 ciclo de vida com 7 dias como o spam (B8)', 'public.ob_alert_oneshot_claim(integer,interval)', 'else coalesce(p_max_age, interval ''24 hours'') end', 'else interval ''7 days'' end', 'O10'),
    ('U1 unclaim nao idempotente', 'public.ob_alert_oneshot_unclaim(bigint[])', '     and l.posted_at is not null
', '', 'O07'),
    ('G1 resumo com notify=false', 'public.ob_alert_digest(integer)', '   where s.notify
', '   where true
', 'G02'),
    ('G2 resumo volta a listar o vigia antigo (review M1)', 'public.ob_alert_digest(integer)', '     and s.source in (''engine'', ''email'', ''warmup'')
', '     and s.source in (''engine'', ''email'', ''warmup'', ''ob_bounce_watch'')
', 'G02'),
    ('G3 resumo fora de ordem', 'public.ob_alert_digest(integer)', '   order by s.opened_at, s.alert_key;', '   order by s.alert_key;', 'G02'),
    ('G4 aviso de fonte so com 3 h', 'public.ob_alert_digest(integer)', 'r.ultima_rodada_em < now() - interval ''1 hour''', 'r.ultima_rodada_em < now() - interval ''3 hours''', 'G04'),
    ('G5 p_dias nulo aceito', 'public.ob_alert_digest(integer)', 'if p_dias is null or p_dias < 0 then', 'if false then', 'G07'),
    ('N1 warning sem nivel', 'public.ob_alert_severidade_nivel(text)', '           when ''warning''  then 1
', '', 'H04'),
    ('I1 idade em dias no singular', 'public.ob_alert_idade_texto(interval)', ''' dias''', ''' dia''', 'H10')
  ) as t(id, sig, de, para, esperado)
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
          v_res := v_res || jsonb_build_object(
            'id', m.id,
            'placar', (v_pl ->> 'passaram') || '/' || (v_pl ->> 'asserts'),
            'cairam', (select coalesce(jsonb_agg(left(f, 3)), '[]'::jsonb) from jsonb_array_elements_text(v_pl -> 'falhas') f),
            'morto', case when m.esperado is null then null
                          else exists (select 1 from jsonb_array_elements_text(v_pl -> 'falhas') f where left(f, 3) = m.esperado) end);
          if m.esperado is not null and not exists (select 1 from jsonb_array_elements_text(v_pl -> 'falhas') f where left(f, 3) = m.esperado) then
            v_vivos := v_vivos + 1;
          end if;
        else
          v_res := v_res || jsonb_build_object('id', m.id, 'erro', left(v_det, 300));
          v_vivos := v_vivos + 1;
        end if;
      when others then
        get stacked diagnostics v_det = message_text;
        v_res := v_res || jsonb_build_object('id', m.id, 'erro', left(v_det, 300));
        v_vivos := v_vivos + 1;
    end;
  end loop;
  raise exception 'MUTANTES suite_md5=% bytes=% vivos=% %', md5(v_src), octet_length(convert_to(v_src, 'UTF8')), v_vivos, v_res;
end $mut$;
