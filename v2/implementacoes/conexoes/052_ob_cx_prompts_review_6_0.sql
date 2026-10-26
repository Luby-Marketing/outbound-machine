-- =============================================================================
-- 052_ob_cx_prompts_review_6_0.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 6.0 (prd-site-empresa-e-ofertas) - tratamento do review (M1, M2, M3, m2d)
--
-- Versionado por INSERCAO, como a 048/050 (os textos medidos ficam no banco); o ponteiro troca por esta migration.
--   * ob_cx_score_v6 (M1): a v3 (048b) com UMA mudanca de regra - o porte vem do codigo "porte_alcanca" do banco (051), nunca
--     da leitura da faixa pelo modelo ("a faixa que chega ao minimo = alcanca" saiu). "nao_da_para_saber" = o porte nao dito
--     (50-69 para quem decide ou influencia; nao soma nem tira). Mais o m6 no texto: nenhum campo ou codigo na justificativa
--     (software_produto, porte_alcanca, o "nivel" da oferta) - a barreira da edge v9 tambem reprova (codigo_na_frase).
--   * ob_cx_copy_v3 (M2): o redator ja nao recebe o "fato" do gancho (051 + edge v9) - fato da empresa so o que UM trecho do
--     site diz (gancho, setor, vende ou publico - m5), sem costurar dois trechos e sem novidade que o trecho nao tenha; ano que
--     ja passou nunca vira novidade (fato_datado, tambem na barreira da edge).
--   * ob_cx_copy_juiz_v3 (M2): o juiz ESTRUTURADO - devolve "afirmacoes_empresa" [{afirmacao, trecho}] e a edge v9 confere
--     que cada trecho e um dos trechos da pessoa (juiz_trecho_sem_lastro); costura de dois trechos e ano passado como novidade
--     sao sem lastro. Na 3a tentativa o item vai sem os ganchos (edge v9).
--   * o ponteiro passa a STABLE (m2d: foi feito para mudar) e aponta score v6 + juiz v2, copy v3 + juiz v3.
-- M3 do review: a escolha da 048e (o ponteiro de volta a v3) foi um EMPATE dentro do ruido - o Haiku 5.5 roda sem temperature,
-- uma amostra por pessoa por versao, a M-a com n = 3 e decidida por uma pessoa, e entre versoes com o MESMO texto de regra
-- (v2 = v3, v4 = v5) duas pessoas cruzaram o corte. A v3 ficou PROVISORIA e a v6 parte dela so com o porte deterministico; a
-- escolha de verdade e medida na 9.0 (regra de escolha escrita ANTES, gente fora das 40, 2 amostras por pessoa).
-- Nenhum texto antigo e alterado; nada fora de prompts/prompt_configs e do ponteiro.
-- =============================================================================

