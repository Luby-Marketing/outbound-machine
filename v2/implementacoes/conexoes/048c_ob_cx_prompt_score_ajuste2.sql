-- =============================================================================
-- 048c_ob_cx_prompt_score_ajuste2.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 6.0 (prd-site-empresa-e-ofertas), subtarefa 6.6 - AJUSTE 2 de ate 3
--
-- O ajuste 1 (048b: ob_cx_score_v3 + ob_cx_score_juiz_v2, rodada de teste 1582a91a) fechou as quatro metas pre-registradas
-- (M-a 3/3, M-b 14/14, M-c 1 de 37 sem nota, M-d nenhuma justificativa pela falta de sinal), mas a leitura texto a texto achou
-- a mesma INDUSTRIA do cadastro lida como setores diferentes de uma pessoa para outra - "Software Development" ficou "fora dos
-- setores da oferta" para um gerente de engenharia (que na medida 1 tinha dado 72) e "software de produto" para outros tres;
-- "Artificial Intelligence" e "Information Services" ficaram fora sem criterio. O setor decide metade da base (RF-18), entao
-- a nota mudava pela sorte da leitura.
--   * A NOTA v4 (ob_cx_score_v4) = a v3 com UM bloco a mais: "COMO LER A INDUSTRIA DO CADASTRO" - as industrias do LinkedIn
--     mais comuns na rede, cada uma no setor da lista fechada ob_cx_setores() (as 16 - vale para qualquer oferta), o site
--     valendo mais que o cadastro, e "a mesma industria da sempre o mesmo setor". Nada mais muda (regra, faixas, justificativa,
--     evidencias). O juiz fica o v2.
-- O texto medido fica (v3 segue no banco); o ponteiro passa a score -> v4.
-- =============================================================================

insert into public.prompts (id, prompt) values ('ob_cx_score_v4', $prompt$Você avalia se uma conexão de LinkedIn de um profissional da Luby tem aderência a UMA oferta de serviço da Luby. Quem vai ler a sua resposta é o dono da rede, que não é técnico, numa planilha.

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

COMO LER A INDÚSTRIA DO CADASTRO: ela vem do LinkedIn, em inglês, e indica um setor da lista (quando o site traz "setor", vale o do site):
- servicos_financeiros: Banking, Financial Services, Investment Banking, Investment Management, Capital Markets;
- seguros: Insurance, Insurance Agencies and Brokerages, Insurance Carriers;
- saude: Hospitals and Health Care, Medical Practices, Medical Equipment Manufacturing, Pharmaceutical Manufacturing;
- automotivo: Motor Vehicle Manufacturing, Motor Vehicle Parts Manufacturing;
- agronegocio: Farming, Agriculture;
- energia_utilities: Oil and Gas, Utilities, Electric Power Generation, Renewable Energy;
- governo: Government Administration, Public Policy, Armed Forces;
- logistica: Transportation, Logistics and Supply Chain, Truck Transportation, Freight and Package Transportation;
- telecomunicacoes: Telecommunications, Wireless Services;
- varejo: Retail, Wholesale, Retail Apparel and Fashion, Food and Beverage Retail;
- industria: Manufacturing, Machinery Manufacturing, Appliances, Electrical, and Electronics Manufacturing, Chemical Manufacturing;
- educacao: Education, Higher Education, Primary and Secondary Education, E-Learning Providers;
- software_produto: Software Development, Technology, Information and Internet, Internet Marketplace Platforms, Embedded Software Products, Artificial Intelligence;
- servicos_de_ti: IT Services and IT Consulting, IT System Custom Software Development, Information Technology & Services;
- consultoria: Business Consulting and Services;
- outro: o resto (Marketing Services, Staffing and Recruiting, Hospitality, Design Services, Real Estate, Legal Services, Human Resources...).
Indústria que a lista não cita: o setor mais próximo pelo sentido; se nenhum servir, "outro". A mesma indústria dá sempre o mesmo setor.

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

insert into public.prompt_configs (prompt_id, channel, mode, llm_model, temperature, active, notes)
values ('ob_cx_score_v4', 'linkedin', 'ai', 'anthropic/claude-haiku-5.5', 0, true,
        'Conexoes 1o grau, prd-site-empresa-e-ofertas 6.0 (048c, ajuste 2): a nota v3 com a leitura fixa da industria do cadastro '
        'no setor da lista. Vale quando ob_cx_prompts_vigentes() aponta para ele.')
on conflict (prompt_id) do nothing;

create or replace function public.ob_cx_prompts_vigentes()
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select '{"score": "ob_cx_score_v4", "score_juiz": "ob_cx_score_juiz_v2", "voz": "ob_cx_voice_v1", "copy": "ob_cx_copy_v2", "copy_juiz": "ob_cx_copy_juiz_v2"}'::jsonb
$$;
