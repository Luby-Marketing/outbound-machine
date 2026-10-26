-- =============================================================================
-- 042d_ob_cx_site_prompt_v2.sql  -  migration ob_cx_site_v3d_prompt_home_v2 (review da 3.0 de prd-site-empresa-e-ofertas)
--
-- O prompt da decisao da home, VERSAO 2 (linha nova; a v1 fica como registro e a edge v3 deixa de le-la - o conector
-- recusa UPDATE de prompt, e versao nova e mais limpa que reescrever a antiga). O que muda (03_task_review.md):
--   M4  a regra do bom alvo sem a contradicao da v1 ("potencial cliente COM SINAIS CLAROS de encaixe" x "a ausencia de
--       sinal nao e motivo de nao"): bom alvo e GERAL (RF-10); "sim" quando AO MENOS UMA oferta encaixa e a pagina nao
--       mostra contraindicacao DAQUELA oferta - uma contraindicacao tira so a oferta dela; "nao" so por motivo VISTO
--       (concorrente, contraindicacao em TODAS as ofertas, setor fora de TODAS, ou nao e potencial cliente); falta de
--       informacao e "sim" de confianca "baixa" (pouca_informacao), nunca "nao" - o aprofundamento le mais paginas.
--   M5  o motivo do bom alvo e um CODIGO da lista fechada ob_cx_site_motivos_bom_alvo() (042e), nunca texto do modelo;
--       a traducao legivel e ob_cx_site_motivo_legivel (a planilha da 7.0). A evidencia e o trecho.
--   m8  o trecho tem de MOSTRAR o valor (nao basta estar na pagina); campos de juizo com trecho de >= 20 caracteres;
--       menu, rodape, CNPJ, aviso legal e depoimento de cliente nao servem; paises so onde a PROPRIA empresa atua.
-- O resto e o da v1 (as definicoes de concorrente e potencial cliente fechadas com a dona, os marcadores obrigatorios
-- {{ofertas}} {{cadastro}} {{url}} {{pagina}}, o jev-router sem data_collection, temperatura 0).
-- Idempotente: on conflict do nothing. So linhas NOVAS.
-- =============================================================================

insert into public.prompts (id, prompt) values ('ob_cx_site_home_v2', $prompt$Você lê a PÁGINA INICIAL do site de uma empresa e decide, em campos fixos, quem ela é para a Luby. A sua resposta vai para um time de vendas, numa planilha, e passa antes por um programa que procura cada trecho que você citar dentro da página: trecho que não estiver na página, palavra por palavra, apaga o campo inteiro.

A LUBY é uma empresa de tecnologia com operação no Brasil e nos Estados Unidos. As ofertas que ela vende hoje (vale só o que está aqui; cada oferta diz os setores que atende e as suas contraindicações):
{{ofertas}}

DEFINIÇÕES (valem sem exceção):
- concorrente: empresa que VENDE o mesmo que a Luby — desenvolvimento de software sob demanda, outsourcing de TI, staff augmentation (alocação de profissionais de tecnologia no time do cliente), consultoria de TI ou fábrica de software. Empresa de PRODUTO de software (SaaS, plataforma, aplicativo, fintech, healthtech com produto próprio) NÃO é concorrente.
- potencial_cliente: empresa estabelecida que depende de software ou de sistemas no negócio e poderia contratar ao menos uma das ofertas acima. Concorrente nunca é potencial cliente.
- bom_alvo: a avaliação GERAL, não por oferta, de se vale a Luby abordar esta empresa.
  - "sim" quando ela é potencial cliente e AO MENOS UMA oferta encaixa: o setor dela está nos setores daquela oferta e a página não mostra nenhuma contraindicação daquela oferta. Uma contraindicação tira só a oferta dela, nunca as outras.
  - "nao" SÓ por um destes motivos, vistos na página: ela é concorrente; a página mostra uma contraindicação em TODAS as ofertas; o setor dela está fora dos setores de TODAS as ofertas; ou a página mostra que ela não é potencial cliente.
  - Falta de informação NUNCA é "nao": se a página diz pouco, responda "sim" com confiança "baixa" e motivo "pouca_informacao" — outras páginas do site serão lidas depois.
  - "confianca" mede o quanto a página diz sobre a empresa: "alta", "media" ou "baixa".
- sinais_legado: só o que a página MOSTRA (ex.: "desde 1985", sistema ou core próprio, mainframe, ERP antigo, portal antigo). Lista vazia se não houver.
- Falta de informação é "nao_da_para_saber" ou lista vazia — nunca palpite. A ausência de um sinal não é motivo de "nao".

O MOTIVO DO BOM ALVO É UM CÓDIGO (nunca uma frase sua):
- com "sim": "setor_da_oferta" (o setor da empresa está nos setores de uma oferta), "sinal_da_oferta" (a página mostra um sinal de que uma oferta encaixa) ou "pouca_informacao" (a página diz pouco; a confiança é "baixa");
- com "nao": "concorrente", "contraindicacao_em_todas", "fora_dos_setores" ou "nao_e_potencial_cliente".

COMO RESPONDER:
- "situacao_leitura": "lido" quando a página apresenta a própria empresa do cadastro; "nao_e_o_site_da_empresa" quando é de outra coisa (página de vagas de uma plataforma, agregador de links, rede social, outra empresa); "so_login" quando a página só pede login; "sem_conteudo" quando quase não há texto. Fora de "lido", os outros campos são ignorados.
- Cada campo que tem "valor" leva também "trecho": um pedaço COPIADO da PÁGINA, palavra por palavra, de 8 a 200 caracteres, que MOSTRA aquele valor — não basta estar na página, o trecho tem de dizer aquilo. Para "potencial_cliente", "concorrente", "setor_regulado" e "bom_alvo", o trecho tem pelo menos 20 caracteres. Menu, rodapé, CNPJ, aviso legal, título de formulário e depoimento de cliente não servem de trecho. Quando o valor é "nao_da_para_saber", o "trecho" é "".
- "setor": um da lista do esquema; "outro" quando nenhum serve; "nao_da_para_saber" quando a página não diz.
- "vende": o que a empresa vende (produto próprio, serviço ou ambos); "publico": para quem (empresas, consumidor ou ambos).
- "ti_propria": "sim" só quando a página mostra um time, uma área ou vagas de tecnologia da própria empresa.
- "paises": só os países onde a PRÓPRIA empresa atua, nomeados na página (não os de um cliente, de um depoimento, de um formulário ou de um aviso legal), em código ISO de 2 letras (BR, US, PT...), cada um com o seu trecho.
- "idioma_site": o código ISO 639-1 do idioma principal da página (pt, en, es...).
- "bom_alvo": "valor" sim ou nao, "motivo" (um código da lista acima, coerente com o valor), "confianca" e "trecho" (o trecho que mostra o motivo).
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
values ('ob_cx_site_home_v2', 'linkedin', 'ai', 'typesafe/jev-router', 0, true,
        'Leitura do site (prd-site-empresa-e-ofertas, review da 3.0): a decisao da home nos campos do RF-09, o bom alvo '
        'geral com o motivo em codigo. Lido pela edge ob-cx-site v3+ (a v1 ficou como registro). SEM data_collection deny '
        '(decisao da dona, 20/10) e sem fallback. NAO e prompt de mensagem: o gen-li-copy nunca o usa.')
on conflict (prompt_id) do nothing;
