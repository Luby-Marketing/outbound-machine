-- =============================================================================
-- alertas_07 · TESTE DA RÉGUA M2 (review MA1 da 7.0) — só leitura: termina SEMPRE em raise, nada fica gravado.
--
-- Gera o texto de um 🟢 de bounce com o ob_alert_motivo VIVO (a campanha de bounce com 200+ envios em 7 dias e a taxa
-- de endereço inválido abaixo de 2%, sem estado aberto: o motivo devolve "A taxa voltou para X% em 7 dias …"), grava em
-- ob_alert_log, numa janela de 2032 onde só existe a fixture, quatro fechamentos:
--   F1 🟢 bounce (o texto real)                      → não pode ser suspeito;
--   F2 🟢 com "janela" (regra errada de propósito)    → tem de ser suspeito;
--   F3 ⚪ "Encerrado sem solução: … passou de 7 dias …" (texto real do cold call) → não entra (não é 🟢);
--   F4 🟢 com "passou de 7 dias" (regra errada)        → tem de ser suspeito;
-- e roda a consulta M2 de alertas_07_medicao.sql, com o padrão novo e com o antigo ("7 dias" solto), sobre essa janela.
-- Esperado: novo = 4 fechamentos, 4 com motivo, 3 🟢, 2 suspeitos (F2, F4); antigo = 3 suspeitos (pega também o F1).
-- =============================================================================
do $t$
declare
  v_cid    uuid;
  v_txt    text;
  v_classe text;
  v_novo   jsonb;
  v_antigo jsonb;
  c_novo   constant text := '(janela|pausad|arquivad|encerrad|prazo|passou de 7 dias|menos de 200|cadência terminou|sem envio pendente)';
  c_antigo constant text := '(janela|pausad|arquivad|encerrad|prazo|7 dias|menos de 200|cadência terminou|sem envio pendente)';
begin
  select b.campaign_id into v_cid
    from public.ob_email_envios_bounces(now() - interval '7 days', now()) b
    join ob_campaigns c on c.id = b.campaign_id and c.status = 'active'
   group by b.campaign_id
  having sum(b.enviados) >= 200 and 100.0 * sum(b.inexistente + b.dominio) / sum(b.enviados) < 1.25
   order by sum(b.enviados) desc limit 1;
  if v_cid is null then
    raise exception 'TESTE M2: nenhuma campanha com 200+ envios e inválido < 1,25%% em 7 dias para gerar o 🟢 real';
  end if;
  select m.classe, m.motivo into v_classe, v_txt
    from public.ob_alert_motivo('bounce_invalido:' || v_cid, 'email', now() - interval '1 day') m;
  if v_classe is distinct from 'resolvido' or v_txt !~ 'em 7 dias' then
    raise exception 'TESTE M2: o motivo vivo não deu o 🟢 de bounce esperado: % | %', v_classe, v_txt;
  end if;

  insert into ob_alert_log (ts, transition, alert_key, severity, title, detail, source, motivo_classe, motivo) values
    ('2032-03-01 10:00Z', 'recover', 'bounce_invalido:zzt-a07-f1', 'warn', 'fixture a07', null, 'email',  'resolvido', v_txt),
    ('2032-03-01 10:01Z', 'recover', 'campaign_stale:zzt-a07-f2',  'error', 'fixture a07', null, 'engine', 'resolvido',
     'A janela de envio da campanha fechou, sem envio desde o aviso.'),
    ('2032-03-01 10:02Z', 'recover', 'cold_call_enrich:zzt-a07-f3', 'warn', 'fixture a07', null, 'engine', 'encerrado',
     'Encerrado sem solução: o pedido de telefone passou de 7 dias sem retorno do Apollo.'),
    ('2032-03-01 10:03Z', 'recover', 'cold_call_enrich:zzt-a07-f4', 'warn', 'fixture a07', null, 'engine', 'resolvido',
     'Encerrado sem solução: o pedido de telefone passou de 7 dias sem retorno do Apollo.');

  with p as (select timestamptz '2032-03-01 00:00Z' as ini, timestamptz '2032-03-02 00:00Z' as fim)
  select jsonb_build_object(
           'fechamentos', count(*),
           'com_motivo', count(*) filter (where l.motivo_classe in ('resolvido', 'encerrado') and nullif(btrim(l.motivo), '') is not null),
           'resolvidos', count(*) filter (where l.motivo_classe = 'resolvido'),
           'suspeitos', count(*) filter (where l.motivo_classe = 'resolvido' and l.motivo ~* c_novo),
           'suspeitos_chaves', string_agg(l.alert_key, ' ' order by l.ts) filter (where l.motivo_classe = 'resolvido' and l.motivo ~* c_novo)),
         jsonb_build_object(
           'suspeitos', count(*) filter (where l.motivo_classe = 'resolvido' and l.motivo ~* c_antigo),
           'suspeitos_chaves', string_agg(l.alert_key, ' ' order by l.ts) filter (where l.motivo_classe = 'resolvido' and l.motivo ~* c_antigo))
    into v_novo, v_antigo
    from ob_alert_log l, p
   where l.ts >= p.ini and l.ts < p.fim and l.transition = 'recover' and l.source in ('engine', 'email');

  raise exception 'TESTE M2 %: 🟢 real = "%" · padrão novo % · padrão antigo %',
    case when (v_novo ->> 'suspeitos')::int = 2 and v_novo ->> 'suspeitos_chaves' = 'campaign_stale:zzt-a07-f2 cold_call_enrich:zzt-a07-f4'
              and (v_novo ->> 'fechamentos')::int = 4 and (v_novo ->> 'com_motivo')::int = 4 and (v_novo ->> 'resolvidos')::int = 3
              and (v_antigo ->> 'suspeitos')::int = 3
         then 'OK' else 'FALHOU' end,
    v_txt, v_novo, v_antigo;
end $t$;
