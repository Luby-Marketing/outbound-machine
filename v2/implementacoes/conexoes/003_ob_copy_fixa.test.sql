-- SUITE de ob_copy_fixa_status / ob_copy_fixa_guard.  NAO E MIGRACAO.
--
-- Como rodar: cole o conteudo deste arquivo inteiro em execute_sql (ou no SQL Editor do painel).
-- O bloco cria fixture, afirma, e TERMINA EM `raise exception` de proposito: e assim que o placar
-- aparece E que tudo que foi escrito volta atras (rollback). Nao usa DELETE em lugar nenhum —
-- o execute_sql do MCP recusa qualquer bloco que contenha DELETE, mesmo em tabela temporaria.
--
-- Asserção que falha aborta na hora, com o nome do caso. Placar verde no fim = todos passaram.
-- Os casos 12 e 13 (o gatilho) so rodam se `trg_ob_campaigns_copy_fixa` existir; sem ele, sao
-- contados como PULADOS, nunca como OK.

do $suite$
declare
  v_ver      text := 'copyfixa-suite-v1';
  v_ok       int  := 0;
  v_pulado   int  := 0;
  v_caso     text;
  v_camp     uuid;
  v_seq      uuid;
  v_step_fix uuid;
  v_step_tpl uuid;
  v_lead     uuid;
  v_people   uuid;
  v_st       jsonb;
  v_p        jsonb;
  v_tem_trig boolean;
  v_erro     text;
