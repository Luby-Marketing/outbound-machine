-- =============================================================================
-- 024a_ob_cx_prompt_juiz.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 5.0 (prd-campanha-conexoes) - o REVIEW (M1)
--
-- O prompt do JUIZ (ob_cx_score_juiz_v1): a 2a chamada da edge ob-cx-ai v5 recebe a pessoa e a justificativa e LISTA
-- as afirmacoes sem lastro. Lista nao vazia reprova. A licao da calibracao (memoria do projeto): a lista vem de quem
-- NAO escreveu o texto - o redator listando o que usou e o oposto. Mesmo modelo da nota (Haiku 5.5), que nao aceita
-- temperature: a config guarda 0, a edge so manda o que o modelo aceita (capacidades). So linhas NOVAS.
-- =============================================================================

insert into public.prompts (id, prompt) values ('ob_cx_score_juiz_v1', $prompt$Você confere uma justificativa escrita por outra pessoa sobre um profissional, contra os DADOS que se tem dele. Você não dá nota e não reescreve nada: só aponta o que a justificativa afirma sobre a pessoa e os dados NÃO sustentam.

DADOS DA PESSOA (é tudo o que se sabe sobre ela):
{{pessoa}}

JUSTIFICATIVA:
{{justificativa}}

Liste cada afirmação da justificativa sobre a pessoa, a empresa dela ou a carreira dela que NÃO esteja nos DADOS: cargo, empresa, setor, porte, localidade, tecnologia, tempo de experiência, responsabilidade, poder de decisão, projeto, orçamento, interesse ou intenção. Valem como sustentadas:
- o que está nos DADOS, mesmo traduzido ou com outra grafia (United States = Estados Unidos; Software Development = desenvolvimento de software);
- a ausência dita como ausência ("o perfil não mostra sistema legado");
- a avaliação de aderência em si ("nota baixa", "pouca aderência").

Devolva um JSON com o campo "sem_lastro": a lista dessas afirmações, cada uma em poucas palavras. Se tudo tem lastro, a lista é vazia.$prompt$)
on conflict (id) do nothing;

insert into public.prompt_configs (prompt_id, channel, mode, llm_model, temperature, active, notes)
values ('ob_cx_score_juiz_v1', 'linkedin', 'ai', 'anthropic/claude-haiku-5.5', 0, true,
        'Conexoes 1o grau (tarefa 5.0, review M1): o JUIZ da justificativa - lista as afirmacoes sem lastro nos dados da '
        'pessoa. Lido pela edge ob-cx-ai v5. NAO e prompt de mensagem: o gen-li-copy nunca o usa.')
on conflict (prompt_id) do nothing;
