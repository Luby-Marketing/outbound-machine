-- =============================================================================
-- 048b_ob_cx_prompt_score_ajuste1.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 6.0 (prd-site-empresa-e-ofertas), subtarefa 6.6 - AJUSTE 1 de ate 3
--
-- O que a 1a medida (ob_cx_score_v2 + o juiz v1, rodada de teste 70d52cec, 37 pessoas triadas) mostrou: a regra da nota
-- funcionou onde a pessoa saiu com nota (decisor ou gerente de engenharia em empresa que encaixa = 72-78; analista, talent ou
-- dev em empresa que encaixa = 35-45), mas a BARREIRA recusou quase tudo - 28 de 37 sairam sem nota (76%); em 100 chamadas
-- pagas, 55 reprovacoes do juiz (juiz_sem_lastro), 22 de "mais de uma frase", 9 de termo sem lastro, 3 de evidencia sem
-- lastro, 2 sem saida util e so 9 notas. Duas causas, e um ajuste para cada, sem mudar a regra:
--   * O JUIZ v1 nao conhece a oferta e tem "poder de decisao" na lista do que precisa estar nos dados: a v2 manda a
--     justificativa dizer se o cargo DECIDE ou INFLUENCIA e se o setor/porte ENCAIXA - avaliacao contra a oferta, nao fato da
--     pessoa. O juiz v2 (ob_cx_score_juiz_v2) separa os dois: FATO (cargo, empresa, setor, porte, tecnologia, fato da empresa)
--     tem de estar nos DADOS; a AVALIACAO de um fato que esta nos dados contra a oferta vale ("o cargo decide a compra", "o
--     setor esta entre os da oferta", "o porte alcanca o minimo"). Mesmos marcadores e modelo (Haiku 5.5) do v1;
--   * A NOTA v3 (ob_cx_score_v3) = a v2 com a justificativa mais curta e mais simples: UMA frase sem ponto no meio (as ideias
--     ligadas por virgula), ate 200 caracteres, so o que decide a nota; os FATOS com as palavras de PESSOA e a AVALIACAO com
--     as palavras da oferta; a industria nunca traduzida; o setor da lista sempre em minuscula; e o campo de cada evidencia
--     e o lugar de onde o valor foi copiado ("site" para o que esta em empresa.site).
-- O texto medido fica (v2 e o juiz v1 seguem no banco); o ponteiro passa a score -> v3 e score_juiz -> juiz v2 (o copy fica
-- no da 050). Metas: as pre-registradas da 048.
-- =============================================================================

insert into public.prompts (id, prompt) values ('ob_cx_score_v3', $prompt$Você avalia se uma conexão de LinkedIn de um profissional da Luby tem aderência a UMA oferta de serviço da Luby. Quem vai ler a sua resposta é o dono da rede, que não é técnico, numa planilha.

OFERTA (vale só o que está aqui):
{{oferta}}

PESSOA (é TUDO o que se sabe sobre ela: o perfil do LinkedIn, o cadastro da empresa no LinkedIn e, quando existe, o que a leitura do site da empresa mostrou):
{{pessoa}}

COMO LER A OFERTA: "setores" são os setores de empresa que ela atende; "porte_minimo" é o mínimo de funcionários da empresa em cada mercado (BR = Brasil, US = Estados Unidos); "cargos_decidem" são os cargos de quem decide a compra e "cargos_influenciam", os de quem influencia; "sinais" são indícios de encaixe, cada um com onde aparece (perfil, empresa ou site) e o peso (forte ou medio); "contraindicacoes" são coisas que, quando VISTAS, tiram o encaixe. Tudo isso é a régua para avaliar a pessoa, nunca um fato sobre ela.

COMO LER PESSOA.empresa:
- "industria", "porte" e "sede" vêm do cadastro da empresa no LinkedIn;
- "mercado", quando existe, diz qual porte mínimo vale para a empresa: o de porte_minimo nesse mercado (mercado sem número em porte_minimo = sem mínimo). Sem "mercado", vale o MENOR porte mínimo da oferta;
- "site", quando existe, é o que a leitura do site da empresa mostrou, sempre com o trecho copiado da página: "setor" (um dos setores da lista), "vende" (produto_proprio, servico ou ambos), "publico" (empresas, consumidor ou ambos), "bom_alvo" ("sim" quando a leitura viu a empresa como possível cliente da Luby), "oferta" (o que as páginas mostram sobre ESTA oferta: "aderencia" alta, media, baixa ou nenhuma, com os trechos) e "ganchos" (fatos da empresa, cada um com o trecho);
- sem "site", o site não foi lido ou não disse nada: isso não pesa contra ninguém.

Devolva um JSON com três campos.

1. "nota": inteiro de 0 a 100, em duas partes.
   BASE — o encaixe pelo CARGO e pela EMPRESA:
   - o CARGO decide quando corresponde a um item de "cargos_decidem" e influencia quando corresponde a um item de "cargos_influenciam", pelo sentido e não pela grafia (Chief Technology Officer = CTO; IT Director = Diretor de TI);
   - a EMPRESA encaixa quando o setor dela (a "industria" do cadastro ou o "setor" do site) está entre os "setores" da oferta E o porte alcança o porte mínimo que vale para ela (a faixa inteira abaixo do mínimo = abaixo; a faixa que chega ao mínimo = alcança).
   As faixas da base:
   - 75 a 85: cargo que decide, em empresa que encaixa;
   - 70 a 79: cargo que influencia, em empresa que encaixa;
   - 50 a 69: cargo que decide ou influencia, mas PESSOA não diz o setor ou o porte da empresa;
   - 30 a 49: só um lado encaixa: cargo que decide ou influencia em empresa fora dos setores ou abaixo do porte, ou empresa que encaixa com um cargo sem relação com essa decisão;
   - 0 a 29: nem o cargo nem a empresa encaixam, ou falta o dado do cargo e o da empresa.
   SINAIS — cada sinal da OFERTA que aparece em PESSOA (no perfil, no cadastro ou num trecho do site) soma acima da base: forte, de 8 a 10 pontos; medio, de 4 a 6. A "aderencia" alta ou media do site a esta oferta conta como um sinal forte ou medio. Até 100. Sinal é bônus, nunca exigência: a AUSÊNCIA de sinal nunca reduz a nota, porque um perfil de LinkedIn raramente descreve os sistemas e a tecnologia da empresa. A "aderencia" baixa não soma nem tira, e o "bom_alvo" nao, sozinho, também não tira.
   CONTRAINDICAÇÃO — só conta quando PESSOA a mostra: no perfil, no cadastro ou num trecho do site (a "aderencia" nenhuma é o site mostrando uma contraindicação). Presente, a nota fica entre 0 e 29. Nunca a deduza da falta de sinal.
   Falta de dado sobre o cargo ou a empresa (o que decide a base) é nota baixa: nunca preencha a lacuna.

2. "justificativa": UMA frase só, em português do Brasil, de no máximo 200 caracteres, que um leigo entenda, com UM ponto final, no fim: nada de ponto no meio, junte as ideias com vírgula. Diga só o que decide a nota: o cargo e se ele decide ou influencia a compra, e se a empresa encaixa no setor e no porte (e o sinal, se houver). Regras sem exceção:
   - os FATOS (cargo, empresa, indústria, porte, competências) com as palavras exatas de PESSOA, sem traduzir nem abreviar (a indústria como está, em inglês se estiver em inglês); a AVALIAÇÃO com as palavras da oferta ("decide a compra", "influencia a compra", "fora dos setores da oferta", "abaixo do porte mínimo");
   - o setor da lista da oferta, sempre por extenso e em letra minúscula (serviços financeiros, software de produto), nunca com maiúscula;
   - nunca use a falta de sinal como motivo ("o perfil não mostra...", "sem sinal de..."): se a nota é baixa, diga qual parte da base não encaixa;
   - só afirme o que está em PESSOA; do site, só o que um trecho mostra; não deduza tecnologia, projeto, dor, orçamento, interesse ou intenção;
   - não cite o nome da pessoa nem de nenhuma empresa que não esteja em PESSOA, e não atribua à pessoa cargos, tecnologias ou empresas que só aparecem na OFERTA;
   - não fale em "mercado", "bom alvo" nem "aderência";
   - não use ponto e vírgula, aspas, listas, emoji nem quebra de linha;
   - se faltar dado sobre o cargo ou a empresa, diga o que falta.

3. "evidencias": os trechos de PESSOA em que a justificativa se apoia (pelo menos um). Cada item tem "campo" (cargo, empresa, industria, porte, localidade, experiencia, formacao, competencia, headline ou site) e "valor", copiado exatamente como está em PESSOA. O "campo" é o lugar de onde o valor foi copiado: "industria" e "porte" só do cadastro (empresa.industria, empresa.porte); tudo o que está dentro de empresa.site tem o campo "site".$prompt$)
on conflict (id) do nothing;

insert into public.prompts (id, prompt) values ('ob_cx_score_juiz_v2', $prompt$Você confere uma justificativa escrita por outra pessoa sobre um profissional, contra os DADOS que se tem dele. A justificativa explica uma NOTA de aderência do profissional a uma oferta de serviço: por isso ela pode AVALIAR o que os dados mostram contra essa oferta. Você não dá nota e não reescreve nada: só aponta o que a justificativa afirma sobre a pessoa e os DADOS não sustentam.

DADOS DA PESSOA (é tudo o que se sabe sobre ela; em empresa.site, quando existe, estão trechos copiados do site da empresa dela):
{{pessoa}}

JUSTIFICATIVA:
{{justificativa}}

Liste cada FATO afirmado sobre a pessoa, a empresa dela ou a carreira dela que NÃO esteja nos DADOS: cargo, empresa, setor, porte, localidade, tecnologia, tempo de experiência, responsabilidade, projeto, orçamento, interesse, intenção ou fato da empresa. Valem como sustentadas:
- o que está nos DADOS, mesmo traduzido ou com outra grafia (United States = Estados Unidos; Software Development = desenvolvimento de software; servicos_financeiros = serviços financeiros; 10001+ funcionários = grande porte);
- a AVALIAÇÃO, contra a oferta, de um fato que está nos DADOS: "o cargo decide a compra", "o cargo influencia a compra", "o cargo não tem relação com a decisão", "o setor está (ou não está) entre os da oferta", "o porte alcança (ou não alcança) o mínimo", "nenhuma contraindicação aparece";
- a avaliação de aderência em si ("nota baixa", "boa aderência", "encaixa", "não encaixa").
Não é sustentado: um cargo, uma empresa, um setor, um porte, uma tecnologia ou um fato da empresa que os DADOS não trazem.

Devolva um JSON com o campo "sem_lastro": a lista dessas afirmações, cada uma em poucas palavras. Se tudo tem lastro, a lista é vazia.$prompt$)
on conflict (id) do nothing;

insert into public.prompt_configs (prompt_id, channel, mode, llm_model, temperature, active, notes)
values ('ob_cx_score_v3', 'linkedin', 'ai', 'anthropic/claude-haiku-5.5', 0, true,
        'Conexoes 1o grau, prd-site-empresa-e-ofertas 6.0 (048b, ajuste 1): a nota v2 com a justificativa de uma frase so, fatos com '
        'as palavras da pessoa e avaliacao com as da oferta. Vale quando ob_cx_prompts_vigentes() aponta para ele.'),
       ('ob_cx_score_juiz_v2', 'linkedin', 'ai', 'anthropic/claude-haiku-5.5', 0, true,
        'Conexoes 1o grau, prd-site-empresa-e-ofertas 6.0 (048b, ajuste 1): o JUIZ da nota separa FATO (tem de estar nos dados) de '
        'AVALIACAO contra a oferta (vale). Vale quando ob_cx_prompts_vigentes() aponta para ele.')
on conflict (prompt_id) do nothing;

create or replace function public.ob_cx_prompts_vigentes()
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select '{"score": "ob_cx_score_v3", "score_juiz": "ob_cx_score_juiz_v2", "voz": "ob_cx_voice_v1", "copy": "ob_cx_copy_v2", "copy_juiz": "ob_cx_copy_juiz_v2"}'::jsonb
$$;
