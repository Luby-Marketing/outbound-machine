-- =============================================================================
-- 017_ob_cx_prompts_score.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 5.0 (prd-campanha-conexoes), subtarefa 5.2
--
-- O PROMPT DA PONTUACAO, versionado em prompts/prompt_configs como o resto do motor: trocar o
-- texto ou o modelo e um UPDATE nessas duas tabelas, nunca um redeploy da edge ob-cx-ai.
--
-- Decisoes da 5.1 (Karime Kumagai, 15/10/2026 - contrato CX-49 no README):
--   * modelo anthropic/claude-haiku-5.5 (US$ 0,10 / 0,50 por milhao de tokens no OpenRouter em
--     15/10): geracao atual, saida estruturada, ~US$ 0,25 para a rede de 811. O default da coluna
--     (google/gemini-2.0-flash-001) foi RETIRADO do OpenRouter (404 - ver ob-li-engage).
--   * temperatura 0: a nota tem de ser reproduzivel para a mesma pessoa e a mesma oferta.
--   * sem teto proprio para a IA: o custo entra em spent_usd e em ob_cx_cost_daily (CX-41).
--
-- O prompt tem dois marcadores, preenchidos pela edge: {{oferta}} (o offer_snapshot da RODADA,
-- nunca o catalogo) e {{pessoa}} (o que o enriquecimento guardou - sem nome, sem e-mail, sem post).
-- A barreira deterministica da edge e quem garante o que o prompt pede; o prompt so reduz o
-- retrabalho. A licao da calibracao (memoria do projeto): pedir que o modelo LISTE o que usou
-- (evidencias) e conferir isso por regra funciona melhor que proibir de forma generica.
--
-- Idempotente: on conflict do nothing. Mudar o prompt depois = UPDATE (o updated_at do gatilho
-- li_prompts_set_updated_at registra quando).
-- =============================================================================

insert into public.prompts (id, prompt) values ('ob_cx_score_v1', $prompt$Você avalia se uma conexão de LinkedIn de um profissional da Luby tem aderência a UMA oferta de serviço da Luby. Quem vai ler a sua resposta é o dono da rede, que não é técnico, numa planilha.

OFERTA (vale só o que está aqui):
{{oferta}}

PESSOA (é TUDO o que se sabe sobre ela: o que a leitura do perfil e da página da empresa mostrou):
{{pessoa}}

Devolva um JSON com três campos.

1. "nota": inteiro de 0 a 100.
   - 80 a 100: sinais claros de aderência e nenhuma contraindicação.
   - 50 a 79: aderência plausível, mas falta algum sinal.
   - 0 a 49: pouco ou nenhum sinal, ou alguma contraindicação presente.
   Pese: o cargo dá poder de decisão ou influência sobre o que a oferta resolve (veja "para_quem"); o porte e a indústria da empresa tornam o problema provável; o histórico mostra contato com o problema. Uma contraindicação presente derruba a nota. Falta de dado é nota baixa, nunca lacuna preenchida.

2. "justificativa": UMA frase em português do Brasil, de no máximo 220 caracteres, terminada em ponto final, que um leigo entenda, dizendo por que a nota é essa. Regras sem exceção:
   - só afirme o que está em PESSOA; não deduza tecnologia, projeto, dor, orçamento, interesse ou intenção que não esteja escrito lá;
   - escreva cargo, empresa, indústria, porte e competências exatamente como aparecem em PESSOA, com a mesma grafia, sem traduzir nem abreviar;
   - não cite o nome da pessoa nem de nenhuma empresa que não esteja em PESSOA;
   - não use ponto e vírgula, aspas, listas, emoji nem quebra de linha;
   - se faltar dado para julgar, diga o que falta.

3. "evidencias": os trechos de PESSOA em que a justificativa se apoia (pelo menos um). Cada item tem "campo" (cargo, empresa, industria, porte, localidade, experiencia, formacao, competencia ou headline) e "valor", copiado exatamente como está em PESSOA.$prompt$)
on conflict (id) do nothing;

insert into public.prompt_configs (prompt_id, channel, mode, llm_model, temperature, active, notes)
values ('ob_cx_score_v1', 'linkedin', 'ai', 'anthropic/claude-haiku-5.5', 0, true,
        'Conexoes 1o grau (tarefa 5.0): nota + justificativa por pessoa contra o offer_snapshot da rodada. '
        'Lido pela edge ob-cx-ai (acao score). NAO e prompt de mensagem: o gen-li-copy nunca o usa. '
        'Decisao da dona em 15/10 (CX-49).')
on conflict (prompt_id) do nothing;
