-- =============================================================================
-- 027_ob_tick_ramo_engajamento.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 5.0
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- PRD:     RF-18, RF-19, RF-20, RF-44
-- Spec:    techspec.md, "Ordem de construcao" item 5 e "Riscos conhecidos" (patch do ob_tick)
--
-- O ULTIMO PATCH DO ob_tick (a partir de 2026-09-16). Os anteriores sao
-- ../motor/ob_tick_fila_justa_enviaveis.sql (Etapa 1) e
-- ../motor/ob_tick_cold_start_prioridade_envio.sql (Etapa 2), de 2026-09-14.
--
-- >>> O QUE MUDA: SO o ramo `WHEN 'linkedin_visit','linkedin_react_post',
-- >>> 'linkedin_comment_post','linkedin_reply_comment'`, que ate aqui pulava todos com
-- >>> linkedin_step_deferred. O resto do corpo fica BYTE A BYTE igual, e a prova no fim
-- >>> desta migration confere isso: trocar o ramo novo de volta pelo antigo devolve o md5
-- >>> BRUTO do corpo de antes.
--   * Chave li_engagement_steps DESLIGADA (toda campanha em 2026-09-16) ou passo
--     linkedin_reply_comment: exatamente o pulo de antes, sem preludio. Producao identica.
--   * Chave LIGADA: preludio de LinkedIn (copia do ramo de convite, com tres diferencas
--     deliberadas descritas no proprio ramo) e ob_li_engage_step (026), que devolve o
--     contador do tick.
--   * Assinatura, atributos (security definer, search_path=public, volatile, jsonb) e
--     grants inalterados; nenhum parametro de ritmo muda (crons, lotes, burst_per_tick,
--     baldes, cotas de convite e mensagem).
--
-- MOLDE (#84, #111, #132): o arquivo E a migration, com guarda, patch ancora-aborta e
-- prova num bloco so. ABORTA sem mudar nada se:
--   - o md5 normalizado do corpo vivo nao for o de onde o patch foi derivado
--     (9b21dbb9..., lido do banco em 2026-09-16 21:37 UTC) nem o do corpo novo;
--   - os atributos, o dono ou os grants vivos nao forem os esperados (o create or
--     replace regravaria os atributos do arquivo em silencio);
--   - a ancora (o ramo antigo, 4 linhas) nao aparecer exatamente 1 vez;
--   - qualquer prova falhar depois do patch.
-- Reaplicar o arquivo com o patch ja no ar nao troca nada e so reexecuta a prova.
--
-- A ancora tem uma seta (U+2192) no comentario do ramo antigo. Ela entra aqui como
-- chr(8594), para o arquivo seguir ASCII puro.
-- =============================================================================
do $mig$
declare
  c_fn       constant regprocedure := 'public.ob_tick(boolean,integer,boolean,text[])'::regprocedure;
  c_old_raw  constant text := 'a81f149a6e6d94e1969e58230a7916b4';
  c_old_norm constant text := '9b21dbb959c7345cd3f479a88d042046';
  c_new_raw  constant text := 'c2445bab260ced0b2e0de57fb0df615c';
  c_new_norm constant text := 'aab0265b6f5cb74b16c3db090efe0ca5';
  c_args     constant text := 'p_dry_run boolean DEFAULT true, p_batch_size integer DEFAULT 50, p_skip_window boolean DEFAULT false, p_channels text[] DEFAULT NULL::text[]';
  c_acl      constant text := '{postgres=X/postgres,service_role=X/postgres}';

  -- o ramo antigo, exatamente como esta no corpo vivo
  c_anchor constant text := '        -- LinkedIn: visita + engajamento social (react/comment/reply) ' || chr(8594) || $ancora$ fase futura. Skip seguro.
        WHEN 'linkedin_visit','linkedin_react_post','linkedin_comment_post','linkedin_reply_comment' THEN
          IF NOT p_dry_run THEN PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'linkedin_step_deferred'); END IF;
          v_skipped := v_skipped + 1;
