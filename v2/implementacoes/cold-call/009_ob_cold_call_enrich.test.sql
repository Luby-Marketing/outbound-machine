-- =============================================================================
-- Suite das RPCs do enriquecimento de telefone (tarefa 4.0, subtarefas 4.1, 4.3 e 4.11)
--   ob_cold_call_enrich_candidates  e  ob_cold_call_phone_apply   (migracoes 007, 010, 013, 017)
--
-- Colar o ARQUIVO INTEIRO numa unica chamada de execute_sql (as tabelas temporarias nao passam
-- de uma chamada para outra). Sao tres passos:
--   PASSO 1 - linha de base (contagem do controle e impressao digital de people/ob_leads)
--   PASSO 2 - casos que gravam, todos desfeitos no fim (excecao proposital 'CE_ROLLBACK')
--   PASSO 3 - prova do rollback e o relatorio
--
-- Notas:
--  * Os casos usam pessoas REAIS da fila, escolhidas na hora pela propria RPC de candidatos.
--    Nenhum telefone real e' lido nem impresso: os numeros dos casos sao ficticios (+1555010xxxx)
--    e o "nao sobrescreve" compara md5, nao o numero.
--  * O passo 2 grava em ob_cold_call_phone_enrich, people.phones e ob_leads (religacao por
--    ob_enrich_apply, como a edge faz). Tudo e' desfeito; o passo 3 prova.
--  * concat_ws escreve booleano como t/f (mesma armadilha da suite 005): os esperados usam t/f.
--  * Os casos 45/46 criam uma empresa e uma pessoa 'ZZ-TESTE-COLD-CALL' (desfeitas com o resto).
--  * Nao tem caso: 'duplicado' (a mesma pessoa em duas linhas da fila) - fabricar exigiria
--    eventos em ob_activities. A regra esta na RPC (particao por e-mail/LinkedIn normalizado).
-- =============================================================================

-- PASSO 1 ---------------------------------------------------------------------
create temp table if not exists _ce_base as
select (select count(*) from ob_cold_call_phone_enrich) as n_ctl,
       (select md5(string_agg(id::text || '|' || coalesce(phones, '~'), ',' order by id)) from people) as h_people,
       (select md5(string_agg(id::text || '|' || coalesce(people_id::text, '~') || '|' || coalesce(variables::text, '~'), ',' order by id))
          from ob_leads) as h_leads;
select n_ctl, left(h_people, 8) h_people, left(h_leads, 8) h_leads from _ce_base;


-- PASSO 2 ---------------------------------------------------------------------
create temp table if not exists _ce_rep (n int, teste text, resultado text);
truncate _ce_rep;

create or replace function pg_temp.ce(p_n int, p_teste text, p_obtido text, p_esperado text)
returns jsonb language sql as $f$
  select jsonb_build_array(jsonb_build_object('n', p_n, 'teste', p_teste, 'resultado',
    case when p_obtido is not distinct from p_esperado then 'OK - ' || coalesce(p_obtido, 'null')
         else 'FALHOU - esperado ' || coalesce(p_esperado, 'null') || ', veio ' || coalesce(p_obtido, 'null') end));
$f$;

do $t$
declare
  res  jsonb := '[]'::jsonb;
  c0   jsonb;  c1 jsonb;
  l_ap uuid;   l_ap2 uuid;  l_ap3 uuid;  l_ap4 uuid;
  l_rl uuid;   p_rl uuid;               -- religar_e_apollo: pessoa existe sem telefone
  l_ok uuid;   p_ok uuid;   h_ok text;  -- pessoa da fila que ja tem telefone em people
  r    jsonb;  antes text;  n int;
