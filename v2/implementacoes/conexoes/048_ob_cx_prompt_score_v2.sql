-- =============================================================================
-- 048_ob_cx_prompt_score_v2.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 6.0 (prd-site-empresa-e-ofertas), subtarefa 6.1
--
-- O PROMPT DA NOTA REESCRITO sobre o formato 2 da oferta e o site da empresa (RF-18), absorvendo a 038 (que NAO foi e NAO
-- sera aplicada - decisao 9 da dona). Versionado por INSERCAO, nunca por UPDATE no texto medido:
--   * ob_cx_score_v1 FICA como esta (o registro do que o piloto mediu - a guarda abaixo prova isso);
--   * ob_cx_score_v2 e o texto novo, com a mesma config (Haiku 5.5, temperature 0 guardada - o modelo nao a aceita, a edge
--     manda so o que as capacidades permitem);
--   * O PONTEIRO: ob_cx_prompts_vigentes() diz qual prompt vale para cada uso da edge ob-cx-ai (score, score_juiz, voz, copy,
--     copy_juiz). A edge v8 le o ponteiro antes de qualquer reserva; trocar de prompt = INSERIR a versao nova e trocar o
--     ponteiro por migration (o md5 do corpo prova o que vale), nunca redeploy nem UPDATE (o conector ja recusou o UPDATE
--     da 024b, aplicada pela dona no SQL Editor). Sem o ponteiro, ou sem o uso, a edge falha fechado (prompt_ausente).
--
-- A PROVA DA 6.1 ("o texto antigo era o medido no piloto"), feita pela guarda abaixo - se qualquer parte falhar, a migration
-- aborta inteira:
--   (a) md5(ob_cx_score_v1) = ba3cb9389dabe193277e1ee2736e5843, o md5 que a 038 registrou como "o que o piloto mediu" e a 024b
--       como o resultado da sua aplicacao (= 017 + a regra da 024b; o 1 caractere a mais e o CR do SQL Editor da dona na
--       linha inserida: sem o CR, 7f93e18d9de22855e3591809855727f3 = o texto reconstruido dos arquivos 017 + 024b);
--   (b) a ultima mudanca do texto (prompts.updated_at, gravado pelo gatilho li_prompts_set_updated_at) e ANTERIOR a primeira
--       chamada de nota da rodada do piloto (e57624d3, ob_cx_ai_calls purpose='score'): o texto nao mudou durante o piloto;
--   (c) o piloto chamou a nota (1.352 chamadas em 19/10, 13:18-13:46 UTC).
--
-- O QUE MUDA NA REGRA (vale para TODA oferta no formato 2):
--   * BASE = cargo (cargos_decidem / cargos_influenciam) + empresa (setor da lista da oferta pela industria do cadastro OU
--     pelo setor do site; porte >= o porte minimo DO MERCADO DA EMPRESA - empresa.mercado, calculado no SQL pela 049: sede
--     do cadastro, depois os paises do site, senao o MENOR minimo da oferta). Decide + empresa = 75-85; influencia +
--     empresa = 70-79 (RF-18: a base sozinha alcanca a faixa de aprovacao, 70);
--   * SINAIS somam (forte 8-10, medio 4-6; a aderencia alta/media do site a esta oferta conta como sinal); a AUSENCIA nunca
--     reduz; a aderencia "baixa" e o bom alvo "nao", sozinhos, tambem nao;
--   * CONTRAINDICACAO so quando vista (perfil, cadastro ou trecho do site - a aderencia "nenhuma" e o site mostrando uma):
--     0-29; nunca deduzida da falta de sinal;
--   * falta de dado sobre CARGO ou EMPRESA continua nota baixa;
--   * a justificativa nunca usa a falta de sinal como motivo (a 038 tirou o "o perfil nao mostra sistema legado" que a 024b
--     ensinava e que pos o legado no centro de toda frase do piloto).
-- O contrato de saida NAO muda (JSON nota/justificativa/evidencias); o campo de evidencia ganha "site" (a edge v8 o aceita
-- e confere o valor nos TRECHOS do site - nunca no "fato" do gancho nem no "motivo").
--
-- METAS PRE-REGISTRADAS (as da 038, antes de rodar), na comparacao pareada com as notas do piloto (e57624d3), na amostra da
-- 6.6 (~40 pessoas, modernizacao-de-legado v3, rodada de teste nova na conta br da dona):
--   M-a  decisores (cargo de cargos_decidem) em empresa no setor E no porte da oferta: >= 70% com nota >= 70 (piloto: 0%);
--   M-b  cargos sem decisao em tecnologia (marketing, RH, vendas, recrutamento, analista, estagio): >= 90% com nota < 50;
--   M-c  nota_sem_lastro <= 30% (o piloto: 201 de 662 = 30,4%);
--   M-d  nenhuma justificativa usa a falta de sinal como motivo de nota baixa (leitura texto a texto).
-- Metas que nao fecharem depois de ate 3 ajustes viram ressalva com os numeros (decisao 16 da dona); cada ajuste e um prompt
-- NOVO (048b, 048c, ...) com o ponteiro trocado - o texto medido fica.
-- =============================================================================

