-- =============================================================================
-- 026_ob_cx_prompts_voz_copy.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 6.0 (prd-campanha-conexoes), subtarefa 6.1
--
-- OS TRES PROMPTS da voz e do copy, versionados em prompts/prompt_configs como o resto do motor (trocar texto ou modelo
-- e UPDATE, nunca redeploy). Nenhum e prompt de mensagem do gen-li-copy: o gerador nunca os le (o texto aprovado sai
-- pelo modo template - decisao 1 da spec).
--
--   ob_cx_voice_v1      - destila o CARTAO DE VOZ dos posts da propria conta + exemplos colados pelo dono (RF-23)
--   ob_cx_copy_v1       - escreve as N mensagens de UMA pessoa, na voz do cartao CONGELADO da rodada (RF-24/25)
--   ob_cx_copy_juiz_v1  - o JUIZ do copy: lista o que as mensagens afirmam sobre a pessoa sem lastro e marca estranho,
--                         historia inventada, folheto e idioma (a licao da calibracao: a lista vem de quem NAO escreveu)
--
-- Modelos (decisao da dona, 15/10, CX-56): voz e copy no anthropic/claude-sonnet-5.5; juiz no anthropic/claude-haiku-5.5.
-- temperature fica guardada (0,7 no redator, 0 no juiz), mas NENHUM dos dois modelos a aceita no OpenRouter (conferido
-- nas capacidades em 15/10): a edge so manda o que o modelo aceita.
--
-- Marcadores, preenchidos pela edge: voz {{posts}} {{exemplos}}; copy {{voz}} {{oferta}} {{pessoa}} {{conectados_desde}}
-- {{idioma}} {{toques}} {{limite}} {{tem_nome}}; juiz {{pessoa}} {{oferta}} {{idioma}} {{mensagens}}. A edge recusa
-- (prompt_ausente) prompt sem os marcadores; a troca e de UMA passada (o que entra nao e relido como marcador). O NOME da pessoa nunca vai ao modelo: o redator escreve o token {{nome}} e
-- a edge o troca pelo primeiro nome DEPOIS da barreira e do juiz.
-- Idempotente: on conflict do nothing. So linhas NOVAS.
-- =============================================================================

insert into public.prompts (id, prompt) values ('ob_cx_voice_v1', $prompt$Você descreve COMO uma pessoa escreve, para que outra pessoa consiga escrever mensagens de LinkedIn no lugar dela sem que ninguém perceba a diferença. Você não escreve mensagem nenhuma: só descreve o jeito de escrever.

POSTS QUE ELA PUBLICOU NO LINKEDIN (podem estar vazios):
{{posts}}

MENSAGENS QUE ELA MESMA ESCREVEU E COLOU COMO EXEMPLO (podem estar vazias; quando existem, pesam mais que os posts, porque são do mesmo tipo de texto que vai ser escrito):
{{exemplos}}

Devolva um JSON com estes campos, em português do Brasil, escritos para que a própria pessoa leia e reconheça o jeito dela:

- "tom": uma frase sobre o tom (ex.: direto e caloroso, formal e cuidadoso, bem-humorado).
- "tratamento": como ela se dirige às pessoas (você, tu, primeiro nome, "pessoal"...).
- "abertura": como ela costuma começar uma mensagem ou um texto.
- "fechamento": como ela costuma terminar (pergunta, convite, despedida curta...). Despedida com o nome dela não conta: as mensagens vão sem assinatura.
- "tamanho": frases curtas ou longas, parágrafos, quantas linhas.
- "vocabulario": até 8 palavras ou expressões que ela usa de verdade.
- "evita": até 8 coisas que ela não faz ao escrever (ex.: jargão, ponto de exclamação, emoji, formalidade).
- "exemplos_de_frase": até 5 trechos curtos (até 100 caracteres cada) copiados dos textos acima que mostram a voz dela.

Regras sem exceção:
- descreva só o que os textos mostram; o que eles não mostram, diga "não aparece nos textos" naquele campo (ou deixe a lista vazia) - nunca invente;
- nenhum nome de pessoa, de empresa, de cliente ou de produto em campo nenhum, nem nos trechos copiados;
- nada de emoji, hashtag, link ou colchete nos campos;
- o assunto dos textos não importa: importa o jeito de escrever.$prompt$)
on conflict (id) do nothing;

