-- =============================================================================
-- 033_ob_engine_alerts_li_engage_v2_review.sql  |  Tarefa 8.0 — tratamento do review
--   Corrige as condicoes 15 e 18 do detector. As condicoes 1-14, 16 e 17 ficam
--   byte-a-byte iguais POR CONSTRUCAO: a migration recorta as duas faixas do CORPO
--   VIVO e so reescreve os dois ramos com defeito.
--
--   md5 do corpo ANTES (a 032, 18 condicoes): b8a9f22c2f0b68f345e471a0580bfe4f
--   md5 do corpo DEPOIS:                      684c0890f6a635647255adead89ef2ef
--   Faixa 16+17 preservada (md5 do recorte):  651633b9e9d8a32354da1236a49c0d69
--   PROVA REVERSA: cortar 15-18 e devolver o `;` volta a b1671827… (o corpo de 14).
--
-- OS TRES ACHADOS DO REVIEW (`8_task_review.md`):
--
-- C1 (critico) — A condicao 18 abria no instante em que a matricula CHEGAVA ao passo.
--   A ancora era "ultimo evento DA MATRICULA, com piso em launched_at". Numa cadencia
--   normal (convite -> wait 3 dias -> comentar), ao entrar no passo o ultimo evento da
--   matricula e o convite de 3 dias atras, e ainda nao existe linha no ledger porque o
--   `prepare` e assincrono. As duas portas passavam: 🔴 no Discord dizendo "parada ha 72h"
--   e mandando conferir a chave do OpenRouter, para uma matricula que chegou ha segundos.
--   Mexer no limiar NAO resolvia (com um wait de 3 dias a ancora ja nasce velha), e
--   `ob_enrollments` nao guarda quando a matricula entrou no passo.
--   ⇒ A ancora passou a ser o RELOGIO DA CAMPANHA: "ha quanto tempo esta campanha nao
--     grava NADA no ledger". A falha que a condicao persegue e sistemica (IA fora do ar,
--     balde vazio, conta indisponivel) e para a campanha inteira, entao esse relogio e o
--     verdadeiro - e ele existe, diferente da hora de entrada no passo.
--
-- M1 (major) — A recusa (429 / 401/403 / 4xx de type novo) era praticamente invisivel.
--   O mesmo `ob_li_record_engagement` que grava o `li_engage_deferred` chama
--   `ob_li_lock_engagement_day`, que poe `reserved_count = CAP CHEIO` para (conta, acao,
--   hoje) — conferido no corpo vivo da funcao. Logo existe no MAXIMO **1 evento de recusa
--   por (conta, acao) por dia**, 3 por conta. Um 429 as 10h deixava 1 falha, travava a
--   acao o dia inteiro, e as visitas seguintes diluiam a taxa para 14%: o alerta ficava
--   cego JUSTAMENTE para o limite, que e o caso para o qual ele existe (#87, #164).
--   ⇒ Recusa abre na PRIMEIRA ocorrencia, como o 4xx de type novo ja fazia. E defensavel:
--     uma recusa ja custou a cota do dia daquela acao naquela conta.
--
-- M2 (major) — A taxa misturava visita, curtida e comentario numa conta so.
--   Os tetos sao 30/15/8, entao a visita domina o denominador: 12 visitas boas + 3 de 5
--   comentarios falhando davam 3/17 = 17,6% e NAO abriam, com a cota de comentario sendo
--   queimada em texto reprovado.
--   ⇒ A taxa passou a ser por (conta, ACAO), com `bool_or`; a chave segue por conta (#89)
--     e o detail diz qual acao estourou.
--
-- Testes: 033_ob_engine_alerts_li_engage_v2_review.test.sql (SUPERSEDE a suite da 032).
-- =============================================================================

do $patch$
declare
  c_md5_antes  constant text := 'b8a9f22c2f0b68f345e471a0580bfe4f';
  c_md5_depois constant text := '684c0890f6a635647255adead89ef2ef';
  c_md5_meio   constant text := '651633b9e9d8a32354da1236a49c0d69';
  c_a15 constant text := chr(10) || '  -- =========================================================================' || chr(10)
                      || '  -- 15) ENGAJAMENTO DE CAMPANHA - TAXA de falha dos passos novos em 2h - NOTIFICA' || chr(10);
  c_a16 constant text := chr(10) || '  -- =========================================================================' || chr(10)
                      || '  -- 16) ENGAJAMENTO DE CAMPANHA - comentario sem reconciliar ha >1h - NOTIFICA' || chr(10);
  c_a18 constant text := chr(10) || '  -- =========================================================================' || chr(10)
                      || '  -- 18) ENGAJAMENTO DE CAMPANHA - passo de curtir/comentar sem progresso - NOTIFICA' || chr(10);
  v_src text; v_novo text; v_cabeca text; v_meio text;
  v_p15 int; v_p16 int; v_p18 int;
begin
  select p.prosrc into v_src
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'ob_engine_alerts';

  if v_src is null then
    raise exception 'ABORTA: public.ob_engine_alerts() nao existe.' using errcode = '22023';
  end if;
  if md5(v_src) <> c_md5_antes then
    raise exception
      'ABORTA: o corpo vivo nao e o da 032 (md5 % <> %). Refaca o patch a partir do corpo de hoje (#84, #111).',
      md5(v_src), c_md5_antes using errcode = '22023';
  end if;

  v_p15 := strpos(v_src, c_a15);
  v_p16 := strpos(v_src, c_a16);
  v_p18 := strpos(v_src, c_a18);
  if v_p15 = 0 or v_p16 = 0 or v_p18 = 0 or not (v_p15 < v_p16 and v_p16 < v_p18) then
    raise exception 'ABORTA: ancoras dos ramos 15/16/18 nao encontradas na ordem esperada (% / % / %).',
      v_p15, v_p16, v_p18 using errcode = '22023';
  end if;

  -- 1-14 e 16-17 saem do CORPO VIVO, nao sao redigitados
  v_cabeca := left(v_src, v_p15 - 1);
  v_meio   := substr(v_src, v_p16, v_p18 - v_p16);
  if md5(v_meio) <> c_md5_meio then
    raise exception 'ABORTA: a faixa 16+17 do corpo vivo nao e a esperada (md5 % <> %).',
      md5(v_meio), c_md5_meio using errcode = '22023';
  end if;

  v_novo := v_cabeca || $n15$
  -- =========================================================================
  -- 15) ENGAJAMENTO DE CAMPANHA - TAXA de falha dos passos novos em 2h - NOTIFICA
  -- =========================================================================
  -- O par do eng_error (condicao 12), agora para visita/curtida/comentario da CADENCIA.
  -- Fonte: ob_activities append-only, nunca o ledger, que e reescrito na retentativa (#87).
  -- QUEM CONTA COMO FALHA (decisao 4 de tasks.md):
  --   * li_engage_failed SEM payload.noop. O noop e o RF-15 do lado do alerta (#93): falha do
  --     POST (invalid_post, resource_not_found, post fora da data) e a desistencia por conta
  --     indisponivel gravam noop e NAO sao tentativa - nem no numerador nem no denominador.
  --     Falha de validacao do texto (familia 'validacao') vem SEM noop e conta: e bug de quem
  --     enfileirou (#135).
  --   * li_engage_deferred com payload.conta_recusou (429, 401/403, 4xx de type desconhecido).
  --     conta_recusou e false so na classe 'indisponivel' - conta caida ja tem o alerta 4/11,
  --     e abrir os dois seria dois vermelhos para um fato (#93).
  --
  -- ## DUAS CORRECOES DO REVIEW DA 8.0 (achados M1 e M2). ##
  -- (M1) RECUSA ABRE NA PRIMEIRA OCORRENCIA, como o 4xx de type novo ja fazia. O limiar de
  --   5 tentativas era INALCANCAVEL para recusa: o mesmo ob_li_record_engagement que grava o
  --   li_engage_deferred chama ob_li_lock_engagement_day, que poe reserved_count = CAP CHEIO
  --   para (conta, acao, hoje) - logo existe no MAXIMO 1 evento de recusa por (conta, acao)
  --   por dia, 3 por conta. Um 429 as 10h deixava 1 falha, travava o comentario o dia inteiro
  --   e as visitas seguintes diluiam a taxa para 14%: o alerta ficava cego JUSTAMENTE para o
  --   limite, que e o caso para o qual ele existe (#87, #164). E defensavel abrir na 1a: uma
  --   recusa ja custou a cota do dia daquela acao naquela conta.
  -- (M2) A TAXA E POR (CONTA, ACAO), e a chave segue por conta. Os tetos sao 30/15/8, entao a
  --   visita domina o denominador: 12 visitas boas + 3 de 5 comentarios falhando davam 17,6%
  --   e NAO abriam, com a cota de comentario queimada em texto reprovado. Agora cada acao e
  --   medida no seu proprio ritmo (bool_or), e o detail diz qual estourou.
  -- UMA LINHA POR CHAVE (#89): o group by externo e por conta, e li_senders tem unico em
  --   unipile_account_id - nenhum join multiplica.
  union all
  select 'li_engage_error:' || e.conta, 'error', 'Passos de engajamento com falhas',
         coalesce(sn.display_name, '?') || ' (' || e.conta || ') · ' || e.resumo
         || case when e.n_recusa > 0
                 then ' · A CONTA RECUSOU (' || e.n_recusa || 'x): cada recusa esgota a cota do'
                      || ' dia daquela acao nesta conta'
                 else '' end
         || case when e.n_422 > 0
                 then ' · RESPOSTA NOVA DA UNIPILE, abre na 1a ocorrencia (' || e.n_422 || 'x): status '
                      || coalesce(e.status_422, '?') || ' · type ' || coalesce(e.type_422, '(sem type)')
                      || ' · corpo: ' || coalesce(left(e.corpo_422, 120), '(vazio)')
                 else '' end
         || coalesce(' · ex: ' || left(e.exemplo, 120), ''), true
  from (
    select q.conta,
           bool_or(q.estourou)                                as abre,
           string_agg(q.acao || ' ' || q.falhas || '/' || q.tentativas
                      || ' (' || round(100.0 * q.falhas / q.tentativas) || '%)'
                      || case when q.estourou then ' <<' else '' end,
                      ' · ' order by q.acao)                  as resumo,
           sum(q.n_422)::int                                  as n_422,
           sum(q.n_recusa)::int                               as n_recusa,
           max(q.status_422)                                  as status_422,
           max(q.type_422)                                    as type_422,
           max(q.corpo_422)                                   as corpo_422,
           max(q.exemplo)                                     as exemplo
      from (
        select a.payload->>'unipile_account_id' as conta,
               coalesce(a.payload->>'action', '?') as acao,
               count(*) filter (where a.event_type in ('li_engage_failed','li_engage_deferred'))::int as falhas,
               count(*)::int as tentativas,
               count(*) filter (where a.payload->>'classe' = '422_desconhecido')::int as n_422,
               count(*) filter (where a.payload->>'classe' in ('recusou','422_desconhecido'))::int as n_recusa,
               max(a.payload->>'status') filter (where a.payload->>'classe' = '422_desconhecido') as status_422,
               max(a.payload->>'type')   filter (where a.payload->>'classe' = '422_desconhecido') as type_422,
               max(a.payload->>'corpo')  filter (where a.payload->>'classe' = '422_desconhecido') as corpo_422,
               max(coalesce(a.payload->>'reason', a.payload->>'motivo'))
                 filter (where a.event_type in ('li_engage_failed','li_engage_deferred')) as exemplo,
               (count(*) filter (where a.payload->>'classe' in ('recusou','422_desconhecido')) > 0
                or (count(*) >= 5
                    and count(*) filter (where a.event_type in ('li_engage_failed','li_engage_deferred'))::numeric
                        / count(*) >= 0.30)) as estourou
          from ob_activities a
         where a.created_at > now() - interval '2 hours'
           and a.payload->>'unipile_account_id' is not null
           and (a.event_type in ('li_profile_visited','li_post_liked','li_post_commented')
                or (a.event_type = 'li_engage_failed'   and a.payload->>'noop' is null)
                or (a.event_type = 'li_engage_deferred' and a.payload->>'conta_recusou' = 'true'))
         group by 1, 2
      ) q
     group by q.conta
  ) e
  left join li_senders sn on sn.unipile_account_id = e.conta
  where e.abre$n15$ || v_meio || $n18$
  -- =========================================================================
  -- 18) ENGAJAMENTO DE CAMPANHA - passo de curtir/comentar sem progresso - NOTIFICA
  -- =========================================================================
  -- Decisao 10 de tasks.md, opcao (a), escolhida pela Karime em 2026-09-21. O buraco M2 do
  -- review da 5.0 (#150): quando o `prepare` devolve no-op (barreira de IA fora do ar, balde de
  -- leitura vazio, conta indisponivel NA LEITURA), NADA e gravado no ledger. A matricula volta a
  -- preparar a cada 2 a 15 min PARA SEMPRE, e nenhum detector ve o giro: a desistencia de 3 dias
  -- uteis (#146) so alcanca linha que ja existe; o campaign_starved exige fila vencida ha 3h e o
  -- tick REAGENDA antes disso; o campaign_stale nao abre com never_dispatched; e o li_engage_error
  -- nao ve no-op, por desenho. Exemplo: a chave do OpenRouter fica sem credito na piloto e a
  -- campanha para em silencio.
  --
  -- ## CORRECAO DO REVIEW DA 8.0 (achado C1). ##
  -- A primeira versao ancorava em "ultimo evento DA MATRICULA, com piso em launched_at", e isso
  -- abria no instante em que a matricula CHEGAVA ao passo. Numa cadencia normal
  -- (convite -> wait 3 dias -> comentar), ao entrar no passo o ultimo evento da matricula e o
  -- convite de 3 dias atras e ainda nao existe linha (o `prepare` e assincrono): as duas portas
  -- passavam e o alerta abria "PARADA ha 72h", com diagnostico afirmativo e ERRADO, para uma
  -- matricula que chegou ha segundos. Mexer no limiar nao resolvia: com um wait de 3 dias a
  -- ancora ja nasce velha. E `ob_enrollments` nao guarda QUANDO a matricula entrou no passo.
  --
  -- A ANCORA CERTA E O RELOGIO DA CAMPANHA, nao o da matricula: a falha que esta condicao
  -- persegue e SISTEMICA (IA fora do ar, balde vazio, conta indisponivel) e para a campanha
  -- INTEIRA. Entao o que se mede e "ha quanto tempo esta campanha nao grava NADA no ledger" -
  -- um relogio que existe, e verdadeiro, e nao depende de saber a hora de entrada no passo.
  -- Uma matricula que chega ao passo numa campanha saudavel nao abre nada, porque a campanha
  -- acabou de gravar (o proprio `prepare` grava ready, skipped ou discarded).
  --
  -- LIMITE CONHECIDO, e deliberado: `l.ultimo is not null` exige que a campanha JA tenha gravado
  -- ao menos uma linha. Campanha que nasce quebrada (IA fora do ar desde o minuto zero) NAO abre
  -- por aqui - fica com o registro vazio, que e o que o resumo de ativacao e o status da 7.0
  -- mostram na hora de ligar. Errar para menos (#85) num canal vermelho vale mais do que abrir
  -- em toda campanha recem-ativada.
  -- So curtida e comentario: a visita reserva e cria a linha no mesmo tick (#144), sem `prepare`.
  -- UMA LINHA POR CHAVE (#89): agrega por campanha, que e onde o operador age (pausar).
  union all
  select 'li_engage_sem_progresso:' || p.campaign_id, 'error', 'Passo de engajamento sem progresso',
         p.campaign_name || ' · a campanha nao grava NADA no registro ha ' || p.horas || 'h'
         || ' · ' || p.matriculas || ' matricula(s) parada(s) em passo de curtir/comentar, com a'
         || ' janela da conta aberta e nenhuma linha no registro'
         || ' · o preparo esta devolvendo no-op (barreira de IA fora do ar, balde de leitura vazio'
         || ' ou conta indisponivel na leitura): a campanha nao anda e nada fica gravado', true
  from (
    select c.id as campaign_id, c.name as campaign_name, count(*)::int as matriculas,
           floor(extract(epoch from (now() - min(l.ultimo))) / 3600)::int as horas
      from ob_campaigns c
      join lateral (
        select max(greatest(g.created_at, coalesce(g.updated_at, g.created_at))) as ultimo
          from ob_li_engagements g
         where g.campaign_id = c.id
      ) l on l.ultimo is not null and l.ultimo < now() - interval '3 hours'
      join ob_enrollments en on en.campaign_id = c.id
                            and en.status in ('active','waiting')
                            and en.assigned_linkedin_account is not null
      join ob_steps st on st.id = en.current_step_id
                      and st.type in ('linkedin_react_post','linkedin_comment_post')
      left join li_senders s on s.unipile_account_id = en.assigned_linkedin_account
      left join li_market_config mc on mc.market = lower(s.market)
     where c.status = 'active'
       and c.li_engagement_steps
       and coalesce(public.ob_li_in_window(en.assigned_linkedin_account), false)
       and (extract(hour from now() at time zone coalesce(mc.business_tz, 'America/New_York'))
            - coalesce(mc.hour_start, 9))::int >= 2
       and not exists (select 1 from ob_li_engagements g
                        where g.enrollment_id = en.id and g.step_id = en.current_step_id)
     group by c.id, c.name
  ) p$n18$ || ';' || chr(10);

  if md5(v_novo) <> c_md5_depois then
    raise exception 'ABORTA: o corpo novo deu md5 % (esperado %).', md5(v_novo), c_md5_depois
      using errcode = '22023';
  end if;

  execute 'create or replace function public.ob_engine_alerts()'
       || ' returns table(alert_key text, severity text, title text, detail text, notify boolean)'
       || ' language sql security definer set search_path to ''public'' as $f$' || v_novo || '$f$';

  raise notice 'ob_engine_alerts(): 15 e 18 corrigidas. corpo % -> %', c_md5_antes, md5(v_novo);
end
$patch$;

revoke all on function public.ob_engine_alerts() from public, anon, authenticated;
grant execute on function public.ob_engine_alerts() to service_role;
