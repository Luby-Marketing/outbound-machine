-- =============================================================================
-- alertas_14c_resumo_diario_PROPOSTA.sql  |  tarefa 13.0, 13.6 — K13.5 ("falha passageira não abre aviso; entra no resumo
-- diário com a contagem"). ⚠️ NÃO APLICADA: precisa de um "sim" da Karime, porque muda ob_alert_digest, função viva que
-- não é o detector nem o motivo (regra da etapa B1), e porque sozinha ela NÃO aparece no Discord (ver "EDGE" abaixo).
--
-- O QUE O RESUMO USA HOJE: cron 80 (ob_alert_digest, '5 12 * * 1-5') → edge ob-engine-alert {mode:'digest'} →
--   rpc ob_alert_digest(3) (md5 d4773d05d7f3ffcc0d825d4a0d4c3247), que devolve linhas tipo 'alerta' (abertos há mais de
--   3 dias) e tipo 'fonte' (idade da última rodada boa de cada fonte). A edge (motor/edge-functions/ob-engine-alert,
--   função resumo/montarResumo) só lê esses dois tipos e SÓ POSTA se houver alerta velho ou fonte atrasada.
--
-- O QUE ESTA MIGRAÇÃO MUDA: acrescenta ao fim de ob_alert_digest um terceiro bloco, tipo 'contagem', com as falhas de
--   natureza 'transitorio' de ob_ia_chamadas desde o RESUMO ANTERIOR, por código (só quando houver alguma). Review da
--   B1 (MI5): o cron 80 é '5 12 * * 1-5'; "24 h" perderia sábado e domingo na segunda. "Desde o resumo anterior" = o
--   início da última rodada bem-sucedida do cron ob_alert_digest (cron.job_run_details) com mais de 1 h; sem ela, 24 h;
--   no máximo 7 dias. Na segunda, cobre de sexta 12:05 em diante.
--     alert_key 'openrouter_transitorio' · severity 'info' · title 'Falhas passageiras do OpenRouter desde o resumo anterior'
--     detail "12 chamada(s) desde 19/12 às 12:05 UTC: limite_de_requisicoes 8, provedor_fora 4. Elas se resolvem
--             sozinhas (o passo tenta de novo); só pedem atenção se virarem aviso." · aberto_ha nulo · source 'engine' ·
--             tipo 'contagem' · idade_texto '12'
--   Patch âncora-aborta sobre o corpo vivo (md5 de antes e de depois conferidos); as linhas 'alerta' e 'fonte' não mudam.
--   Custo: índice ob_ia_chamadas_natureza_ts_idx, < 5 ms.
--
-- EDGE (também pendente, não feita): a edge v19 ignora o tipo 'contagem' (filtra só 'alerta' e 'fonte'), então aplicar só
--   esta migração não muda nada no Discord — é seguro, mas inútil sozinho. Para a contagem aparecer, a edge precisa:
--   (1) separar as linhas tipo 'contagem' e acrescentá-las ao corpo do embed (ex.: "ℹ️ Falhas passageiras do OpenRouter
--   nas últimas 24 h: 12 chamada(s) …"); (2) decidir se um dia SEM alerta velho e SEM fonte atrasada mas COM contagem posta
--   o resumo (hoje não postaria). Recomendação: postar só quando já houver resumo (não criar mensagem diária só para isso),
--   coerente com "não avisar falha passageira". Publicar a edge = espelho por bytes, como nas outras tarefas.
-- ROLLBACK: o mesmo bloco com c_bloco trocado por '' e os md5 invertidos.
-- =============================================================================
do $digest$
declare
  c_sig       constant regprocedure := 'public.ob_alert_digest(integer)'::regprocedure;
  c_md5_antes constant text := 'd4773d05d7f3ffcc0d825d4a0d4c3247';
  c_ancora    constant text := $an$
   order by f.ordem;
end;
$an$;
  c_bloco     constant text := $bl$

  -- tarefa 13.0 (K13.5, alertas_14c): falhas passageiras do OpenRouter desde o resumo anterior - só a contagem, nunca alerta
  return query
  with desde as (
    select greatest(now() - interval '7 days',
                    coalesce((select max(d.start_time)
                                from cron.job_run_details d
                                join cron.job j on j.jobid = d.jobid
                               where j.jobname = 'ob_alert_digest'
                                 and d.status = 'succeeded'
                                 and d.start_time < now() - interval '1 hour'),
                             now() - interval '24 hours')) as ts
  )
  select 'openrouter_transitorio'::text, 'info'::text, 'Falhas passageiras do OpenRouter desde o resumo anterior'::text,
         sum(c.n)::int || ' chamada(s) desde ' || to_char(min(c.desde) at time zone 'UTC', 'DD/MM "às" HH24:MI') || ' UTC: '
           || string_agg(c.codigo || ' ' || c.n, ', ' order by c.n desc, c.codigo)
           || '. Elas se resolvem sozinhas (o passo tenta de novo); só pedem atenção se virarem aviso.',
         null::interval, 'engine'::text, 'contagem'::text, sum(c.n)::int::text
    from (select ch.codigo, count(*)::int as n, min(dd.ts) as desde
            from ob_ia_chamadas ch, desde dd
           where ch.natureza = 'transitorio'
             and ch.ts > dd.ts
           group by ch.codigo) c
  having count(*) > 0;$bl$;
  v_src  text;
  v_novo text;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = c_sig;
  if md5(v_src) is distinct from c_md5_antes then
    raise exception 'ob_alert_digest mudou (md5 % <> %): abortado', md5(v_src), c_md5_antes;
  end if;
  if (length(v_src) - length(replace(v_src, c_ancora, ''))) / length(c_ancora) <> 1 then
    raise exception 'ob_alert_digest: âncora não aparece 1 vez: abortado';
  end if;
  v_novo := replace(v_src, c_ancora, E'\n   order by f.ordem;' || c_bloco || E'\nend;\n');
  if md5(replace(v_novo, c_bloco, '')) <> c_md5_antes then
    raise exception 'ob_alert_digest: prova reversa falhou: abortado';
  end if;
  execute replace(pg_get_functiondef(c_sig), v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = c_sig) <> md5(v_novo) then
    raise exception 'ob_alert_digest: corpo gravado diferente do novo';
  end if;
  raise warning 'alertas_14c resumo: ob_alert_digest % -> %', c_md5_antes, md5(v_novo);
end;
$digest$;
