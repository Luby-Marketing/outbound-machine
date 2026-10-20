-- =============================================================================
-- LGPD-esquecer-pessoa.sql — tarefa 9.0 (prd-campanha-conexoes): o procedimento escrito de "esquecer a pessoa"
-- prometido na divida "LGPD — esquecer a pessoa" do README e no CX-20 ("apagar o lead NAO e esquecer a pessoa").
-- NAO E MIGRACAO e NAO FOI RODADO (20/10/2026): nenhum pedido de esquecimento existe ainda.
-- v2 (20/10, review M2 da 9.0): chave por ob_cx_linkedin_ident (a v1 usava ob_cx_norm_identifier, que nao decodifica
-- %XX e achava 0 das 53 chaves nao-ASCII a partir do link copiado do navegador); /in/ACoA... resolvido pela rede;
-- ob_cx_enrich_requests incluida; ob_cx_ai_calls NAO e apagada (ON DELETE SET NULL, sem dado pessoal, alimenta
-- ob_cx_cost_daily); "nao encontrada" quando nao acha ninguem.
--
-- >>> RODA PELO SQL EDITOR DO PAINEL: o execute_sql do MCP recusa qualquer bloco com o comando de apagar.
-- >>> SIMULA POR PADRAO: com c_aplicar = false, termina em raise exception com as contagens e DESFAZ tudo.
--     Para valer: trocar c_aplicar para true, depois de ler a simulacao e com o pedido registrado.
--
-- Onde o dado da pessoa mora nesta feature (conferido em 20/10 por information_schema + pg_constraint):
--   ob_cx_network         (public_identifier, member_id, nome, headline)  — a lista da rede, por conta
--   ob_cx_profiles        (public_identifier, cargo, empresa, experiencia, formacao, competencias, local) — SEM PRAZO (RF-11)
--   ob_cx_enrich_requests (key = public_identifier, kind 'profile')      — o pedido feito a Apify, por run
--   ob_cx_round_items     (public_identifier, nota, justificativa, copy, copy_md5, lead_id) — por rodada
--     <- ob_cx_review_marks (item_id, ON DELETE CASCADE)   — o carimbo da revisao (md5 antes/depois)
--     <- ob_cx_ai_calls     (item_id, ON DELETE SET NULL)  — custo e motivo das chamadas pagas, SEM dado pessoal: fica
--   ob_cx_companies e da EMPRESA, nao da pessoa: fica.
--
-- Fora do alcance deste arquivo (dizer ao pedido, nao esquecer de fazer):
--   * os leads criados pela feature (ob_leads.people_id nulo) e o que pende deles no motor — ob_enrollments,
--     ob_activities, li_outbox(_steps) (que guarda o lead inteiro em li_outbox_steps.prompt_inputs.lead e, se a pessoa
--     respondeu, o texto da resposta): e com quem mantem o motor. Este arquivo LISTA os lead_id antes de apagar o item
--     (o item aponta para o lead com ON DELETE SET NULL, entao a ordem nao quebra nada, mas o elo se perde).
--   * comentario publicado por um passo de engajamento NAO se apaga por aqui (Unipile sem rota de remocao) — a lista e
--     ob_li_engagement_status(campaign_id) -> comentarios_publicados, ANTES de apagar o lead (CLAUDE.md da raiz).
--   * li_first_connections / li_first_connections_csv (outra frente, 16/10, com raw jsonb): nao e desta feature.
--   * "nao contatar" e outra coisa: ob_cx_nao_contatar grava ob_suppression(linkedin_url), que a triagem e a carga
--     leem. Se o pedido for "esquecer E nao contatar", registrar o nao-contatar PRIMEIRO e manter essa linha (e o minimo
--     para honrar a oposicao — sem ela a pessoa voltaria na proxima leitura da rede, que a lista de novo).
--   * A proxima listagem da rede da conta traz a pessoa de volta a ob_cx_network se ela ainda for conexao: esquecer
--     aqui nao impede a leitura futura — so o nao-contatar impede que ela entre numa campanha.
-- =============================================================================
do $esquecer$
declare
  c_pessoa  constant text    := '<link do perfil, do jeito que aparece no navegador>';   -- o que a pessoa pediu
  c_aplicar constant boolean := false;                                                    -- false = simula e desfaz
  v_chave   text;
  v_itens   uuid[];
  v_leads   uuid[];
  v_n_marks int; v_n_calls int; v_n_itens int; v_n_req int; v_n_perfil int; v_n_rede int;
begin
  -- a mesma chave da triagem, da carga e do nao-contatar (CX-45): decodifica %XX, minusculas, sem /in/ nem barra
  v_chave := public.ob_cx_linkedin_ident(c_pessoa);
  if v_chave is null or v_chave = '' then
    raise exception 'pessoa_invalida: %', c_pessoa;
  end if;
  -- link de membro (/in/ACoA..., o que vem da caixa de mensagens): resolve pelo member_id da rede listada
  if v_chave ~* '^acoa' then
    select n.public_identifier into v_chave
      from public.ob_cx_network n where lower(n.member_id) = lower(v_chave) limit 1;
    if v_chave is null then
      raise exception 'url_de_membro: % nao e conexao de nenhuma conta listada - peca o link do perfil no navegador', c_pessoa;
    end if;
  end if;

  select coalesce(array_agg(id), '{}'), coalesce(array_agg(lead_id) filter (where lead_id is not null), '{}')
    into v_itens, v_leads
    from public.ob_cx_round_items where public_identifier = v_chave;
  select count(*) into v_n_marks from public.ob_cx_review_marks where item_id = any (v_itens);
  select count(*) into v_n_calls from public.ob_cx_ai_calls where item_id = any (v_itens);   -- ficam, com item_id nulo

  delete from public.ob_cx_round_items where id = any (v_itens);                 -- leva ob_cx_review_marks (cascade)
  get diagnostics v_n_itens = row_count;
  delete from public.ob_cx_enrich_requests where kind = 'profile' and key = v_chave;
  get diagnostics v_n_req = row_count;
  delete from public.ob_cx_profiles where public_identifier = v_chave;
  get diagnostics v_n_perfil = row_count;
  delete from public.ob_cx_network where public_identifier = v_chave;            -- todas as contas que a listaram
  get diagnostics v_n_rede = row_count;

  if v_n_itens + v_n_req + v_n_perfil + v_n_rede = 0 then
    raise exception 'pessoa_nao_encontrada: % (chave %) nao esta em nenhuma tabela desta feature - confira o link', c_pessoa, v_chave;
  end if;

  if not c_aplicar then
    raise exception 'SIMULACAO (desfeita) pessoa=% | itens de rodada=% (carimbos=%; chamadas de IA que ficam sem o item=%) | pedidos a Apify=% | perfil=% | rede=% | leads do motor a tratar com quem mantem o motor=%',
      v_chave, v_n_itens, v_n_marks, v_n_calls, v_n_req, v_n_perfil, v_n_rede, v_leads;
  end if;
  raise warning 'ESQUECIDA pessoa=% | itens=% (carimbos=%; chamadas sem item=%) | pedidos=% | perfil=% | rede=% | leads do motor=%',
    v_chave, v_n_itens, v_n_marks, v_n_calls, v_n_req, v_n_perfil, v_n_rede, v_leads;
end $esquecer$;