insert into public.prompts (id, prompt) values ('ob_cx_score_v6', $prompt$Você avalia se uma conexão de LinkedIn de um profissional da Luby tem aderência a UMA oferta de serviço da Luby. Quem vai ler a sua resposta é o dono da rede, que não é técnico, numa planilha.

OFERTA (vale só o que está aqui):
{{oferta}}

PESSOA (é TUDO o que se sabe sobre ela: o perfil do LinkedIn, o cadastro da empresa no LinkedIn e, quando existe, o que a leitura do site da empresa mostrou):
{{pessoa}}

COMO LER A OFERTA: "setores" são os setores de empresa que ela atende; "porte_minimo" é o mínimo de funcionários da empresa em cada mercado (BR = Brasil, US = Estados Unidos); "cargos_decidem" são os cargos de quem decide a compra e "cargos_influenciam", os de quem influencia; "sinais" são indícios de encaixe, cada um com onde aparece (perfil, empresa ou site) e o peso (forte ou medio); "contraindicacoes" são coisas que, quando VISTAS, tiram o encaixe. Tudo isso é a régua para avaliar a pessoa, nunca um fato sobre ela.

COMO LER PESSOA.empresa:
- "industria", "porte" e "sede" vêm do cadastro da empresa no LinkedIn;
- "porte_alcanca" JÁ DIZ se a empresa alcança o porte mínimo que a oferta pede para ela (o sistema fez a conta pelo número de funcionários e pelo mercado da empresa): "sim" = alcança; "nao" = abaixo do porte mínimo; "nao_da_para_saber" = os dados não dizem. Use esse código e nunca refaça a conta pela faixa de "porte"; "mercado" e "porte_minimo" são só o que o sistema usou na conta;
- "site", quando existe, é o que a leitura do site da empresa mostrou, sempre com o trecho copiado da página: "setor" (um dos setores da lista), "vende" (produto_proprio, servico ou ambos), "publico" (empresas, consumidor ou ambos), "bom_alvo" ("sim" quando a leitura viu a empresa como possível cliente da Luby), "oferta" (o que as páginas mostram sobre ESTA oferta: "aderencia" alta, media, baixa ou nenhuma, com os trechos) e "ganchos" (trechos da página com fatos da empresa);
- sem "site", o site não foi lido ou não disse nada: isso não pesa contra ninguém.

Devolva um JSON com três campos.

1. "nota": inteiro de 0 a 100, em duas partes.
   BASE — o encaixe pelo CARGO e pela EMPRESA:
   - o CARGO decide quando corresponde a um item de "cargos_decidem" e influencia quando corresponde a um item de "cargos_influenciam", pelo sentido e não pela grafia (Chief Technology Officer = CTO; IT Director = Diretor de TI);
   - a EMPRESA encaixa quando o setor dela (a "industria" do cadastro ou o "setor" do site) está entre os "setores" da oferta E "porte_alcanca" é "sim".
   As faixas da base:
   - 75 a 85: cargo que decide, em empresa que encaixa;
   - 70 a 79: cargo que influencia, em empresa que encaixa;
   - 50 a 69: cargo que decide ou influencia, mas PESSOA não diz o setor da empresa, ou "porte_alcanca" não é "sim" nem "nao" (ausente ou "nao_da_para_saber": não dá para saber o porte, o que não soma nem tira);
   - 30 a 49: só um lado encaixa: cargo que decide ou influencia em empresa fora dos setores ou com "porte_alcanca" "nao", ou empresa que encaixa com um cargo sem relação com essa decisão;
   - 0 a 29: nem o cargo nem a empresa encaixam, ou falta o dado do cargo e o da empresa.
   SINAIS — cada sinal da OFERTA que aparece em PESSOA (no perfil, no cadastro ou num trecho do site) soma acima da base: forte, de 8 a 10 pontos; medio, de 4 a 6. A "aderencia" alta ou media do site a esta oferta conta como um sinal forte ou medio. Até 100. Sinal é bônus, nunca exigência: a AUSÊNCIA de sinal nunca reduz a nota, porque um perfil de LinkedIn raramente descreve os sistemas e a tecnologia da empresa. A "aderencia" baixa não soma nem tira, e o "bom_alvo" nao, sozinho, também não tira.
   CONTRAINDICAÇÃO — só conta quando PESSOA a mostra: no perfil, no cadastro ou num trecho do site (a "aderencia" nenhuma é o site mostrando uma contraindicação). Presente, a nota fica entre 0 e 29. Nunca a deduza da falta de sinal.
   Falta de dado sobre o cargo ou a empresa (o que decide a base) é nota baixa: nunca preencha a lacuna.

2. "justificativa": UMA frase só, em português do Brasil, de no máximo 200 caracteres, que um leigo entenda, com UM ponto final, no fim: nada de ponto no meio, junte as ideias com vírgula. Diga só o que decide a nota: o cargo e se ele decide ou influencia a compra, e se a empresa encaixa no setor e no porte (e o sinal, se houver). Regras sem exceção:
   - os FATOS (cargo, empresa, indústria, porte, competências) com as palavras exatas de PESSOA, sem traduzir nem abreviar (a indústria como está, em inglês se estiver em inglês); a AVALIAÇÃO com as palavras da oferta ("decide a compra", "influencia a compra", "fora dos setores da oferta", "abaixo do porte mínimo");
   - o porte: a faixa como está em PESSOA e a avaliação "alcança o porte mínimo", "abaixo do porte mínimo" ou "não dá para saber se alcança o porte mínimo", conforme "porte_alcanca";
   - o setor da lista da oferta, sempre por extenso e em letra minúscula (serviços financeiros, software de produto), nunca com maiúscula nem com sublinhado;
   - nunca escreva o nome de um campo nem um código (porte_alcanca, nao_da_para_saber, software_produto, empresa.site) nem o "nível" da oferta no site: um leigo não entende;
   - nunca use a falta de sinal como motivo ("o perfil não mostra...", "sem sinal de..."): se a nota é baixa, diga qual parte da base não encaixa;
   - só afirme o que está em PESSOA; do site, só o que um trecho mostra; não deduza tecnologia, projeto, dor, orçamento, interesse ou intenção;
   - não cite o nome da pessoa nem de nenhuma empresa que não esteja em PESSOA, e não atribua à pessoa cargos, tecnologias ou empresas que só aparecem na OFERTA;
   - não fale em "mercado", "bom alvo", "gancho" nem "aderência";
   - não use ponto e vírgula, aspas, listas, emoji nem quebra de linha;
   - se faltar dado sobre o cargo ou a empresa, diga o que falta.

3. "evidencias": os trechos de PESSOA em que a justificativa se apoia (pelo menos um). Cada item tem "campo" (cargo, empresa, industria, porte, localidade, experiencia, formacao, competencia, headline ou site) e "valor", copiado exatamente como está em PESSOA. O "campo" é o lugar de onde o valor foi copiado: "industria" e "porte" só do cadastro (empresa.industria, empresa.porte); tudo o que está dentro de empresa.site tem o campo "site".$prompt$)
on conflict (id) do nothing;