begin
  -- ---------- fixture base: campanha PAUSADA, sequencia, prompt de copy fixa ----------
  insert into public.ob_campaigns (name, status, timezone, active_days, start_hour, end_hour, created_by)
  values ('[TESTE] copy fixa ' || v_ver, 'paused', 'America/New_York', '{1,2,3,4,5}', 9, 18, 'suite-copyfixa')
  returning id into v_camp;

  insert into public.ob_sequences (campaign_id, name, version, is_active)
  values (v_camp, 'Seq A', 'A', true) returning id into v_seq;

  insert into public.prompts (id, prompt) values
    ('li-t-copyfixa-' || v_ver, 'placeholder: template usa prompt_configs'),
    ('li-t-tplcomum-' || v_ver, 'placeholder: template usa prompt_configs');

  insert into public.prompt_configs (prompt_id, channel, mode, template_message, msg_char_limit, active) values
    ('li-t-copyfixa-' || v_ver, 'linkedin', 'template', '{copy_t1}', 600, true),
    ('li-t-tplcomum-' || v_ver, 'linkedin', 'template', 'Oi {firstName}, sobre a {company}.', 600, true);

  -- ---------- CASO 1: campanha sem passo template ----------
  v_caso := '01 sem passo template';
  v_st := public.ob_copy_fixa_status(v_camp);
  if (v_st->>'passos_template')::int <> 0 or (v_st->>'bloqueia')::int <> 0 then
    raise exception 'FALHOU %: esperava 0 passo e 0 bloqueio, veio % e %',
      v_caso, v_st->>'passos_template', v_st->>'bloqueia';
  end if;
  if v_st->>'resumo' not like 'Nenhum passo%' then
    raise exception 'FALHOU %: resumo inesperado: %', v_caso, v_st->>'resumo';
  end if;
  v_ok := v_ok + 1;

  -- passo de COPY FIXA + passo de template comum
  insert into public.ob_steps (sequence_id, sort_order, type, content, is_active)
  values (v_seq, 0, 'linkedin_message',
          jsonb_build_object('days', 0, 'language', 'en-US', 'prompt_id', 'li-t-copyfixa-' || v_ver), true)
  returning id into v_step_fix;

  insert into public.ob_steps (sequence_id, sort_order, type, content, is_active)
  values (v_seq, 1, 'linkedin_message',
          jsonb_build_object('days', 1, 'language', 'en-US', 'prompt_id', 'li-t-tplcomum-' || v_ver), true)
  returning id into v_step_tpl;

  insert into public.ob_steps (sequence_id, sort_order, type, content, is_active)
  values (v_seq, 2, 'end', '{}'::jsonb, true);

  -- ---------- CASO 2: copy fixa que CABE ----------
  v_caso := '02 copy fixa que cabe';
  insert into public.ob_leads (first_name, last_name, linkedin_url, company, title, variables)
  values ('Ana', 'Teste', 'https://linkedin.com/in/ana-' || v_ver, 'Acme', 'CTO',
          jsonb_build_object('copy_t1', repeat('a', 100)))
  returning id into v_lead;

  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status, next_step_id)
  values (v_lead, v_camp, v_seq, 'active', v_step_fix);

  v_st := public.ob_copy_fixa_status(v_camp);
  if (v_st->>'leads_em_voo')::int <> 1 then
    raise exception 'FALHOU %: leads_em_voo deveria ser 1, veio %', v_caso, v_st->>'leads_em_voo';
  end if;
  if (v_st->>'passos_template')::int <> 2 then
    raise exception 'FALHOU %: esperava 2 passos template, veio %', v_caso, v_st->>'passos_template';
  end if;
  if (v_st->>'bloqueia')::int <> 0 then
    raise exception 'FALHOU %: nao deveria bloquear, veio %', v_caso, v_st->>'bloqueia';
  end if;
  v_p := v_st->'passos'->0;
  if (v_p->>'copy_fixa')::boolean is not true then
    raise exception 'FALHOU %: passo 0 deveria ser reconhecido como copy_fixa', v_caso;
  end if;
  if (v_p->>'maior_texto')::int <> 100 then
    raise exception 'FALHOU %: maior_texto deveria ser 100, veio %', v_caso, v_p->>'maior_texto';
  end if;
  v_ok := v_ok + 1;

  -- ---------- CASO 3: o passo de template COMUM nao e copy fixa ----------
  v_caso := '03 template comum nao e copy fixa';
  v_p := v_st->'passos'->1;
  if (v_p->>'copy_fixa')::boolean is not false then
    raise exception 'FALHOU %: template com texto ao redor nao e copy fixa', v_caso;
  end if;
  if (v_p->'tokens') is null or not (v_p->'tokens' @> '["firstName"]'::jsonb) then
    raise exception 'FALHOU %: tokens deveriam incluir firstName, veio %', v_caso, v_p->>'tokens';
  end if;
  v_ok := v_ok + 1;

  -- ---------- CASO 4: copy fixa ACIMA do limite = cortada e bloqueia ----------
  v_caso := '04 copy fixa acima do limite';
  update public.ob_leads
     set variables = jsonb_build_object('copy_t1', repeat('b', 700))
   where id = v_lead;

  v_st := public.ob_copy_fixa_status(v_camp);
  v_p  := v_st->'passos'->0;
  if (v_p->>'texto_cortado')::int <> 1 then
    raise exception 'FALHOU %: esperava 1 texto cortado, veio %', v_caso, v_p->>'texto_cortado';
  end if;
  if (v_st->>'bloqueia')::int < 1 then
    raise exception 'FALHOU %: texto cortado tem de bloquear, veio %', v_caso, v_st->>'bloqueia';
  end if;
  if jsonb_array_length(v_p->'exemplos'->'texto_cortado') <> 1 then
    raise exception 'FALHOU %: deveria trazer 1 lead de exemplo', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ---------- CASO 5: o DEFAULT de 500 e o risco de verdade ----------
  -- `prompt_configs.msg_char_limit` e NOT NULL com default 500 (conferido no schema em 14/10 —
  -- a primeira versao desta suite tentava gravar null e tomou 23502, o que PROVA o not-null).
  -- Logo o caminho perigoso nao e esquecer de preencher: e preencher por omissao e ganhar 500.
  -- Foi o que quase aconteceu na campanha do Alon, onde 42 textos passavam de 500.
  v_caso := '05 default de 500 corta texto maior';
  insert into public.prompts (id, prompt) values ('li-t-default-' || v_ver, 'placeholder');
  insert into public.prompt_configs (prompt_id, channel, mode, template_message, active)
  values ('li-t-default-' || v_ver, 'linkedin', 'template', '{copy_t1}', true);

  if (select msg_char_limit from public.prompt_configs where prompt_id = 'li-t-default-' || v_ver) <> 500 then
    raise exception 'FALHOU %: config criada sem limite deveria ficar com 500', v_caso;
  end if;

  update public.ob_steps
     set content = content || jsonb_build_object('prompt_id', 'li-t-default-' || v_ver)
   where id = v_step_fix;
  update public.ob_leads set variables = jsonb_build_object('copy_t1', repeat('c', 520)) where id = v_lead;

  v_st := public.ob_copy_fixa_status(v_camp);
  v_p  := v_st->'passos'->0;
  if (v_p->>'msg_char_limit')::int <> 500 then
    raise exception 'FALHOU %: a funcao deveria ler 500, veio %', v_caso, v_p->>'msg_char_limit';
  end if;
  if (v_p->>'texto_cortado')::int <> 1 then
    raise exception 'FALHOU %: 520 caracteres em limite 500 tem de contar como cortado', v_caso;
  end if;
  if (v_st->>'bloqueia')::int < 1 then
    raise exception 'FALHOU %: tem de bloquear', v_caso;
  end if;

  update public.ob_steps
     set content = content || jsonb_build_object('prompt_id', 'li-t-copyfixa-' || v_ver)
   where id = v_step_fix;
  v_ok := v_ok + 1;

  -- ---------- CASO 6: chave AUSENTE = texto vazio e bloqueia ----------
  v_caso := '06 chave de copy ausente';
  update public.ob_leads set variables = jsonb_build_object('outra_chave', 'x') where id = v_lead;

  v_st := public.ob_copy_fixa_status(v_camp);
  v_p  := v_st->'passos'->0;
  if (v_p->>'texto_vazio')::int <> 1 then
    raise exception 'FALHOU %: esperava 1 texto vazio, veio %', v_caso, v_p->>'texto_vazio';
  end if;
  if (v_st->>'bloqueia')::int < 1 then
    raise exception 'FALHOU %: texto vazio tem de bloquear', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ---------- CASO 7: valor NAO-ESCALAR conta como vazio (espelho do filtro do gerador) ----------
  v_caso := '07 valor nao-escalar conta como vazio';
  update public.ob_leads
     set variables = jsonb_build_object('copy_t1', jsonb_build_object('texto', 'oi'))
   where id = v_lead;

  v_st := public.ob_copy_fixa_status(v_camp);
  if ((v_st->'passos'->0)->>'texto_vazio')::int <> 1 then
    raise exception 'FALHOU %: objeto em variables nao e string; tem de render vazio', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ---------- CASO 8: lead com people_id NAO ve variables = mensagem vazia ----------
  v_caso := '08 people_id apaga a chave de variables';
  select id into v_people from public.people limit 1;
  if v_people is null then
    v_pulado := v_pulado + 1;
  else
    update public.ob_leads
       set variables = jsonb_build_object('copy_t1', repeat('d', 120)),
           people_id = v_people
     where id = v_lead;

    v_st := public.ob_copy_fixa_status(v_camp);
    v_p  := v_st->'passos'->0;
    if (v_p->>'texto_vazio')::int <> 1 then
      raise exception 'FALHOU %: lead ligado a people nao enxerga variables, deveria render vazio (veio texto_vazio=%, maior_texto=%)',
        v_caso, v_p->>'texto_vazio', v_p->>'maior_texto';
    end if;
    if (v_st->>'bloqueia')::int < 1 then
      raise exception 'FALHOU %: tem de bloquear', v_caso;
    end if;
    update public.ob_leads set people_id = null where id = v_lead;
    v_ok := v_ok + 1;
  end if;

  -- ---------- CASO 9: variables VENCE a coluna do lead (precedencia do spread) ----------
  v_caso := '09 variables vence a coluna company';
  update public.ob_leads
     set variables = jsonb_build_object('copy_t1', 'ok', 'company', 'DeVariables'),
         company   = 'DaColuna'
   where id = v_lead;

  v_st := public.ob_copy_fixa_status(v_camp);
  -- passo 1 = 'Oi {firstName}, sobre a {company}.' => 'Oi Ana, sobre a DeVariables.' = 28 chars
  v_p := v_st->'passos'->1;
  if (v_p->>'maior_texto')::int <> length('Oi Ana, sobre a DeVariables.') then
    raise exception 'FALHOU %: esperava % caracteres (variables vencendo), veio %',
      v_caso, length('Oi Ana, sobre a DeVariables.'), v_p->>'maior_texto';
  end if;
  v_ok := v_ok + 1;

  -- ---------- CASO 10: token vazio em template COMUM avisa, mas NAO bloqueia ----------
  v_caso := '10 template comum com token vazio nao bloqueia';
  update public.ob_leads
     set variables = jsonb_build_object('copy_t1', 'ok'),
         company   = null
   where id = v_lead;

  v_st := public.ob_copy_fixa_status(v_camp);
  v_p  := v_st->'passos'->1;
  if (v_p->>'token_sem_valor')::int <> 1 then
    raise exception 'FALHOU %: esperava 1 token sem valor no template comum, veio %',
      v_caso, v_p->>'token_sem_valor';
  end if;
  if (v_st->>'bloqueia')::int <> 0 then
    raise exception 'FALHOU %: template comum NAO pode bloquear (era o comportamento anterior do motor), veio %',
      v_caso, v_st->>'bloqueia';
  end if;
  v_ok := v_ok + 1;

  -- ---------- CASO 11: quem nao vai receber nao conta ----------
  v_caso := '11 suprimido e concluido ficam fora';
  update public.ob_leads set variables = jsonb_build_object('copy_t1', repeat('e', 700)) where id = v_lead;

  update public.ob_leads set do_not_contact = true where id = v_lead;
  v_st := public.ob_copy_fixa_status(v_camp);
  if (v_st->>'leads_em_voo')::int <> 0 or (v_st->>'bloqueia')::int <> 0 then
    raise exception 'FALHOU %: lead do_not_contact nao deveria ser conferido (em_voo=%, bloqueia=%)',
      v_caso, v_st->>'leads_em_voo', v_st->>'bloqueia';
  end if;
  update public.ob_leads set do_not_contact = false where id = v_lead;

  update public.ob_enrollments set status = 'completed' where lead_id = v_lead and campaign_id = v_camp;
  v_st := public.ob_copy_fixa_status(v_camp);
  if (v_st->>'leads_em_voo')::int <> 0 or (v_st->>'bloqueia')::int <> 0 then
    raise exception 'FALHOU %: matricula concluida nao deveria ser conferida (em_voo=%, bloqueia=%)',
      v_caso, v_st->>'leads_em_voo', v_st->>'bloqueia';
  end if;
  update public.ob_enrollments set status = 'active' where lead_id = v_lead and campaign_id = v_camp;
  v_ok := v_ok + 1;

  -- ---------- CASOS 12 e 13: o gatilho (so se estiver instalado) ----------
  select exists (
    select 1 from pg_trigger t join pg_class c on c.oid = t.tgrelid
     where not t.tgisinternal and c.relname = 'ob_campaigns'
       and t.tgname = 'trg_ob_campaigns_copy_fixa') into v_tem_trig;

  if not v_tem_trig then
    v_pulado := v_pulado + 2;
  else
    -- 12: ativar com copy cortada tem de ser RECUSADO (lead ainda com 700 chars)
    v_caso := '12 gatilho recusa ativar com copy cortada';
    v_erro := null;
    begin
      update public.ob_campaigns set status = 'active' where id = v_camp;
    exception when others then
      v_erro := sqlstate || ' ' || sqlerrm;
    end;
    if v_erro is null then
      raise exception 'FALHOU %: a ativacao deveria ter sido recusada', v_caso;
    end if;
    if v_erro not like '22023%' then
      raise exception 'FALHOU %: esperava errcode 22023, veio %', v_caso, v_erro;
    end if;
    v_ok := v_ok + 1;

    -- 13: com a copy cabendo, ativar passa; e PAUSAR passa sempre
    v_caso := '13 gatilho libera quando a copy cabe';
    update public.ob_leads set variables = jsonb_build_object('copy_t1', repeat('f', 120)) where id = v_lead;
    update public.ob_campaigns set status = 'active' where id = v_camp;
    update public.ob_campaigns set status = 'paused' where id = v_camp;
    v_ok := v_ok + 1;
  end if;

  -- ---------- placar (sai pela excecao, que tambem desfaz a fixture) ----------
  raise exception 'PLACAR % -> % OK, % PULADO(S). SUITE ENCERRADA COM ROLLBACK.', v_ver, v_ok, v_pulado;
end;
$suite$;
