-- =============================================================================
-- Mutantes da suíte alertas_04_higiene_email.test.sql (tarefa 4.0 de prd-alertas-acionaveis, depois do review:
-- trechos 1 a 3 do espelho).
--
-- Para cada mutante: numa subtransação, recria UMA função com um trecho trocado (a âncora tem de aparecer
-- exatamente uma vez no pg_get_functiondef), roda a suíte inteira (os bytes do arquivo), guarda as asserções que
-- caíram e desfaz tudo. M0 = sem mutação (é a rodada da suíte do arquivo, com o md5).
-- "Morto" = caiu a asserção esperada (a P01, md5 dos corpos, cai com qualquer mutante e não conta).
-- Cada resultado também sai num raise warning (MUTANTE a04 …), que fica no log do Postgres mesmo se o cliente
-- desistir de esperar; o resumo final sai no raise exception (MUTANTES a04 … vivos=N).
--
-- Como montar: `PYTHONIOENCODING=utf-8 python alertas_04_higiene_email.mutantes.py <saida.sql> <lote 1|2>` troca o
-- marcador da suíte pelos bytes do .test.sql (LF) e o do lote pela lista de mutantes, e corta este cabeçalho.
-- O execute_sql corta em 120 s: M0 ~8 s e ~3 s por mutante, então são 2 lotes (20 + 20).
-- Rodar fora dos minutos 00/15/30/45 e de 12:00–12:10 UTC, terminando 2 min antes do próximo quarto de hora.
-- As âncoras vão em $q$…$q$ e nenhuma tem as palavras que o execute_sql recusa.
-- =============================================================================
do $mut$
declare
  v_src text := $A04$__SUITE__$A04$;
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
  c_tick  constant text := 'public.ob_email_higiene_tick(boolean,timestamp with time zone,timestamp with time zone)';
  c_carga constant text := 'public.ob_email_higiene_carga(timestamp with time zone,boolean)';
  c_carga3 constant text := 'public.ob_email_higiene_carga(timestamp with time zone,boolean,text[])';
  c_exc   constant text := 'public.ob_email_excecao_dominio(text,timestamp with time zone,timestamp with time zone,boolean)';
  c_ev    constant text := 'public.ob_email_higiene_eventos_v2(timestamp with time zone,uuid,timestamp with time zone,integer)';
  c_ent   constant text := 'public.ob_email_ultima_entrega(text[],timestamp with time zone,timestamp with time zone)';
  c_desf  constant text := 'public.ob_desfazer_supressao_dominio(text)';
  c_texto constant text := 'public.ob_email_reclamacao_texto(text,timestamp with time zone)';
  c_vigia constant text := 'public.ob_email_higiene_vigia(timestamp with time zone)';
  c_eha   constant text := 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)';