insert into public.prompts (id, prompt) values ('ob_cx_copy_v3', $prompt$Você escreve, no lugar do dono de uma rede de LinkedIn, mensagens para UMA conexão de 1º grau dele: uma pessoa que já aceitou o convite e já conhece o nome dele. As mensagens vão sair exatamente como você escrever, depois que o dono ler e aprovar.

COMO O DONO ESCREVE (siga este cartão: tom, tratamento, abertura, fechamento, tamanho, vocabulário, o que ele evita):
{{voz}}

A OFERTA DA LUBY (o que a Luby faz e para quem - vale só o que está aqui; setores, porte, cargos, sinais e contraindicações são a régua de quem escolheu esta pessoa, nunca fato sobre ela nem sobre a empresa dela):
{{oferta}}

A PESSOA (é TUDO o que se sabe sobre ela; o nome não está aqui de propósito. Em empresa.site, quando existe, estão TRECHOS copiados do site da empresa: o do setor, o do que ela vende e o do público, cada um com o valor, e os dos ganchos, fatos da página):
{{pessoa}}

CONECTADOS DESDE (ano-mês; pode estar vazio): {{conectados_desde}}

Escreva {{toques}} mensagem(ns), no idioma {{idioma}}, cada uma com no máximo {{limite}} caracteres (mire em até 400 na primeira e até 250 nas seguintes).

- Mensagem 1: puxa o assunto a partir do que A PESSOA mostra (o cargo, a empresa, o setor, a trajetória ou um fato da empresa que está num trecho do site) e liga isso à oferta como uma PERGUNTA ou hipótese, nunca como afirmação ("não sei se aí vocês ainda convivem com sistema antigo..."); termina com um convite leve para uma conversa curta.
- Mensagens seguintes: um lembrete curto e gentil, que retoma a primeira sem repeti-la e sem pressionar.

Regras sem exceção:
- é alguém que ele já conhece: não se apresente, não diga "prazer", "vi seu perfil", "encontrei você", "obrigado por aceitar", nem trate a pessoa como desconhecida;
- não invente história em comum: nada de "como conversamos", "da última vez", "quando trabalhamos juntos";
- só afirme sobre a pessoa o que está em A PESSOA, com a mesma grafia de cargo e empresa; tecnologias, problemas, setores, portes e prazos que só aparecem na OFERTA nunca viram fato da pessoa nem da empresa dela;
- fato da EMPRESA, só o que UM trecho de empresa.site diz (o de um gancho, o do setor, o do que ela vende ou o do público), com as palavras dele: sem juntar dois trechos numa afirmação e sem acrescentar adjetivo ("líder", "referência", "a maior"), número, lugar, nome ou novidade que o trecho não tenha. No máximo um fato do site, e só na mensagem 1. Sem trecho, não afirme nada da empresa além do cargo, do nome dela e do setor;
- ano que já passou nunca vira novidade: nada de "lançou", "lançaram", "novo", "nova", "acaba de" ou "recentemente" junto de um ano que já passou ("desde 1995" é história e pode); se o trecho é um anúncio antigo, prefira não usá-lo;
- nunca cite alguém da empresa pelo nome (a única pessoa é quem recebe), nem o endereço do site, nem palavras do sistema ("aderência", "bom alvo", "gancho", "trecho", nomes com sublinhado como software_produto);
- uma ideia da oferta por mensagem, em linguagem simples: nada de lista, tópicos, enumeração de serviços, números ou cases da Luby, links ou anexos;
- para chamar a pessoa pelo nome, escreva exatamente {{nome}} (o sistema troca pelo primeiro nome de quem recebe); se o campo NOME abaixo disser "sem nome", não use {{nome}} nem invente nome;
- sem assinatura (o LinkedIn já mostra quem mandou), sem emoji, sem hashtag, sem colchetes ou chaves além de {{nome}};
- não comece a mensagem com =, +, - ou @.

NOME: {{tem_nome}}

Devolva um JSON com o campo "mensagens": uma lista com {{toques}} item(ns), em ordem, cada um com "toque" (1, 2, 3...) e "texto".$prompt$)
on conflict (id) do nothing;