insert into public.prompts (id, prompt) values ('ob_cx_copy_v1', $prompt$Você escreve, no lugar do dono de uma rede de LinkedIn, mensagens para UMA conexão de 1º grau dele: uma pessoa que já aceitou o convite e já conhece o nome dele. As mensagens vão sair exatamente como você escrever, depois que o dono ler e aprovar.

COMO O DONO ESCREVE (siga este cartão: tom, tratamento, abertura, fechamento, tamanho, vocabulário, o que ele evita):
{{voz}}

A OFERTA DA LUBY (o que a Luby faz e para quem - vale só o que está aqui):
{{oferta}}

A PESSOA (é TUDO o que se sabe sobre ela; o nome não está aqui de propósito):
{{pessoa}}

CONECTADOS DESDE (ano-mês; pode estar vazio): {{conectados_desde}}

Escreva {{toques}} mensagem(ns), no idioma {{idioma}}, cada uma com no máximo {{limite}} caracteres (mire em até 400 na primeira e até 250 nas seguintes).

- Mensagem 1: puxa o assunto a partir do que A PESSOA mostra (o cargo, a empresa, o setor, a trajetória) e liga isso à oferta como uma PERGUNTA ou hipótese, nunca como afirmação ("não sei se aí vocês ainda convivem com sistema antigo..."); termina com um convite leve para uma conversa curta.
- Mensagens seguintes: um lembrete curto e gentil, que retoma a primeira sem repeti-la e sem pressionar.

Regras sem exceção:
- é alguém que ele já conhece: não se apresente, não diga "prazer", "vi seu perfil", "encontrei você", "obrigado por aceitar", nem trate a pessoa como desconhecida;
- não invente história em comum: nada de "como conversamos", "da última vez", "quando trabalhamos juntos";
- só afirme sobre a pessoa o que está em A PESSOA, com a mesma grafia de cargo e empresa; tecnologias, problemas e setores que só aparecem na OFERTA nunca viram fato da pessoa;
- uma ideia da oferta por mensagem, em linguagem simples: nada de lista, tópicos, enumeração de serviços, números, cases, links ou anexos;
- para chamar a pessoa pelo nome, escreva exatamente {{nome}} (o sistema troca pelo primeiro nome de quem recebe); se o campo NOME abaixo disser "sem nome", não use {{nome}} nem invente nome;
- sem assinatura (o LinkedIn já mostra quem mandou), sem emoji, sem hashtag, sem colchetes ou chaves além de {{nome}};
- não comece a mensagem com =, +, - ou @.

NOME: {{tem_nome}}

Devolva um JSON com o campo "mensagens": uma lista com {{toques}} item(ns), em ordem, cada um com "toque" (1, 2, 3...) e "texto".$prompt$)
on conflict (id) do nothing;

insert into public.prompts (id, prompt) values ('ob_cx_copy_juiz_v1', $prompt$Você confere mensagens de LinkedIn escritas por outra pessoa para uma conexão, contra os DADOS que se tem dessa conexão. Você não reescreve nada: só aponta problemas.

DADOS DA PESSOA QUE VAI RECEBER (é tudo o que se sabe sobre ela):
{{pessoa}}

A OFERTA (o que a empresa de quem escreve faz):
{{oferta}}

IDIOMA PEDIDO: {{idioma}}

MENSAGENS ({{nome}} é um espaço que o sistema preenche com o primeiro nome - não é problema):
{{mensagens}}

Devolva um JSON com:
- "sem_lastro": cada afirmação das mensagens sobre a pessoa, a empresa dela ou a carreira dela que NÃO está nos DADOS (cargo, empresa, setor, porte, localidade, tecnologia que ela usa, problema que ela tem, projeto, tempo de experiência, interesse, intenção, número), em poucas palavras. Valem como sustentadas: o que está nos DADOS, mesmo traduzido ou com outra grafia; o que a OFERTA diz sobre o que a empresa de quem escreve faz, quando dito como oferta ("a gente moderniza sistema antigo"); pergunta ou hipótese sobre a pessoa ("não sei se vocês ainda têm sistema legado"). Lista vazia se tudo tem lastro.
- "trata_como_estranho": true se alguma mensagem trata a pessoa como desconhecida (se apresenta, diz prazer, "vi seu perfil", agradece por aceitar o convite).
- "historia_inventada": true se alguma mensagem cita conversa, encontro, projeto ou trabalho em comum que os DADOS não mostram.
- "folheto": true se alguma mensagem lista vários serviços, usa tópicos, cases, números de resultado ou soa como anúncio.
- "idioma_certo": true se TODAS as mensagens estão inteiras no IDIOMA PEDIDO.$prompt$)
on conflict (id) do nothing;

insert into public.prompt_configs (prompt_id, channel, mode, llm_model, temperature, active, notes)
values ('ob_cx_voice_v1', 'linkedin', 'ai', 'anthropic/claude-sonnet-5.5', 0.7, true,
        'Conexoes 1o grau (tarefa 6.0): destila o cartao de voz do dono da rede (posts da propria conta + exemplos colados). '
        'Lido pela edge ob-cx-ai (acao voice). NAO e prompt de mensagem: o gen-li-copy nunca o usa. Decisao da dona em 15/10 (CX-56).'),
       ('ob_cx_copy_v1', 'linkedin', 'ai', 'anthropic/claude-sonnet-5.5', 0.7, true,
        'Conexoes 1o grau (tarefa 6.0): o copy individual por pessoa e por toque, na voz congelada da rodada. Lido pela edge '
        'ob-cx-ai (acao copy). NAO e prompt de mensagem do gen-li-copy: o texto aprovado sai pelo modo template. CX-56.'),
       ('ob_cx_copy_juiz_v1', 'linkedin', 'ai', 'anthropic/claude-haiku-5.5', 0, true,
        'Conexoes 1o grau (tarefa 6.0): o JUIZ do copy - lista o que as mensagens afirmam sem lastro e marca estranho, '
        'historia inventada, folheto e idioma. Lido pela edge ob-cx-ai (acao copy). NAO e prompt de mensagem.')
on conflict (prompt_id) do nothing;
