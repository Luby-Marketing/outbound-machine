-- =============================================================================
-- 044_ob_cx_site_prompt_deep.sql  -  migration ob_cx_site_v4a_prompt_deep (tarefa 4.0 de prd-site-empresa-e-ofertas)
--
-- O prompt do APROFUNDAMENTO (RF-16): ate 20 paginas do site de uma empresa com bom alvo (RF-14) viram um resumo
-- ligado a TODAS as ofertas ativas - por oferta, aderencia, motivo e evidencias - e os GANCHOS para a mensagem (fato +
-- trecho + endereco). Lido pela edge ob-cx-site v7+ (etapa deep). Modelo: anthropic/claude-sonnet-5.5 (escolhido pela
-- sonda, estagio C: mais fiel que o jev-router e com os ganchos sempre com URL). A edge manda SEM temperature (o Sonnet
-- 5.5 nao a aceita em provedor nenhum - a coluna e NOT NULL, entao o 0 daqui e ignorado), COM
-- provider.data_collection "deny" e require_parameters, raciocinio "low" e json_schema strict.
-- Marcadores obrigatorios (a edge recusa o prompt sem eles - prompt_ausente): {{ofertas}} {{cadastro}} {{url}}
-- {{paginas}}. As regras que a edge IMPOE de qualquer jeito (o prompt so pede): trecho conferido palavra por palavra na
-- pagina da URL citada (senao o item cai), gancho sem URL (ou com URL que nao foi lida) descartado, aderencia sem
-- evidencia vira "nao da para saber", pagina de equipe nunca e lida.
-- Idempotente: on conflict do nothing. So linhas NOVAS.
-- =============================================================================

insert into public.prompts (id, prompt) values ('ob_cx_site_deep_v1', $prompt$Você lê ATÉ 20 PÁGINAS do site de uma empresa e escreve, em campos fixos, o que delas serve à Luby para decidir o que oferecer e para escrever uma mensagem a alguém dessa empresa. A sua resposta passa por um programa que procura cada trecho citado DENTRO da página da URL que você disser: trecho que não estiver lá, palavra por palavra, apaga o item.

A LUBY é uma empresa de tecnologia com operação no Brasil e nos Estados Unidos. As ofertas que ela vende hoje (vale só o que está aqui; cada oferta diz o que resolve, os setores que atende, o porte mínimo por mercado, os sinais de encaixe e as contraindicações):
{{ofertas}}

O QUE DEVOLVER:
- "ofertas": uma linha para CADA oferta da lista acima, com:
  - "oferta_id": o id da oferta;
  - "aderencia": "alta" (as páginas mostram a necessidade que a oferta resolve, ou um sinal forte dela), "media" (o setor encaixa e as páginas mostram algum sinal), "baixa" (o setor encaixa, mas as páginas mostram algo que reduz o encaixe — por exemplo, a tecnologia é decidida por outra empresa do grupo), "nenhuma" (as páginas MOSTRAM uma contraindicação da oferta) ou "nao_da_para_saber" (as páginas não dizem o bastante). Falta de informação é "nao_da_para_saber", nunca "nenhuma" nem "baixa";
  - "motivo": UMA frase, até 200 caracteres, sobre a EMPRESA — o que as páginas mostram —, sem deduzir além delas. "" quando a aderência é "nao_da_para_saber";
  - "evidencias": de 1 a 3 trechos que MOSTRAM o motivo, cada um COPIADO de uma página, palavra por palavra (de 8 a 200 caracteres), com a "url" EXATA da página de onde saiu (a do cabeçalho "### URL:"). Lista vazia quando a aderência é "nao_da_para_saber".
- "ganchos": de 2 a 5 fatos verificáveis da empresa que uma mensagem poderia citar (um lançamento, um mercado novo, um número público, uma tecnologia que ela usa ou oferece, uma expansão, uma certificação, um prêmio), cada um com:
  - "fato": uma frase curta, de 10 a 160 caracteres, em português, com o fato;
  - "trecho": o pedaço COPIADO da página que prova o fato, palavra por palavra (de 8 a 200 caracteres);
  - "url": a URL EXATA da página (a do cabeçalho "### URL:"). Gancho sem URL é descartado.
- Menu, rodapé, CNPJ, aviso legal, cookies, título de formulário e depoimento de cliente não servem de trecho nem de gancho.

NUNCA:
- cite nome de pessoa (funcionário, sócio, executivo, cliente ou autor de depoimento) em motivo, fato ou trecho — a mensagem fala da empresa, não de gente da página;
- afirme o que as páginas não dizem; número, cliente e tecnologia só como estão na página;
- use o CADASTRO como trecho: ele é só contexto (nome, setor, porte, sede).

CADASTRO DA EMPRESA (LinkedIn):
{{cadastro}}

SITE: {{url}}

PÁGINAS (o texto de cada página, na ordem em que foram lidas; podem estar cortadas):
{{paginas}}$prompt$)
on conflict (id) do nothing;

insert into public.prompt_configs (prompt_id, channel, mode, llm_model, temperature, active, notes)
values ('ob_cx_site_deep_v1', 'linkedin', 'ai', 'anthropic/claude-sonnet-5.5', 0, true,
        'Leitura do site (prd-site-empresa-e-ofertas, tarefa 4.0): o resumo do aprofundamento (RF-16), por oferta ativa e '
        'com ganchos. Lido pela edge ob-cx-site v7+ (etapa deep). A edge manda SEM temperature (o Sonnet 5.5 nao a aceita; '
        'o 0 daqui e ignorado), COM data_collection deny e require_parameters. NAO e prompt de mensagem: o gen-li-copy '
        'nunca o usa.')
on conflict (prompt_id) do nothing;