-- (a)(b)(c) a prova de que o texto antigo e o medido no piloto: aborta a migration se nao for
do $guarda$
declare
  v_md5 text;
  v_upd timestamptz;
  v_1a  timestamptz;
  v_n   int;
begin
  select md5(prompt), updated_at into v_md5, v_upd from public.prompts where id = 'ob_cx_score_v1';
  select min(created_at), count(*) into v_1a, v_n
    from public.ob_cx_ai_calls where round_id = 'e57624d3-47a9-4076-a534-47754d4d0b3a'::uuid and purpose = 'score';
  if v_md5 is distinct from 'ba3cb9389dabe193277e1ee2736e5843' or v_upd is null or v_1a is null or v_upd >= v_1a or v_n = 0 then
    raise exception 'guarda_048: o ob_cx_score_v1 vivo nao e o texto medido no piloto (md5 %, updated_at %, 1a chamada %, chamadas %)',
      v_md5, v_upd, v_1a, v_n;
  end if;
end
$guarda$;

insert into public.prompts (id, prompt) values ('ob_cx_score_v2', $prompt$Você avalia se uma conexão de LinkedIn de um profissional da Luby tem aderência a UMA oferta de serviço da Luby. Quem vai ler a sua resposta é o dono da rede, que não é técnico, numa planilha.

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

2. "justificativa": UMA frase em português do Brasil, de no máximo 220 caracteres, terminada em ponto final, que um leigo entenda, dizendo por que a nota é essa. Regras sem exceção:
   - apoie a frase no que encaixa e no que não encaixa: o cargo, a empresa (setor e porte) e os sinais presentes;
   - nunca use a falta de sinal como motivo ("o perfil não mostra...", "sem sinal de..."): se a nota é baixa, diga qual parte da base não encaixa;
   - só afirme o que está em PESSOA; do site, só o que um trecho mostra; não deduza tecnologia, projeto, dor, orçamento, interesse ou intenção que não esteja escrito lá;
   - escreva cargo, empresa, indústria, porte e competências exatamente como aparecem em PESSOA, com a mesma grafia, sem traduzir nem abreviar; o setor da lista, escreva por extenso e em letra minúscula (serviços financeiros, e não servicos_financeiros);
   - não cite o nome da pessoa nem de nenhuma empresa que não esteja em PESSOA;
   - não atribua à pessoa cargos, tecnologias ou empresas que só aparecem na OFERTA;
   - não fale em "mercado", "bom alvo" nem "aderência": diga o que a empresa ou o site mostram;
   - não use ponto e vírgula, aspas, listas, emoji nem quebra de linha;
   - se faltar dado sobre o cargo ou a empresa, diga o que falta.

3. "evidencias": os trechos de PESSOA em que a justificativa se apoia (pelo menos um). Cada item tem "campo" (cargo, empresa, industria, porte, localidade, experiencia, formacao, competencia, headline ou site) e "valor", copiado exatamente como está em PESSOA.$prompt$)
on conflict (id) do nothing;

insert into public.prompt_configs (prompt_id, channel, mode, llm_model, temperature, active, notes)
values ('ob_cx_score_v2', 'linkedin', 'ai', 'anthropic/claude-haiku-5.5', 0, true,
        'Conexoes 1o grau, prd-site-empresa-e-ofertas 6.0 (048): a nota sobre o formato 2 da oferta e o site da empresa (RF-18), '
        'absorvendo a 038. Vale quando ob_cx_prompts_vigentes() aponta para ele. NAO e prompt de mensagem: o gen-li-copy nunca o usa.')
on conflict (prompt_id) do nothing;

-- O PONTEIRO: qual prompt vale para cada uso da ob-cx-ai. Imutavel e de corpo literal - trocar = migration nova (o md5 do
-- prosrc prova o que vale). A edge v8 o le antes de reservar; uso sem id (ou id sem prompt/config ativa) = prompt_ausente.
create or replace function public.ob_cx_prompts_vigentes()
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select '{"score": "ob_cx_score_v2", "score_juiz": "ob_cx_score_juiz_v1", "voz": "ob_cx_voice_v1", "copy": "ob_cx_copy_v1", "copy_juiz": "ob_cx_copy_juiz_v1"}'::jsonb
$$;
comment on function public.ob_cx_prompts_vigentes() is
  'O ponteiro dos prompts da edge ob-cx-ai (048, prd-site-empresa-e-ofertas 6.0): {uso: prompt_id} para score, score_juiz, voz, '
  'copy e copy_juiz. Trocar de prompt = inserir a versao nova e trocar este corpo por migration; nunca UPDATE no texto medido.';
revoke all on function public.ob_cx_prompts_vigentes() from public, anon, authenticated;
grant execute on function public.ob_cx_prompts_vigentes() to service_role;