begin
  begin
    c0 := ob_cold_call_enrich_candidates(500, 90);

    -- escolha dos casos
    select (x->>'lead_id')::uuid into l_ap from jsonb_array_elements(c0->'candidatos') x
     where x->>'acao' = 'apollo' and x->>'people_id' is null order by x->>'pk' limit 1;
    select (x->>'lead_id')::uuid into l_ap2 from jsonb_array_elements(c0->'candidatos') x
     where x->>'acao' = 'apollo' and x->>'people_id' is null and (x->>'lead_id')::uuid <> l_ap order by x->>'pk' limit 1;
    select (x->>'lead_id')::uuid into l_ap3 from jsonb_array_elements(c0->'candidatos') x
     where x->>'acao' = 'apollo' and x->>'people_id' is null and (x->>'lead_id')::uuid not in (l_ap, l_ap2) order by x->>'pk' limit 1;
    select (x->>'lead_id')::uuid into l_ap4 from jsonb_array_elements(c0->'candidatos') x
     where x->>'acao' = 'apollo' and x->>'people_id' is null and (x->>'lead_id')::uuid not in (l_ap, l_ap2, l_ap3) order by x->>'pk' limit 1;
    select (x->>'lead_id')::uuid, (x->>'reuse_people_id')::uuid into l_rl, p_rl from jsonb_array_elements(c0->'candidatos') x
     where x->>'acao' = 'religar_e_apollo' order by x->>'pk' limit 1;
    select q.lead_id, q.people_id into l_ok, p_ok from ob_cold_call_queue q
      join people p on p.id = q.people_id
     where ob_clean_phone(p.phones) is not null order by q.pk limit 1;
    h_ok := (select md5(coalesce(phones, '~')) from people where id = p_ok);

    res := res || pg_temp.ce(1, 'casos encontrados na fila (4 apollo, 1 religar_e_apollo, 1 com telefone)',
      ((l_ap is not null)::int + (l_ap2 is not null)::int + (l_ap3 is not null)::int + (l_ap4 is not null)::int
       + (l_rl is not null)::int + (l_ok is not null)::int)::text, '6');

    ---------------------------------------------------------------- candidatos
    res := res || pg_temp.ce(2, 'candidatos: ordem por pts_30d desc e recencia desc',
      (select count(*)::text from (
         select q.pts_30d, q.last_signal_at, x.o,
                lag(q.pts_30d) over (order by x.o) as p_ant, lag(q.last_signal_at) over (order by x.o) as s_ant
           from jsonb_array_elements(c0->'candidatos') with ordinality x(c, o)
           join ob_cold_call_queue q on q.pk = x.c->>'pk') z
        where z.p_ant < z.pts_30d or (z.p_ant = z.pts_30d and z.s_ant < z.last_signal_at)), '0');
    res := res || pg_temp.ce(3, 'candidatos: ninguem que ja tem telefone na fila',
      (select count(*)::text from jsonb_array_elements(c0->'candidatos') x
         join ob_cold_call_queue q on q.pk = x->>'pk' where q.phone is not null), '0');
    res := res || pg_temp.ce(4, 'candidatos: elegiveis = religar + apollo (+ restantes); sem_telefone = elegiveis + fora',
      ((c0->>'elegiveis')::int = (c0->>'n_religar')::int + (c0->>'n_apollo')::int + (c0->>'restantes_apollo')::int
       and (c0->>'sem_telefone')::int = (c0->>'elegiveis')::int
           + (select sum(v::int) from jsonb_each_text(c0->'fora') as f(k, v)))::text, 'true');
    c1 := ob_cold_call_enrich_candidates(5, 90);
    res := res || pg_temp.ce(5, 'candidatos: p_limit conta so quem vai ao Apollo (religar nao entra no limite)',
      (select count(*) filter (where x->>'acao' in ('apollo', 'religar_e_apollo'))::text || '|'
            || (count(*) filter (where x->>'acao' = 'religar') = (c0->>'n_religar')::int)::text
         from jsonb_array_elements(c1->'candidatos') x), '5|true');
    res := res || pg_temp.ce(6, 'candidatos: os 5 do limite sao os 5 primeiros da ordem completa',
      (select string_agg(x->>'pk', ',' order by o) from jsonb_array_elements(c1->'candidatos') with ordinality t(x, o)
        where x->>'acao' <> 'religar')
      , (select string_agg(x->>'pk', ',' order by o) from (
           select x, o from jsonb_array_elements(c0->'candidatos') with ordinality t(x, o)
            where x->>'acao' <> 'religar' order by o limit 5) s));
    res := res || pg_temp.ce(7, 'candidatos: religar aponta para people com telefone e mesmo e-mail/LinkedIn',
      (select count(*)::text from jsonb_array_elements(c0->'candidatos') x
         join ob_leads l on l.id = (x->>'lead_id')::uuid
         join people p on p.id = (x->>'reuse_people_id')::uuid
        where x->>'acao' = 'religar'
          and not (ob_clean_phone(p.phones) is not null
                   and (ob_norm_email(p.email) = ob_norm_email(l.email)
                        or ob_norm_linkedin(p.linkedin_page) = ob_norm_linkedin(l.linkedin_url)))), '0');
    res := res || pg_temp.ce(8, 'candidatos: apollo leva details sem lead_id; religar nao leva details',
      (select count(*)::text from jsonb_array_elements(c0->'candidatos') x
        where (x->>'acao' = 'religar' and x ? 'details')
           or (x->>'acao' <> 'religar' and (not x ? 'details' or x->'details' ? 'lead_id'))), '0');

    ---------------------------------------------------------------- tentativa
    antes := (select count(*)::text from ob_cold_call_phone_enrich);
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object(
           'evento', 'tentativa', 'lead_id', l_ap, 'status', 'pending', 'apollo_person_id', 'zz-ap-1', 'credits_est', 1)));
    res := res || pg_temp.ce(10, 'apply: dry_run por padrao nao grava',
      (r->>'dry_run') || '|' || (select count(*)::text from ob_cold_call_phone_enrich), 'true|' || antes);

    r := ob_cold_call_phone_apply(jsonb_build_array(
           jsonb_build_object('evento', 'tentativa', 'lead_id', l_ap,  'status', 'pending', 'apollo_person_id', 'zz-ap-1',
                              'apollo_request_id', '-42', 'credits_est', 1),
           jsonb_build_object('evento', 'tentativa', 'lead_id', l_ap2, 'status', 'pending', 'apollo_person_id', 'zz-ap-2', 'credits_est', 1),
           jsonb_build_object('evento', 'tentativa', 'lead_id', l_ap3, 'status', 'pending', 'apollo_person_id', 'zz-ap-3', 'credits_est', 1),
           jsonb_build_object('evento', 'tentativa', 'lead_id', l_ok,  'status', 'pending', 'apollo_person_id', 'zz-ap-ok', 'credits_est', 1)),
         false);
    res := res || pg_temp.ce(11, 'apply: tentativa pending abre a linha (pk = lead sem people, sem resolved_at)',
      (select string_agg(concat_ws('|', c.pk = l_ap::text, c.status, c.resolved_at is null, c.attempts, c.credits_est, c.apollo_request_id), ';')
         from ob_cold_call_phone_enrich c where c.lead_id = l_ap), 't|pending|t|1|1|-42');
    res := res || pg_temp.ce(12, 'apply: pk de quem ja tem people e'' o people_id',
      (select (c.pk = p_ok::text)::text from ob_cold_call_phone_enrich c where c.lead_id = l_ok), 'true');
    res := res || pg_temp.ce(13, 'fila: pendente aparece como phone_status pendente',
      (select phone_status from ob_cold_call_queue where lead_id = l_ap), 'pendente');
    c1 := ob_cold_call_enrich_candidates(500, 90);
    res := res || pg_temp.ce(14, 'candidatos: quem esta pendente sai (fora.pendente = os de antes + 3)',
      (c1->'fora'->>'pendente') || '|' ||
      (select count(*)::text from jsonb_array_elements(c1->'candidatos') x where (x->>'lead_id')::uuid in (l_ap, l_ap2, l_ap3)),
      ((c0->'fora'->>'pendente')::int + 3)::text || '|0');

    ---------------------------------------------------------------- webhook
    -- dry_run: calcula sem gravar
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook', 'apollo_person_id', 'zz-ap-1',
           'phone_numbers', jsonb_build_array(jsonb_build_object('sanitized_number', '+15550100001', 'type_cd', 'mobile',
                                                                  'status_cd', 'valid_number')))));
    res := res || pg_temp.ce(20, 'webhook dry_run: diz o que faria (reserva) e nao muda a linha',
      (r->'resultados'->0->>'resultado') || '|' ||
      (select c.status || '|' || coalesce(c.phone, 'null') from ob_cold_call_phone_enrich c where c.lead_id = l_ap),
      'reserva|pending|null');

    -- real, pessoa sem people: vai para a reserva, celular soma 8 creditos
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook', 'apollo_person_id', 'zz-ap-1',
           'status', 'success',
           'phone_numbers', jsonb_build_array(jsonb_build_object('sanitized_number', '+15550100001', 'type_cd', 'mobile',
                                                                  'status_cd', 'valid_number')))), false);
    res := res || pg_temp.ce(21, 'webhook: sem people grava na reserva, fecha found e soma 8 creditos (celular)',
      (r->>'reservas') || '|' ||
      (select concat_ws('|', c.status, c.phone, c.resolved_at is not null, c.credits_est) from ob_cold_call_phone_enrich c where c.lead_id = l_ap),
      '1|found|+15550100001|t|9');
    res := res || pg_temp.ce(22, 'fila: o telefone da reserva aparece, phone_status ok',
      (select phone || '|' || phone_status from ob_cold_call_queue where lead_id = l_ap), '+15550100001|ok');

    -- reentrega: nada muda
    antes := (select row_to_json(c)::text from ob_cold_call_phone_enrich c where c.lead_id = l_ap);
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook', 'apollo_person_id', 'zz-ap-1',
           'phone_numbers', jsonb_build_array(jsonb_build_object('sanitized_number', '+15550109999', 'type_cd', 'mobile')))), false);
    res := res || pg_temp.ce(23, 'webhook: reentrega devolve ja_resolvido e nao muda a linha',
      (r->'resultados'->0->>'resultado') || '|' ||
      ((select row_to_json(c)::text from ob_cold_call_phone_enrich c where c.lead_id = l_ap) = antes)::text,
      'ja_resolvido|true');

    -- desconhecido
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook', 'apollo_person_id', 'zz-nao-existe',
           'phone_numbers', '[]'::jsonb)), false);
    res := res || pg_temp.ce(24, 'webhook: pessoa desconhecida', (r->>'desconhecidos') || '|' || (r->'resultados'->0->>'resultado'),
      '1|desconhecido');

    -- melhor numero
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook', 'apollo_person_id', 'zz-ap-2',
           'phone_numbers', jsonb_build_array(
             jsonb_build_object('sanitized_number', '+15550102001', 'type_cd', 'work_hq',     'status_cd', 'valid_number', 'confidence_cd', 'high', 'position', 0),
             jsonb_build_object('sanitized_number', '+15550102002', 'type_cd', 'mobile',      'status_cd', 'invalid_number', 'position', 1),
             jsonb_build_object('sanitized_number', '+15550102003', 'type_cd', 'mobile',      'status_cd', 'valid_number', 'confidence_cd', 'low',
                                'dnc_status_cd', 'found', 'position', 2),
             jsonb_build_object('sanitized_number', '+15550102004', 'type_cd', 'mobile',      'status_cd', 'valid_number', 'confidence_cd', 'low', 'position', 3),
             jsonb_build_object('raw_number', ' ''+15550102005 ', 'type_cd', 'mobile',        'status_cd', 'valid_number', 'confidence_cd', 'high', 'position', 4),
             jsonb_build_object('sanitized_number', '', 'type_cd', 'mobile', 'status_cd', 'valid_number', 'confidence_cd', 'high', 'position', 5)))),
         false);
    res := res || pg_temp.ce(25, 'webhook: melhor numero = valido, celular, fora de DNC, maior confianca (raw limpo)',
      (select phone from ob_cold_call_phone_enrich where lead_id = l_ap2), '+15550102005');

    -- sem numero: not_found
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook', 'apollo_person_id', 'zz-ap-3',
           'status', 'success', 'phone_numbers', '[]'::jsonb)), false);
    res := res || pg_temp.ce(26, 'webhook: sem numero fecha not_found, sem custo extra; fila mostra nao_encontrado',
      (select concat_ws('|', c.status, c.credits_est) from ob_cold_call_phone_enrich c where c.lead_id = l_ap3) || '|' ||
      (select phone_status from ob_cold_call_queue where lead_id = l_ap3), 'not_found|1|nao_encontrado');

    -- nao sobrescreve telefone existente em people
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook', 'apollo_person_id', 'zz-ap-ok',
           'phone_numbers', jsonb_build_array(jsonb_build_object('sanitized_number', '+15550103001', 'type_cd', 'mobile')))), false);
    res := res || pg_temp.ce(27, 'webhook: people com telefone -> people_ja_tinha e o numero de people nao muda',
      (r->'resultados'->0->>'resultado') || '|' ||
      ((select md5(coalesce(phones, '~')) from people where id = p_ok) = h_ok)::text || '|' ||
      coalesce((select phone from ob_cold_call_phone_enrich where lead_id = l_ok), 'null'),
      'people_ja_tinha|true|null');

    -- religar (como a edge) e depois o telefone chega para a pessoa sem numero: grava em people
    perform ob_enrich_apply(jsonb_build_array(jsonb_build_object('lead_id', l_rl, 'people_id', p_rl, 'status', 'reused')), false);
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object(
           'evento', 'tentativa', 'lead_id', l_rl, 'status', 'pending', 'apollo_person_id', 'zz-ap-rl', 'credits_est', 1)), false);
    res := res || pg_temp.ce(28, 'religar: lead ligado a people e tentativa aberta com pk = people_id',
      (select (l.people_id = p_rl)::text from ob_leads l where l.id = l_rl) || '|' ||
      (select (c.pk = p_rl::text)::text from ob_cold_call_phone_enrich c where c.lead_id = l_rl), 'true|true');
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook', 'apollo_person_id', 'zz-ap-rl',
           'phone_numbers', jsonb_build_array(jsonb_build_object('sanitized_number', '+15550104001', 'type_cd', 'work_direct')))), false);
    res := res || pg_temp.ce(29, 'webhook: people sem telefone -> gravado em people.phones, reserva vazia, sem +8 (nao e'' celular)',
      (r->'resultados'->0->>'resultado') || '|' ||
      (select phones from people where id = p_rl) || '|' ||
      (select concat_ws('|', coalesce(c.phone, 'null'), c.credits_est) from ob_cold_call_phone_enrich c where c.lead_id = l_rl),
      'gravado_people|+15550104001|null|1');
    res := res || pg_temp.ce(30, 'fila: o telefone de people aparece para a pessoa religada',
      (select phone || '|' || phone_status from ob_cold_call_queue where pk = p_rl::text), '+15550104001|ok');

    ---------------------------------------------------------------- prazo de nova tentativa
    update ob_cold_call_phone_enrich set attempted_at = now() - interval '100 days' where lead_id = l_ap3;
    c1 := ob_cold_call_enrich_candidates(500, 90);
    res := res || pg_temp.ce(31, 'candidatos: not_found de 100 dias volta; com prazo de 120 dias, nao',
      (select count(*)::text from jsonb_array_elements(c1->'candidatos') x where (x->>'lead_id')::uuid = l_ap3) || '|' ||
      (select count(*)::text from jsonb_array_elements(ob_cold_call_enrich_candidates(500, 120)->'candidatos') x
        where (x->>'lead_id')::uuid = l_ap3), '1|0');

    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object(
           'evento', 'tentativa', 'lead_id', l_ap4, 'status', 'error', 'error_reason', 'apollo_422')), false);
    c1 := ob_cold_call_enrich_candidates(500, 90);
    res := res || pg_temp.ce(32, 'candidatos: erro recente fica fora (erro_recente)',
      (select count(*)::text from jsonb_array_elements(c1->'candidatos') x where (x->>'lead_id')::uuid = l_ap4) || '|' ||
      ((c1->'fora'->>'erro_recente')::int >= 1)::text, '0|true');
    update ob_cold_call_phone_enrich set attempted_at = now() - interval '8 days' where lead_id = l_ap4;
    res := res || pg_temp.ce(33, 'candidatos: erro de 8 dias volta',
      (select count(*)::text from jsonb_array_elements(ob_cold_call_enrich_candidates(500, 90)->'candidatos') x
        where (x->>'lead_id')::uuid = l_ap4), '1');
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object(
           'evento', 'tentativa', 'lead_id', l_ap4, 'status', 'pending', 'apollo_person_id', 'zz-ap-4', 'credits_est', 1)), false);
    res := res || pg_temp.ce(34, 'apply: nova tentativa reaproveita a linha (attempts 2, erro limpo, creditos somam)',
      (select concat_ws('|', count(*), max(attempts), coalesce(max(error_reason), 'null'), max(credits_est), max(status))
         from ob_cold_call_phone_enrich where lead_id = l_ap4), '1|2|null|1|pending');

    -- so a marca de nao-ligar decide (achado do piloto, migracao 013): dois celulares validos, mesma
    -- confianca; o da lista de nao-ligar ('found') vem na posicao 0 e perde para o da posicao 1
    insert into ob_cold_call_phone_enrich (pk, apollo_person_id, status) values ('zz-ce-dnc', 'zz-ap-dnc', 'pending');
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook', 'apollo_person_id', 'zz-ap-dnc',
           'phone_numbers', jsonb_build_array(
             jsonb_build_object('sanitized_number', '+15550106001', 'type_cd', 'mobile', 'status_cd', 'valid_number',
                                'confidence_cd', 'high', 'dnc_status_cd', 'found', 'position', 0),
             jsonb_build_object('sanitized_number', '+15550106002', 'type_cd', 'mobile', 'status_cd', 'valid_number',
                                'confidence_cd', 'high', 'dnc_status_cd', 'pending', 'position', 1)))), false);
    res := res || pg_temp.ce(35, 'webhook: numero na lista de nao-ligar (dnc found) perde para o que nao esta',
      (select phone || '|' || phone_dnc from ob_cold_call_phone_enrich where pk = 'zz-ce-dnc'), '+15550106002|false');

    -- 017 (achado M4): a marca de nao-ligar vem antes do tipo: um direto limpo ganha de um celular na lista
    insert into ob_cold_call_phone_enrich (pk, apollo_person_id, status) values ('zz-ce-dnc2', 'zz-ap-dnc2', 'pending');
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook', 'apollo_person_id', 'zz-ap-dnc2',
           'phone_numbers', jsonb_build_array(
             jsonb_build_object('sanitized_number', '+15550107001', 'type_cd', 'mobile', 'status_cd', 'valid_number',
                                'confidence_cd', 'high', 'dnc_status_cd', 'found', 'position', 0),
             jsonb_build_object('sanitized_number', '+15550107002', 'type_cd', 'work_direct', 'status_cd', 'valid_number',
                                'confidence_cd', 'low', 'dnc_status_cd', 'not_found', 'position', 1)))), false);
    res := res || pg_temp.ce(36, 'webhook: celular na lista de nao-ligar perde para direto limpo (marca gravada: false)',
      (select phone || '|' || phone_dnc from ob_cold_call_phone_enrich where pk = 'zz-ce-dnc2'), '+15550107002|false');
    insert into ob_cold_call_phone_enrich (pk, apollo_person_id, status) values ('zz-ce-dnc3', 'zz-ap-dnc3', 'pending');
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook', 'apollo_person_id', 'zz-ap-dnc3',
           'phone_numbers', jsonb_build_array(jsonb_build_object('sanitized_number', '+15550108001', 'type_cd', 'mobile',
                                'status_cd', 'valid_number', 'dnc_status_cd', 'found')))), false);
    res := res || pg_temp.ce(37, 'webhook: so ha numero na lista de nao-ligar -> grava e marca phone_dnc = true',
      (select phone || '|' || phone_dnc from ob_cold_call_phone_enrich where pk = 'zz-ce-dnc3'), '+15550108001|true');

    -- 017 (achado M2): a marca "em voo" e a tentativa que a fecha contam como uma tentativa so
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object(
           'evento', 'tentativa', 'lead_id', l_ap3, 'status', 'error', 'error_reason', 'apollo_em_voo')), false);
    res := res || pg_temp.ce(38, 'em voo: marca vira error/apollo_em_voo e a pessoa fica fora (erro_recente)',
      (select concat_ws('|', status, error_reason) from ob_cold_call_phone_enrich where lead_id = l_ap3) || '|' ||
      (select count(*)::text from jsonb_array_elements(ob_cold_call_enrich_candidates(500, 90)->'candidatos') x
        where (x->>'lead_id')::uuid = l_ap3), 'error|apollo_em_voo|0');
    antes := (select attempts::text from ob_cold_call_phone_enrich where lead_id = l_ap3);
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object(
           'evento', 'tentativa', 'lead_id', l_ap3, 'status', 'pending', 'apollo_person_id', 'zz-ap-3b', 'credits_est', 1)), false);
    res := res || pg_temp.ce(39, 'em voo -> pending: attempts nao sobe, erro limpo',
      (select concat_ws('|', status, coalesce(error_reason, 'null'), (attempts::text = antes)) from ob_cold_call_phone_enrich where lead_id = l_ap3),
      'pending|null|t');

    -- found por religacao (como a edge faz com quem ja tem telefone na pessoa existente): custo zero.
    -- O caso e' montado: uma empresa e uma pessoa ZZ-TESTE com o e-mail de um lead da fila e um
    -- telefone ficticio (a fila real ja nao tem caso 'religar' depois do piloto).
    select (x->>'lead_id')::uuid into l_rl from jsonb_array_elements(c0->'candidatos') x
     where x->>'acao' = 'apollo' and x->>'people_id' is null and x->'details' ? 'email'
       and (x->>'lead_id')::uuid not in (l_ap, l_ap2, l_ap3, l_ap4)
     order by x->>'pk' limit 1;
    insert into targets (name) values ('ZZ-TESTE-COLD-CALL') returning id into p_rl;
    insert into people (company_id, name, email, phones)
    values (p_rl, 'ZZ-TESTE-COLD-CALL', (select ob_norm_email(email) from ob_leads where id = l_rl), '+15550109001')
    returning id into p_rl;
    res := res || pg_temp.ce(45, 'candidatos: pessoa existente com telefone e mesmo e-mail -> acao religar, sem details',
      (select concat_ws('|', x->>'acao', (x->>'reuse_people_id')::uuid = p_rl, x ? 'details')
         from jsonb_array_elements(ob_cold_call_enrich_candidates(500, 90)->'candidatos') x
        where (x->>'lead_id')::uuid = l_rl), 'religar|t|f');
    perform ob_enrich_apply(jsonb_build_array(jsonb_build_object('lead_id', l_rl, 'people_id', p_rl, 'status', 'reused')), false);
    r := ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object(
           'evento', 'tentativa', 'lead_id', l_rl, 'status', 'found', 'credits_est', 0)), false);
    res := res || pg_temp.ce(46, 'religar: tentativa found sem custo, fechada, e a fila mostra o telefone da pessoa',
      (select concat_ws('|', c.status, c.credits_est, c.resolved_at is not null, c.pk = p_rl::text)
         from ob_cold_call_phone_enrich c where c.lead_id = l_rl) || '|' ||
      (select phone || '|' || phone_status from ob_cold_call_queue where pk = p_rl::text), 'found|0|t|t|+15550109001|ok');

    ---------------------------------------------------------------- entradas invalidas e seguranca
    r := ob_cold_call_phone_apply(jsonb_build_array(
           jsonb_build_object('evento', 'outra'),
           jsonb_build_object('evento', 'tentativa', 'lead_id', l_ap, 'status', 'qualquer'),
           jsonb_build_object('evento', 'tentativa', 'lead_id', gen_random_uuid(), 'status', 'pending'),
           jsonb_build_object('evento', 'tentativa', 'lead_id', 'nao-e-uuid', 'status', 'pending'),
           jsonb_build_object('evento', 'webhook')), false);
    res := res || pg_temp.ce(40, 'apply: entradas invalidas viram erros por linha, sem derrubar o lote',
      (select string_agg(coalesce(e->>'erro', '?'), ',' order by (e->>'indice')::int) from jsonb_array_elements(r->'erros') e),
      'evento_invalido,status_invalido,lead_inexistente,invalid input syntax for type uuid: "nao-e-uuid",sem_apollo_person_id');
    begin
      perform ob_cold_call_phone_apply('{}'::jsonb, false);
      res := res || pg_temp.ce(41, 'apply: p_rows que nao e'' array e'' recusado', 'aceitou', 'recusou');
    exception when raise_exception then
      res := res || pg_temp.ce(41, 'apply: p_rows que nao e'' array e'' recusado', 'recusou', 'recusou');
    end;
    res := res || pg_temp.ce(42, 'seguranca: anon e authenticated sem execute; service_role com execute (3 funcoes)',
      (select string_agg(concat_ws(':', f, has_function_privilege('anon', f, 'execute'),
                                   has_function_privilege('authenticated', f, 'execute'),
                                   has_function_privilege('service_role', f, 'execute')), ',' order by f)
         from unnest(array['public.ob_cold_call_enrich_candidates(integer,integer)',
                           'public.ob_cold_call_phone_apply(jsonb,boolean)',
                           'public.ob_cold_call_webhook_token()']) f),
      'public.ob_cold_call_enrich_candidates(integer,integer):f:f:t,'
      || 'public.ob_cold_call_phone_apply(jsonb,boolean):f:f:t,'
      || 'public.ob_cold_call_webhook_token():f:f:t');
    res := res || pg_temp.ce(43, 'apply: a resposta nunca traz telefone',
      (select count(*)::text from (values (ob_cold_call_phone_apply(jsonb_build_array(jsonb_build_object('evento', 'webhook',
         'apollo_person_id', 'zz-ap-4', 'phone_numbers', jsonb_build_array(jsonb_build_object('sanitized_number', '+15550105001')))), true)::text)) v(t)
        where t like '%5550105001%'), '0');
    res := res || pg_temp.ce(44, 'candidatos e'' STABLE (leitura pura); apply nao e''',
      (select string_agg(proname || ':' || provolatile::text, ',' order by proname) from pg_proc
        where proname in ('ob_cold_call_enrich_candidates', 'ob_cold_call_phone_apply') and pronamespace = 'public'::regnamespace),
      'ob_cold_call_enrich_candidates:s,ob_cold_call_phone_apply:v');

    raise exception 'CE_ROLLBACK';
  exception when others then
    if sqlerrm <> 'CE_ROLLBACK' then
      res := res || jsonb_build_array(jsonb_build_object('n', 999, 'teste', 'a suite abortou antes do fim',
                                                         'resultado', 'FALHOU - ' || sqlstate || ' ' || sqlerrm));
    end if;
  end;
  insert into _ce_rep select (x->>'n')::int, x->>'teste', x->>'resultado' from jsonb_array_elements(res) x;
end $t$;


-- PASSO 3 ---------------------------------------------------------------------
insert into _ce_rep
select 90, 'rollback: controle, people.phones e ob_leads iguais a linha de base',
       case when b.n_ctl = (select count(*) from ob_cold_call_phone_enrich)
             and b.h_people = (select md5(string_agg(id::text || '|' || coalesce(phones, '~'), ',' order by id)) from people)
             and b.h_leads = (select md5(string_agg(id::text || '|' || coalesce(people_id::text, '~') || '|' || coalesce(variables::text, '~'), ',' order by id)) from ob_leads)
            then 'OK - sem residuo' else 'FALHOU - sobrou alteracao' end
  from _ce_base b;

select n, teste, resultado from _ce_rep order by n;