$ancora$;

  -- o ramo novo
  c_branch constant text := $ramo$        -- LinkedIn: visitar, curtir e comentar (prd-comentarios-linkedin, tarefa 5.0; 027_ob_tick_ramo_engajamento.sql).
        -- CHAVE DESLIGADA (toda campanha anterior a feature, RF-19) e resposta a comentario (fora do escopo):
        -- EXATAMENTE o pulo de antes, sem preludio nenhum. Nenhuma campanha no ar muda.
        -- CHAVE LIGADA: o preludio de LinkedIn (conta fixa, sender ativo, janela da conta, URL, supressao e
        -- li_outbox; RF-20) e a maquina de estados em ob_li_engage_step. O preludio e COPIA do ramo de
        -- convite/mensagem, de proposito: aquele ramo fica byte a byte igual (md5 fora deste ramo). Diferencas
        -- deliberadas, e so estas:
        --   (a) dry-run sem li_outbox segue classificando (a funcao recebe r_lo nulo): o numero do dry-run e o
        --       que o real faria (#55);
        --   (b) o li_outbox nasce com o idioma da primeira MENSAGEM/InMail da sequencia (quem le
        --       li_outbox.language e a gen-li-copy), e so na falta dela com o do passo ou o do mercado da conta.
        --       Sem isso, uma visita antes de uma mensagem pt-BR numa conta us faria a mensagem sair em ingles;
        --   (c) sem o backstop de li_outbox.attempts e sem o lookup de grau: visita e preparo resolvem o perfil
        --       sozinhos e gravam provider_id e network_distance no li_outbox.
        -- v_li_step_status recebe o CONTADOR devolvido pela funcao (reuso de variavel: declarar outra mudaria o
        -- corpo fora deste ramo).
        WHEN 'linkedin_visit','linkedin_react_post','linkedin_comment_post','linkedin_reply_comment' THEN
          IF r_step.type = 'linkedin_reply_comment' OR NOT COALESCE(r_camp.li_engagement_steps, FALSE) THEN
            IF NOT p_dry_run THEN PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'linkedin_step_deferred'); END IF;
            v_skipped := v_skipped + 1;
          ELSE
            v_li_account := r_enr.assigned_linkedin_account;

            IF v_li_account IS NULL THEN
              IF NOT p_dry_run THEN PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'no_linkedin_account_assigned'); END IF;
              v_skipped := v_skipped + 1; CONTINUE;
            END IF;

            IF NOT EXISTS (SELECT 1 FROM public.li_senders s
                           WHERE s.unipile_account_id=v_li_account AND s.active) THEN
              IF NOT p_dry_run THEN
                UPDATE public.ob_enrollments
                  SET status='paused_sender', error_at=NOW(),
                      error_reason='linkedin_sender_inactive', next_run_at=NULL WHERE id=r_enr.id;
                INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id,payload)
                  VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'linkedin','enrollment_paused_sender_inactive',r_step.id,
                         jsonb_build_object('account',v_li_account));
              END IF;
              v_paused_sender := v_paused_sender + 1; CONTINUE;
            END IF;

            IF NOT p_skip_window AND NOT public.ob_li_in_window(v_li_account) THEN
              IF NOT p_dry_run THEN
                UPDATE public.ob_enrollments SET next_run_at = NOW()+INTERVAL '45 minutes' WHERE id=r_enr.id;
              END IF;
              v_out_of_window := v_out_of_window + 1; CONTINUE;
            END IF;

            v_li_url := NULLIF(TRIM(COALESCE(r_lead.linkedin_url,'')),'');
            IF v_li_url IS NULL THEN
              IF NOT p_dry_run THEN PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'no_linkedin_url'); END IF;
              v_skipped := v_skipped + 1; CONTINUE;
            END IF;
            IF public.ob_is_suppressed(v_li_url,'linkedin_url') THEN
              IF NOT p_dry_run THEN PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'linkedin_suppressed'); END IF;
              v_skipped := v_skipped + 1; CONTINUE;
            END IF;

            r_lo := NULL;
            IF r_enr.active_li_outbox_id IS NOT NULL THEN
              SELECT * INTO r_lo FROM public.li_outbox WHERE id=r_enr.active_li_outbox_id;
            END IF;
            IF r_lo.id IS NULL THEN
              SELECT * INTO r_lo FROM public.li_outbox WHERE ob_enrollment_id=r_enr.id;
            END IF;
            IF r_lo.id IS NULL AND NOT p_dry_run THEN
              SELECT COALESCE(
                       (SELECT NULLIF(TRIM(s2.content->>'language'),'')
                          FROM public.ob_steps s2
                         WHERE s2.sequence_id = r_step.sequence_id AND s2.is_active
                           AND s2.type IN ('linkedin_message','linkedin_inmail')
                           AND NULLIF(TRIM(s2.content->>'language'),'') IS NOT NULL
                         ORDER BY s2.sort_order LIMIT 1),
                       NULLIF(TRIM(r_step.content->>'language'),''),
                       CASE WHEN lower(COALESCE(s.market,''))='br' THEN 'pt-BR' ELSE 'en-US' END)
                INTO v_li_lang FROM public.li_senders s WHERE s.unipile_account_id=v_li_account;
              INSERT INTO public.li_outbox(
                person_id, linkedin_url, unipile_account_id, campaign_id,
                prompt_version, language, status, current_step, ob_enrollment_id, created_at, updated_at)
              VALUES(
                r_lead.people_id, v_li_url, v_li_account, NULL,
                NULLIF(r_step.content->>'prompt_id',''), v_li_lang,
                'li_queued', 1, r_enr.id, NOW(), NOW())
              RETURNING * INTO r_lo;
              UPDATE public.ob_enrollments SET active_li_outbox_id=r_lo.id WHERE id=r_enr.id;
            END IF;

            v_li_step_status := public.ob_li_engage_step(r_enr, r_step, r_lead, r_lo, p_dry_run);
            CASE v_li_step_status
              WHEN 'advanced'    THEN v_advanced    := v_advanced + 1;
              WHEN 'waiting'     THEN v_waiting     := v_waiting + 1;
              WHEN 'dispatched'  THEN v_dispatched  := v_dispatched + 1;
              WHEN 'would_send'  THEN v_would_send  := v_would_send + 1;
              WHEN 'skipped'     THEN v_skipped     := v_skipped + 1;
              WHEN 'skipped_cap' THEN v_skipped_cap := v_skipped_cap + 1;
              ELSE RAISE EXCEPTION 'ob_tick: ob_li_engage_step devolveu um contador desconhecido: %', v_li_step_status;
            END CASE;
          END IF;