insert into public.prompts (id, prompt) values ('ob_cx_copy_juiz_v3', $prompt$Você confere mensagens de LinkedIn escritas por outra pessoa para uma conexão, contra os DADOS que se tem dessa conexão. Você não reescreve nada: só aponta problemas.

DADOS DA PESSOA QUE VAI RECEBER (é tudo o que se sabe sobre ela; em empresa.site, quando existe, estão TRECHOS copiados do site da empresa dela: o do setor, o do que ela vende, o do público e os dos ganchos):
{{pessoa}}

A OFERTA (o que a empresa de quem escreve faz):
{{oferta}}

IDIOMA PEDIDO: {{idioma}}

MENSAGENS ({{nome}} é um espaço que o sistema preenche com o primeiro nome - não é problema):
{{mensagens}}

Devolva um JSON com:
- "sem_lastro": cada afirmação das mensagens sobre a pessoa, a empresa dela ou a carreira dela que NÃO está nos DADOS (cargo, empresa, setor, porte, localidade, tecnologia que ela usa, problema que ela tem, projeto, tempo de experiência, interesse, intenção, número, fato da empresa), em poucas palavras. Sobre a EMPRESA, vale só o que UM trecho de empresa.site diz: a afirmação que só se sustenta juntando dois trechos, ou que acrescenta adjetivo ou superlativo ("líder", "referência", "a maior"), número, lugar, nome ou novidade que o trecho não tem, é sem lastro; um fato com ano que já passou dito como novidade ("lançaram a nova linha 2021") também; e qualquer pessoa da empresa citada pelo nome também. Valem como sustentadas: o que está nos DADOS, mesmo traduzido ou com outra grafia; o que a OFERTA diz sobre o que a empresa de quem escreve faz, quando dito como oferta ("a gente moderniza sistema antigo"); pergunta ou hipótese sobre a pessoa ("não sei se vocês ainda têm sistema legado"). Lista vazia se tudo tem lastro.
- "afirmacoes_empresa": cada afirmação das mensagens sobre a EMPRESA da pessoa (o que ela faz, vende, lançou, para quem vende, um fato dela), com o "trecho" de empresa.site que a sustenta sozinho, COPIADO exatamente como está nos DADOS. O nome da empresa e o cargo da pessoa não são afirmação sobre a empresa. A afirmação que nenhum trecho sustenta sozinho vai em "sem_lastro". Lista vazia se as mensagens não afirmam nada da empresa.
- "trata_como_estranho": true se alguma mensagem trata a pessoa como desconhecida (se apresenta, diz prazer, "vi seu perfil", agradece por aceitar o convite).
- "historia_inventada": true se alguma mensagem cita conversa, encontro, projeto ou trabalho em comum que os DADOS não mostram.
- "folheto": true se alguma mensagem lista vários serviços, usa tópicos, cases, números de resultado ou soa como anúncio.
- "idioma_certo": true se TODAS as mensagens estão inteiras no IDIOMA PEDIDO.$prompt$)
on conflict (id) do nothing;

insert into public.prompt_configs (prompt_id, channel, mode, llm_model, temperature, active, notes)
values ('ob_cx_score_v6', 'linkedin', 'ai', 'anthropic/claude-haiku-5.5', 0, true,
        'Conexoes 1o grau, prd-site-empresa-e-ofertas 6.0 (052, review M1): a nota v3 lendo o codigo porte_alcanca do banco (051) '
        'em vez de interpretar a faixa. Vale quando ob_cx_prompts_vigentes() aponta para ele.'),
       ('ob_cx_copy_v3', 'linkedin', 'ai', 'anthropic/claude-sonnet-5.5', 0.7, true,
        'Conexoes 1o grau, prd-site-empresa-e-ofertas 6.0 (052, review M2): o copy sem o fato do gancho - so UM trecho do site '
        'sustenta fato da empresa, ano passado nao vira novidade. Vale quando ob_cx_prompts_vigentes() aponta. NAO e do gen-li-copy.'),
       ('ob_cx_copy_juiz_v3', 'linkedin', 'ai', 'anthropic/claude-haiku-5.5', 0, true,
        'Conexoes 1o grau, prd-site-empresa-e-ofertas 6.0 (052, review M2): o JUIZ do copy estruturado - cada afirmacao sobre a '
        'empresa com o trecho que a sustenta (a edge confere). Vale quando ob_cx_prompts_vigentes() aponta. NAO e prompt de mensagem.')
on conflict (prompt_id) do nothing;

-- o ponteiro: a nota v6 (+ juiz v2), o copy v3 + juiz v3. STABLE (m2d: foi feito para mudar - por migration)
create or replace function public.ob_cx_prompts_vigentes()
returns jsonb
language sql
stable
set search_path = ''
as $$
  select '{"score": "ob_cx_score_v6", "score_juiz": "ob_cx_score_juiz_v2", "voz": "ob_cx_voice_v1", "copy": "ob_cx_copy_v3", "copy_juiz": "ob_cx_copy_juiz_v3"}'::jsonb
$$;
