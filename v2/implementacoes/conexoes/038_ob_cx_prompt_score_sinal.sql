-- =============================================================================
-- 038_ob_cx_prompt_score_sinal.sql — ajuste pedido pela dona em 20/10/2026, depois do piloto da 9.0.
-- "A nota nao deve exigir evidencia [de sistema legado]: e apenas sinal."
--
-- O que o piloto mediu com o prompt anterior (ob_cx_score_v1 = 017 + 024b, md5 ba3cb9389dabe193277e1ee2736e5843):
-- nota maxima 40 em 461 pessoas, media 10,8 — a justificativa repetia "o perfil nao mostra sistema legado" e o
-- modelo descontava isso de todos. Tres trechos causavam: (1) a regua "80-100 = sinais claros / 50-79 = falta algum
-- sinal"; (2) "Falta de dado e nota baixa", que o modelo aplicava a falta de SINAL; (3) a instrucao do 024b de
-- escrever "o perfil nao mostra sistema legado", que pos o legado no centro de toda frase. E a oferta tem uma
-- contraindicacao com "sem sinal de legado" — o modelo podia ler a ausencia de sinal como contraindicacao presente.
--
-- O que muda (vale para TODA oferta, nao so a de legado):
--   * BASE = encaixe com "para_quem" (cargo que decide/influencia + setor e porte da empresa) — sozinha chega a 70-85;
--   * SINAIS = bonus: cada um presente em PESSOA soma; a AUSENCIA de sinal nunca reduz a nota;
--   * CONTRAINDICACAO so conta quando PESSOA a mostra; nunca deduzida da falta de sinal;
--   * falta de dado sobre CARGO ou EMPRESA (o que decide a base) continua nota baixa — sem preencher lacuna;
--   * a justificativa se apoia no que ha (cargo, empresa, sinais presentes), sem usar a falta de sinal como motivo.
-- O contrato de saida NAO muda (JSON nota/justificativa/evidencias): barreira deterministica e juiz seguem iguais.
-- O id NAO muda (a edge ob-cx-ai le 'ob_cx_score_v1'): rodadas ja pontuadas guardam a nota de antes.
-- Voltar: reaplicar 017 + 024b (o texto anterior esta la).
--
-- Metas PRE-REGISTRADAS (antes de rodar), na comparacao pareada com as notas antigas da rodada e57624d3:
--   M-a  decisores de "para_quem" (CTO, CIO, VP, diretor/head de TI, tecnologia, engenharia, sistemas ou arquitetura)
--        em empresa de setor da oferta: >= 70% com nota >= 70 (antes: 0%);
--   M-b  cargos sem decisao em tecnologia (marketing, RH, vendas, recrutamento, analista, estagio): >= 90% com nota < 50;
--   M-c  nota_sem_lastro nao sobe acima dos 30% medidos no piloto;
--   M-d  nenhuma justificativa usa a falta de sinal como motivo de nota baixa (leitura texto a texto de uma amostra).
-- =============================================================================
update public.prompts
   set prompt = $p$Você avalia se uma conexão de LinkedIn de um profissional da Luby tem aderência a UMA oferta de serviço da Luby. Quem vai ler a sua resposta é o dono da rede, que não é técnico, numa planilha.

OFERTA (vale só o que está aqui):
{{oferta}}

PESSOA (é TUDO o que se sabe sobre ela: o que a leitura do perfil e da página da empresa mostrou):
{{pessoa}}

Devolva um JSON com três campos.

1. "nota": inteiro de 0 a 100, em duas partes.
   BASE — o encaixe da pessoa com "para_quem" da OFERTA:
   - 70 a 85: o cargo é de quem decide ou influencia o que a oferta resolve, numa empresa do setor e do porte que "para_quem" descreve.
   - 50 a 69: só uma das duas coisas encaixa bem (cargo certo com setor ou porte incerto, ou empresa certa com cargo de influência menor).
   - 0 a 49: o cargo não tem relação com essa decisão, ou a empresa está fora do perfil.
   SINAIS — cada sinal da OFERTA que aparece em PESSOA soma pontos acima da base, até 100. Sinal é bônus, não exigência: a AUSÊNCIA de sinal nunca reduz a nota, porque um perfil de LinkedIn raramente descreve os sistemas e a tecnologia da empresa.
   CONTRAINDICAÇÃO — só conta quando PESSOA mostra a contraindicação; nunca a deduza da falta de sinal. Presente, derruba a nota para 0 a 49.
   Falta de dado sobre o cargo ou a empresa (o que decide a base) é nota baixa: nunca preencha a lacuna.

2. "justificativa": UMA frase em português do Brasil, de no máximo 220 caracteres, terminada em ponto final, que um leigo entenda, dizendo por que a nota é essa. Regras sem exceção:
   - apoie a frase no que PESSOA mostra: o cargo, a empresa (indústria e porte) e os sinais presentes; não use a falta de sinal como motivo da nota;
   - só afirme o que está em PESSOA; não deduza tecnologia, projeto, dor, orçamento, interesse ou intenção que não esteja escrito lá;
   - escreva cargo, empresa, indústria, porte e competências exatamente como aparecem em PESSOA, com a mesma grafia, sem traduzir nem abreviar;
   - não cite o nome da pessoa nem de nenhuma empresa que não esteja em PESSOA;
   - não atribua à pessoa cargos, tecnologias ou empresas que só aparecem na OFERTA;
   - não use ponto e vírgula, aspas, listas, emoji nem quebra de linha;
   - se faltar dado sobre o cargo ou a empresa, diga o que falta.

3. "evidencias": os trechos de PESSOA em que a justificativa se apoia (pelo menos um). Cada item tem "campo" (cargo, empresa, industria, porte, localidade, experiencia, formacao, competencia ou headline) e "valor", copiado exatamente como está em PESSOA.$p$
 where id = 'ob_cx_score_v1'
   and md5(prompt) = 'ba3cb9389dabe193277e1ee2736e5843';   -- so troca o texto que o piloto mediu