$ramo$;

  v_src   text;
  v_def   text;
  v_norm  text;
  v_bad   text;
  v_n     int;
begin
  -- ------------------------------------------------------------------ guarda
  select p.prosrc into v_src from pg_proc p where p.oid = c_fn;
  v_norm := md5(btrim(regexp_replace(regexp_replace(v_src, '--[^\n]*', '', 'g'), '\s+', ' ', 'g')));
  if v_norm not in (c_old_norm, c_new_norm) then
    raise exception '027: corpo vivo do ob_tick divergente (md5 normalizado %), esperado % (antes) ou % (depois) - ABORTADO',
      v_norm, c_old_norm, c_new_norm;
  end if;

  select case
           when not p.prosecdef then 'nao e security definer'
           when p.proconfig is distinct from array['search_path=public'] then
             'search_path ' || coalesce(array_to_string(p.proconfig, ','), '(nulo)')
           when p.provolatile <> 'v' then 'volatilidade ' || p.provolatile::text
           when p.prorettype <> 'jsonb'::regtype then 'retorno ' || p.prorettype::regtype::text
           when pg_get_function_arguments(p.oid) <> c_args then 'argumentos ' || pg_get_function_arguments(p.oid)
           when p.proacl::text is distinct from c_acl then 'grants ' || coalesce(p.proacl::text, '(nulo)')
           when pg_get_userbyid(p.proowner)::text <> 'postgres' then 'dono ' || pg_get_userbyid(p.proowner)::text
         end
    into v_bad from pg_proc p where p.oid = c_fn;
  if v_bad is not null then
    raise exception '027: atributos do ob_tick divergentes (%) - ABORTADO', v_bad;
  end if;

  if to_regprocedure('public.ob_li_engage_step(public.ob_enrollments, public.ob_steps, public.ob_leads, public.li_outbox, boolean)') is null then
    raise exception '027: ob_li_engage_step nao existe - aplique o 026 antes - ABORTADO';
  end if;

  -- ------------------------------------------------------------------ patch
  if v_norm = c_old_norm then
    v_def := pg_get_functiondef(c_fn);
    v_n := (length(v_def) - length(replace(v_def, c_anchor, ''))) / length(c_anchor);
    if v_n <> 1 or (length(v_src) - length(replace(v_src, c_anchor, ''))) / length(c_anchor) <> 1 then
      raise exception '027: ancora (ramo linkedin_step_deferred) nao unica ou ausente (% ocorrencias) - ABORTADO', v_n;
    end if;
    execute replace(v_def, c_anchor, c_branch);   -- o create or replace valida o plpgsql
  else
    raise notice '027: o ramo novo ja esta no ar; so a prova roda de novo';
  end if;

  -- ------------------------------------------------------------------ prova
  select p.prosrc into v_src from pg_proc p where p.oid = c_fn;
  if md5(v_src) <> c_new_raw then
    raise exception '027: prova falhou: md5 bruto do corpo novo % <> %', md5(v_src), c_new_raw;
  end if;
  if md5(btrim(regexp_replace(regexp_replace(v_src, '--[^\n]*', '', 'g'), '\s+', ' ', 'g'))) <> c_new_norm then
    raise exception '027: prova falhou: md5 normalizado do corpo novo diverge';
  end if;
  -- FORA DO RAMO, BYTE A BYTE: o ramo novo trocado de volta pelo antigo devolve o corpo de antes.
  if md5(replace(v_src, c_branch, c_anchor)) <> c_old_raw then
    raise exception '027: prova falhou: o corpo fora do ramo mudou (md5 revertido %)',
      md5(replace(v_src, c_branch, c_anchor));
  end if;
  if position(c_anchor in v_src) <> 0
     or (length(v_src) - length(replace(v_src, c_branch, ''))) / length(c_branch) <> 1 then
    raise exception '027: prova falhou: ramo antigo ainda presente ou ramo novo nao unico';
  end if;

  select case
           when not p.prosecdef then 'nao e security definer'
           when p.proconfig is distinct from array['search_path=public'] then 'search_path'
           when p.provolatile <> 'v' then 'volatilidade'
           when p.prorettype <> 'jsonb'::regtype then 'retorno'
           when pg_get_function_arguments(p.oid) <> c_args then 'argumentos'
           when p.proacl::text is distinct from c_acl then 'grants ' || coalesce(p.proacl::text, '(nulo)')
           when pg_get_userbyid(p.proowner)::text <> 'postgres' then 'dono'
           when has_function_privilege('anon', p.oid, 'execute') then 'anon executa'
           when has_function_privilege('authenticated', p.oid, 'execute') then 'authenticated executa'
         end
    into v_bad from pg_proc p where p.oid = c_fn;
  if v_bad is not null then
    raise exception '027: prova falhou nos atributos depois do patch (%)', v_bad;
  end if;

  -- o corpo novo executa (dry-run, lote 1, so LinkedIn: nao escreve nada)
  perform public.ob_tick(true, 1, false, array['linkedin']);
end
$mig$;