begin
  raise warning 'MUTANTES a04 inicio suite_md5=% bytes=% lote=%', md5(v_src), octet_length(convert_to(v_src, 'UTF8')), v_lote;
  for m in select * from (values
    ('M0 sem mutacao', null, null, null, null),
    -- regra do RF-13 com a região (ob_email_excecao_dominio de 4 argumentos)
    ('K1 borda de 30 dias exclusiva', c_exc, $q$when p_ultima_entrega >= p_ref - interval '30 days'$q$, $q$when p_ultima_entrega > p_ref - interval '30 days'$q$, 'U02'),
    ('K2 dominio da Luby sem excecao propria', c_exc, $q$when p_grupo = 'luby' then 'dominio_luby'$q$, $q$when false then 'dominio_luby'$q$, 'U02'),
    ('K3 provedor publico sem excecao', c_exc, $q$when p_grupo is not null then 'provedor_publico'$q$, $q$when false then 'provedor_publico'$q$, 'U02'),
    ('K4 janela de entrega de 40 dias', c_exc, $q$interval '30 days' then 'entrega_recente'$q$, $q$interval '40 days' then 'entrega_recente'$q$, 'C01'),
    ('KR so_regiao_sa vira dominio inteiro (A1)', c_exc, $q$when not coalesce(p_falhou_us, false) then 'so_regiao_sa'$q$, $q$when false then 'so_regiao_sa'$q$, 'U04'),
    ('KV revisado vira provedor_publico (M1)', c_exc, $q$when p_grupo = 'revisado' then 'revisado_manual'$q$, $q$when false then 'revisado_manual'$q$, 'U04'),
    -- região do envio
    ('ER regiao sem a caixa do motor', c_ev, $q$where o.resend_email_id = e.provider_message_id$q$, $q$where false$q$, 'R01'),
    ('TR historico da us-east-1 so do lote', c_tick, $q$from public.ob_email_higiene_eventos_v2(v_ate - c_janela_us, null, v_ate, 1000000) e$q$, $q$from public.ob_email_higiene_eventos_v2(v_de_ts, v_de_id, v_ate, 1000000) e$q$, 'D03'),
    ('TS falha de qualquer regiao conta como us', c_tick, $q$where e.categoria = 'invalido_dominio' and e.regiao = 'us-east-1'$q$, $q$where e.categoria = 'invalido_dominio' and e.regiao is not null$q$, 'D01'),
    ('CR carga ignora a regiao', c_carga, $q$decid.bounces_us > 0),$q$, $q$true),$q$, 'C01'),
    -- rotina
    ('TA ensaio grava a supressao de dominio', c_tick, $q$        if not v_dry then
          insert into ob_suppression (type, value, reason, origem, detalhe)
          values ('domain'$q$, $q$        if true then
          insert into ob_suppression (type, value, reason, origem, detalhe)
          values ('domain'$q$, 'D02'),
    ('TB cursor nao anda', c_tick, $q$ultimo_created_at = coalesce(v_ult_ts, c.ultimo_created_at),$q$, $q$ultimo_created_at = c.ultimo_created_at,$q$, 'T09'),
    ('TC reclamacao sem idempotencia', c_tick, $q$      if exists (select 1 from ob_alert_log l where l.alert_key = 'spam_complaint:' || r.event_id::text) then$q$, $q$      if false then$q$, 'I02'),
    ('TD reclamacao sem chamada a edge', c_tick, $q$  if not v_dry and v_rec > 0 then$q$, $q$  if not v_dry and v_rec > 99 then$q$, 'T01'),
    ('TE segredo ausente dito transitorio', c_tick, $q$v_disparo := jsonb_build_object('status', 'secret_ausente', 'transitorio', false);$q$, $q$v_disparo := jsonb_build_object('status', 'secret_lookup_failed', 'transitorio', true);$q$, 'E01'),
    ('TF falha de leitura engolida (vira ausente)', c_tick, $q$      v_disparo := jsonb_build_object('status', 'secret_lookup_failed', 'transitorio', true, 'sqlstate', sqlstate, 'erro', left(sqlerrm, 200));$q$, $q$      v_secret := null;$q$, 'E02'),
    ('TG sem a margem de 1 min', c_tick, $q$  v_ate := coalesce(p_ate, now() - c_margem);$q$, $q$  v_ate := coalesce(p_ate, now());$q$, 'S03'),
    ('TH empate de created_at perde evento', c_ev, $q$     and (e.created_at, e.id) > (p_apos_ts, coalesce(p_apos_id, '00000000-0000-0000-0000-000000000000'::uuid))$q$, $q$     and e.created_at > p_apos_ts$q$, 'Q01'),
    ('TI diagnostico sem mascara de e-mail', c_ev, $q$nullif(left(regexp_replace(coalesce(b.diag, ''), '[^\s<>"''()\[\];:,=]+@[A-Za-z0-9.-]+', '<email>', 'g'), 300), '')$q$, $q$nullif(left(coalesce(b.diag, ''), 300), '')$q$, 'T03'),
    ('TJ entrega depois do bounce ignorada', c_ent, $q$             and e.created_at <  p_ate) x$q$, $q$             and e.created_at <  p_desde + interval '30 days') x$q$, 'D01'),
    ('TK lista devolve o endereco', c_tick, $q$'acao', 'suprimir_endereco', 'excecao', v_exc, 'regiao', r.regiao);$q$, $q$'acao', 'suprimir_endereco', 'excecao', v_exc, 'regiao', r.regiao, 'endereco', r.endereco);$q$, 'L01'),
    ('TL dominio ja suprimido ignorado', c_tick, $q$      if r.dominio = any (v_doms)
         or exists (select 1 from ob_suppression s where s.type = 'domain' and s.value = r.dominio) then$q$, $q$      if r.dominio = any (v_doms) then$q$, 'D01'),
    ('TM ensaio chama a edge', c_tick, $q$  if not v_dry and v_rec > 0 then$q$, $q$  if v_rec > 0 then$q$, 'D02'),
    ('BL rotina sem a trava unica (B5)', c_tick, $q$    perform pg_advisory_xact_lock(hashtext('ob_email_higiene'));
    -- uma rodada por vez$q$, $q$    -- uma rodada por vez$q$, 'B01'),
    -- vigia (M3)
    ('VA rodada real sem rastro', c_tick, $q$ultima_rodada_em  = clock_timestamp(),$q$, $q$ultima_rodada_em  = c.ultima_rodada_em,$q$, 'V01'),
    ('VB vigia com 60 min de tolerancia', c_vigia, $q$v_c.ultima_rodada_em < p_agora - interval '30 minutes'$q$, $q$v_c.ultima_rodada_em < p_agora - interval '60 minutes'$q$, 'V03'),
    ('VC vigia avisa a falha transitoria', c_vigia, $q$-> 'disparo' ->> 'status' = 'secret_ausente'$q$, $q$-> 'disparo' ->> 'status' in ('secret_ausente', 'secret_lookup_failed')$q$, 'V05'),
    ('VD vigia avisa na reproducao historica', c_vigia, $q$if p_agora is null or p_agora < now() - interval '5 minutes' then$q$, $q$if p_agora is null then$q$, 'V03'),
    ('VE vigia sem olhar o cron', c_vigia, $q$if not coalesce(v_ativo, false) then$q$, $q$if false then$q$, 'V03'),
    ('VF detector sem a linha do vigia', c_eha, $q$from public.ob_email_higiene_vigia(p_agora) v;$q$, $q$from public.ob_email_higiene_vigia(p_agora) v where false;$q$, 'V04'),
    -- carga
    ('CP lista aprovada converte qualquer decisao (4.5)', c_carga3, $q$case when r.decisao_regra = 'so_endereco:so_regiao_sa' and r.dominio = any (v_apr) then 'suprimir_dominio'$q$, $q$case when r.dominio = any (v_apr) then 'suprimir_dominio'$q$, 'C10'),
    ('CQ lista aprovada sem normalizar (4.5)', c_carga3, $q$array(select distinct lower(btrim(x))$q$, $q$array(select distinct x$q$, 'C10'),
    ('CA carga ignora o ja suprimido', c_carga, $q$case when decid.ja_suprimido then 'ja_suprimido'$q$, $q$case when false then 'ja_suprimido'$q$, 'C01'),
    ('CB carga real suprime o dominio das excecoes', c_carga, $q$     where d ->> 'decisao' = 'suprimir_dominio'
    on conflict$q$, $q$     where d ->> 'decisao' <> 'ja_suprimido'
    on conflict$q$, 'C07'),
    ('CC carga devolve os enderecos', c_carga, $q$(select coalesce(jsonb_agg(d - 'ends'), '[]'::jsonb) from jsonb_array_elements(v_doms) d)$q$, $q$(select coalesce(jsonb_agg(d), '[]'::jsonb) from jsonb_array_elements(v_doms) d)$q$, 'C05'),
    ('CD cursor da carga antes do fim da janela', c_carga, $q$    values ('principal', v_ate, '00000000-0000-0000-0000-000000000000')$q$, $q$    values ('principal', v_ate - interval '1 hour', '00000000-0000-0000-0000-000000000000')$q$, 'C08'),
    ('CL carga sem a trava unica (B5)', c_carga, $q$  if not v_dry then
    perform pg_advisory_xact_lock(hashtext('ob_email_higiene'));
  end if;$q$, $q$  if false then
    perform pg_advisory_xact_lock(hashtext('ob_email_higiene'));
  end if;$q$, 'C09'),
    -- desfazer e texto
    ('XA desfazer remove supressao de qualquer origem', c_desf, $q$   where s.type = 'domain' and s.value = v_dom and s.origem = 'dominio_morto'$q$, $q$   where s.type = 'domain' and s.value = v_dom$q$, 'X02'),
    ('XB desfazer sem normalizar o dominio', c_desf, $q$v_dom text := lower(btrim(coalesce(p_dominio, '')));$q$, $q$v_dom text := coalesce(p_dominio, '');$q$, 'X01'),
    ('XR desfazer sem memoria (M1)', c_desf, $q$    insert into ob_dominios_publicos (dominio, grupo) values (v_dom, 'revisado')
    on conflict (dominio) do nothing;$q$, $q$    perform 1;$q$, 'X04'),
    ('RA aviso sem a caixa de envio', c_texto, $q$case when v_caixa is not null then ', enviado pela caixa ' || v_caixa else '' end$q$, $q$''$q$, 'T06')
  ) as t(id, sig, de, para, esperado)
   where t.sig is null or split_part(t.id, ' ', 1) = any (v_lote)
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
            'id', split_part(m.id, ' ', 1),
            'placar', (v_pl ->> 'passaram') || '/' || (v_pl ->> 'asserts'),
            'ms', v_pl -> 'ms',
            'cairam', (select coalesce(jsonb_agg(left(f, 3)), '[]'::jsonb) from jsonb_array_elements_text(v_pl -> 'falhas') f),
            'morto', case when m.esperado is null then null
                          else exists (select 1 from jsonb_array_elements_text(v_pl -> 'falhas') f where left(f, 3) = m.esperado) end);
          if m.esperado is not null and not exists (select 1 from jsonb_array_elements_text(v_pl -> 'falhas') f where left(f, 3) = m.esperado) then
            v_vivos := v_vivos + 1;
          end if;
          if m.esperado is null and not (v_pl ->> 'ok')::boolean then
            v_vivos := v_vivos + 1;  -- o M0 tem de passar inteiro
          end if;
        else
          v_um := jsonb_build_object('id', split_part(m.id, ' ', 1), 'erro', left(v_det, 300));
          v_vivos := v_vivos + 1;
        end if;
      when others then
        get stacked diagnostics v_det = message_text;
        v_um := jsonb_build_object('id', split_part(m.id, ' ', 1), 'erro', left(v_det, 300));
        v_vivos := v_vivos + 1;
    end;
    v_res := v_res || v_um;
    raise warning 'MUTANTE a04 %', v_um;
  end loop;
  raise exception 'MUTANTES a04 suite_md5=% bytes=% lote=% vivos=% %', md5(v_src), octet_length(convert_to(v_src, 'UTF8')), v_lote, v_vivos, v_res;
end $mut$;
