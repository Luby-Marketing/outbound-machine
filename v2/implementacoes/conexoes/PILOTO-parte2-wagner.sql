-- Tarefa 9.4 — prova byte a byte, parte 2: a campanha-teste de UM toque para destinatario interno.
-- Rodado em 2026-10-19 ~13:35 UTC pelo execute_sql (primeiro a mesma montagem terminando em raise exception, que
-- desfez tudo; depois esta). Resultado: campanha b967938c-d3a1-4f29-aba5-bbf135783a4d, lead 174d7951-961c-4529-ae6b-2bd52f044b5f,
-- matricula 69cba09d-a291-4f42-8b06-fb2513f0db04, PAUSADA; ob_copy_fixa_status: passos_template=1, bloqueia=0,
-- tokens=[cxtestewagner_t1], maior_texto=262, msg_char_limit=289.
--
-- Por que fora da rodada: o Wagner (Luby) e conexao de 1o grau da conta, mas a Luby esta no block_company (CX-42), e a
-- triagem/carga da feature o cortam como empresa_bloqueada. O ob_tick nao consulta block_company. Decisao da dona (16/10).
-- O molde e o do ob_cx_build_campaign_exec (030/031/037): as tres linhas por toque, um remetente, lead proprio com
-- people_id nulo, janela do mercado da conta. Texto aprovado pela dona em 19/10; md5 029a0bf69cdc7d77acfb8553c2f21a43.
do $t$
declare
  c_acc  constant text := 'WFlzk3F2QFi2V9_nfDJyLA';
  c_key  constant text := 'cxtestewagner_t1';
  c_txt  constant text := $txt$Oi Wagner, tudo bem? Esta é a mensagem de teste que combinamos: estou validando a nova ferramenta de campanhas com as minhas conexões do LinkedIn, antes de colocá-la no ar.

Se ela chegou inteira, com acentos e sem cortes, o teste deu certo. Obrigada pela ajuda!$txt$;
  v_mc record; v_cid uuid; v_seq uuid; v_lead uuid; v_dry jsonb; v_real jsonb;
begin
  if md5(c_txt) <> '029a0bf69cdc7d77acfb8553c2f21a43' then raise exception 'texto_divergente %', md5(c_txt); end if;
  select * into v_mc from public.li_market_config where market = 'br';
  insert into public.ob_campaigns (name, description, status, timezone, active_days, start_hour, end_hour,
                                   stop_on_reply, stop_on_bounce, invite_note_mode, created_by)
  values ('[TESTE] Conexões – envio interno (Wagner) – Out/26',
          'Tarefa 9.4 (prova byte a byte, parte 2): um toque para destinatario interno, Wagner Lopes (conexao de 1o grau da conta), consentimento registrado no chat por Karime em 19/10/2026. Copy fixa pelo modo template, mesmo mecanismo da 7.0.',
          'paused', v_mc.business_tz, case when v_mc.days_mon_fri then '{1,2,3,4,5}'::int[] else '{0,1,2,3,4,5,6}'::int[] end,
          v_mc.hour_start, least(v_mc.hour_end, 23), true, true, 'none', 'Karime (sim no chat, 19/10/2026)')
  returning id into v_cid;
  insert into public.ob_campaign_senders (campaign_id, linkedin_account_id) values (v_cid, c_acc);
  insert into public.ob_sequences (campaign_id, name, version) values (v_cid, 'Conexoes - copy fixa', 'A') returning id into v_seq;
  insert into public.prompts (id, prompt) values (c_key, 'copy fixa da campanha-teste da 9.4 (conexoes): modo template, o texto esta em ob_leads.variables->' || c_key);
  insert into public.prompt_configs (prompt_id, channel, mode, template_message, msg_char_limit, active, notes)
  values (c_key, 'linkedin', 'template', '{' || c_key || '}', ceil(char_length(c_txt) * 1.1)::int, true, 'conexoes 9.4: campanha-teste, toque 1');
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 1, 'linkedin_message', jsonb_build_object('prompt_id', c_key, 'language', 'pt-BR', 'days', 0));
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_seq, 2, 'end', '{}');
  insert into public.ob_leads (people_id, first_name, last_name, email, linkedin_url, company, title, variables,
                               do_not_contact, unsubscribed, hard_bounced)
  values (null, 'Wagner', 'Lopes', null, 'https://www.linkedin.com/in/wagnerprofile', 'Luby', null,
          jsonb_build_object(c_key, c_txt), false, false, false)
  returning id into v_lead;
  v_dry := public.ob_load_campaign(v_cid, array[v_lead], true);
  if (v_dry->>'enrolled')::int <> 1 or (v_dry->>'errors')::int <> 0 then raise exception 'carga_divergente %', v_dry; end if;
  v_real := public.ob_load_campaign(v_cid, array[v_lead], false);
  if (v_real->>'enrolled')::int <> 1 then raise exception 'carga_divergente %', v_real; end if;
end $t$;

-- Ativar (so com o "sim" da dona):  update ob_campaigns set status = 'active' where id = 'b967938c-d3a1-4f29-aba5-bbf135783a4d';
-- Parada de emergencia:             update ob_campaigns set status = 'paused' where id = 'b967938c-d3a1-4f29-aba5-bbf135783a4d';
