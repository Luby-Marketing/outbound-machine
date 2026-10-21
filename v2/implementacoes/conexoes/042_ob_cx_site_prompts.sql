-- =============================================================================
-- 042_ob_cx_site_prompts.sql  -  migration ob_cx_site_v3a_prompt_home (tarefa 3.0 de prd-site-empresa-e-ofertas, 3.1)
--
-- O PROMPT DA DECISAO DA HOME, versionado em prompts/prompt_configs como o resto do motor: trocar o texto ou o modelo e
-- um UPDATE nessas duas tabelas, nunca um redeploy da edge ob-cx-site. NAO e prompt de mensagem: o gen-li-copy nunca o le.
--
-- Modelo (decisao da dona, 20/10 - techspec decisao 4): typesafe/jev-router, SEM provider.data_collection = "deny" (so
-- esta chamada, que le pagina publica de empresa) e SEM fallback: se o jev falhar, a empresa fica sem decisao
-- (decisao_indisponivel, validade 7 dias) e as pessoas dela seguem com o LinkedIn. A edge registra o modelo de fato usado
-- (o roteador escolhe a cada chamada - na sonda foi google/gemini-3.8-flash). temperature 0: a decisao tem de ser estavel.
--
-- As definicoes de concorrente, potencial cliente e bom alvo sao as FECHADAS COM A DONA (Q25 do PRD; RF-10, RF-13):
--   * concorrente = empresa que VENDE o mesmo que a Luby (desenvolvimento sob demanda, outsourcing, staff augmentation,
--     consultoria de TI, fabrica de software); empresa de PRODUTO de software NAO e concorrente;
--   * potencial cliente = empresa estabelecida que depende de software e poderia contratar ao menos uma das ofertas
--     ATIVAS; concorrente nunca e potencial cliente;
--   * bom alvo e geral, nao por oferta;
--   * falta de informacao e "nao_da_para_saber" ou lista vazia, nunca palpite nem motivo de "nao".
-- As ofertas NAO sao texto fixo (a sonda tinha um LUBY fixo): o marcador {{ofertas}} e preenchido pela edge com o
-- catalogo ATIVO no formato 2 (ob_offers_luby: id, nome, o que resolve, setores, mercados, porte minimo por mercado e
-- contraindicacoes), lido a cada poll - a oferta nova entra na decisao sem mexer no prompt.
--
-- Marcadores obrigatorios (a edge recusa o prompt sem eles - prompt_ausente, configuracao): {{ofertas}} {{cadastro}}
-- {{url}} {{pagina}}. A troca e de UMA passada (o que entra nunca e relido como marcador).
-- O formato da resposta e o json_schema strict da edge (DECISAO_SCHEMA); a edge confere CADA trecho contra a pagina, em
-- todos os niveis, e o campo cuja evidencia nao esta na pagina e descartado - nunca afirmado.
--
-- Idempotente: on conflict do nothing. So linhas NOVAS em prompts/prompt_configs.
-- =============================================================================

insert into public.prompts (id, prompt) values ('ob_cx_site_home_v1', $prompt$Você lê a PÁGINA INICIAL do site de uma empresa e decide, em campos fixos, quem ela é para a Luby. A sua resposta vai para um time de vendas, numa planilha, e passa antes por um programa que procura cada trecho que você citar dentro da página: trecho que não estiver na página, palavra por palavra, apaga o campo inteiro.

A LUBY é uma empresa de tecnologia com operação no Brasil e nos Estados Unidos. As ofertas que ela vende hoje (vale só o que está aqui):
{{ofertas}}

DEFINIÇÕES (valem sem exceção):
- concorrente: empresa que VENDE o mesmo que a Luby — desenvolvimento de software sob demanda, outsourcing de TI, staff augmentation (alocação de profissionais de tecnologia no time do cliente), consultoria de TI ou fábrica de software. Empresa de PRODUTO de software (SaaS, plataforma, aplicativo, fintech, healthtech com produto próprio) NÃO é concorrente.
- potencial_cliente: empresa estabelecida que depende de software ou de sistemas no negócio e poderia contratar ao menos uma das ofertas acima. Concorrente nunca é potencial cliente.
- bom_alvo: potencial cliente com sinais claros de encaixe nas ofertas (setor, porte, operação, tecnologia). É uma avaliação geral, não por oferta. Uma contraindicação das ofertas só pesa quando a página a MOSTRA.
- sinais_legado: só o que a página MOSTRA (ex.: "desde 1985", sistema ou core próprio, mainframe, ERP antigo, portal antigo). Lista vazia se não houver.
- Falta de informação é "nao_da_para_saber" ou lista vazia — nunca palpite. A ausência de um sinal não é motivo de "nao".

COMO RESPONDER:
- "situacao_leitura": "lido" quando a página apresenta a própria empresa do cadastro; "nao_e_o_site_da_empresa" quando é de outra coisa (página de vagas de uma plataforma, agregador de links, rede social, outra empresa); "so_login" quando a página só pede login; "sem_conteudo" quando quase não há texto. Fora de "lido", os outros campos são ignorados.
- Cada campo que tem "valor" leva também "trecho": um pedaço COPIADO da PÁGINA, palavra por palavra, de 8 a 200 caracteres, que mostra aquele valor. Quando o valor é "nao_da_para_saber", o "trecho" é "".
- "setor": um da lista do esquema; "outro" quando nenhum serve; "nao_da_para_saber" quando a página não diz.
- "vende": o que a empresa vende (produto próprio, serviço ou ambos); "publico": para quem (empresas, consumidor ou ambos).
- "ti_propria": "sim" só quando a página mostra um time, uma área ou vagas de tecnologia da própria empresa.
- "paises": só os países que a página NOMEIA, em código ISO de 2 letras (BR, US, PT...), cada um com o seu trecho.
- "idioma_site": o código ISO 639-1 do idioma principal da página (pt, en, es...).
- "bom_alvo": "valor" sim ou nao; "motivo" é UMA frase em português, de até 200 caracteres, só com o que a página diz (não deduza dor, intenção, projeto nem orçamento); "confianca" é "baixa" quando a página diz pouco.
- O CADASTRO é só contexto (nome, porte, sede): nenhum trecho sai dele.

CADASTRO DA EMPRESA (LinkedIn):
{{cadastro}}

ENDEREÇO LIDO: {{url}}

PÁGINA (o texto da página inicial; pode estar cortado):
<<<
{{pagina}}
>>>$prompt$)
on conflict (id) do nothing;

insert into public.prompt_configs (prompt_id, channel, mode, llm_model, temperature, active, notes)
values ('ob_cx_site_home_v1', 'linkedin', 'ai', 'typesafe/jev-router', 0, true,
        'Leitura do site (prd-site-empresa-e-ofertas, tarefa 3.0): a decisao da home nos campos do RF-09. Lido pela edge '
        'ob-cx-site (acao poll, etapa home). SEM data_collection deny (decisao da dona, 20/10, so esta chamada) e sem '
        'fallback. NAO e prompt de mensagem: o gen-li-copy nunca o usa.')
on conflict (prompt_id) do nothing;
