# Tarefa 9.0: Rodada de validação no plano gratuito

## Visão geral

A prova de que a sistemática funciona, **no plano gratuito do crawl4ai** (decisão da dona, 20/10): uma rodada pela
skill, na rede da dona, de ponta a ponta até a planilha 1 — oferta do catálogo novo, leitura dos perfis reaproveitada,
leitura dos sites, triagem com concorrente, nota nova, planilha com as colunas do site — e, se a dona quiser, até as
mensagens, sem ativar nada. Mede as metas do PRD e as metas pré-registradas da nota, e escreve o que ficou abaixo.

<skills>
### Conformidade com skills

- `outbound-campaigns:campanha-conexoes` — a rodada roda **pela skill**.
- `verification-before-completion`.
</skills>

<requirements>
- Rodada nova com uma das 3 ofertas do catálogo, escolhida pela dona; idioma e teto perguntados pela skill.
- Plano gratuito: tempo e créditos medidos; a meta de ≤ 30 min registrada como **ressalva** se não fechar (ela depende
  do plano pago).
- Nenhuma mensagem enviada e nenhuma campanha ativada sem um "sim" explícito da dona, em separado.
- Metas do PRD (§ Objetivos) medidas com número; as metas da nota comparadas pessoa a pessoa com a rodada `e57624d3`.
- LGPD de encerramento: Markdown só no bucket privado, com prazo — **90 dias + no máximo um período do cron**
  (`ob_cx_site_poll`, 1 h): o kick chama a edge só para purgar mesmo sem rodada (M2 do review da 4.0, `044d`); planilhas
  purgadas; nada de página em log.
- Custo do aprofundamento contra a meta de US$ 0,05 medido em **leitura nova** (créditos de 0,5 por página — a página
  servida do arquivo do provedor custa metade e não conta como medida), com o pior caso (2 chamadas do Sonnet) — a meta
  não fechou com folga na 4.0 (`INTEGRACAO-site-4-0.md`, Dívidas do README) e as alavancas são decisão da dona.
</requirements>

### Herdado do review da 3.0 (registrado em 21/10 — [`03_task_review.md`](03_task_review.md), seção "Tratamento")

- **Custo da decisão da home × a meta de US$ 0,01** (m1/m2): medir de novo com `ob_cx_site_calls.tokens_*` (entrada,
  saída, raciocínio) — o número do review está no `INTEGRACAO-site-3-0.md` (releitura).
- **m8 — evidência que não sustenta o valor:** ler texto a texto uma amostra das decisões (país por depoimento de cliente,
  regulado por sigla, aviso legal) e registrar a taxa.
- **A sonda `ob-cx-probe-site`** foi apagada pela dona em 21/10 (m13 resolvido).

### Herdado do review da 5.0 (registrado em 22/10 — [`05_task_review.md`](05_task_review.md), seção "Tratamento")

- **`saida_cortada` em 10 de 24 decisões da home** (integração da 5.0): o jev mandou 23 de 24 para `google/gemini-3.8-flash`,
  cujo raciocínio come o `MAX_TOKENS_IA` (5.000); 4 de 17 empresas ficaram sem decisão. Medir de novo na rede inteira e decidir
  (com a dona) o teto de saída ou o modelo.
- **Calibrar `ob_cx_site_parametros()` com o medido:** a home já está em 0,018 (review m4, CX-141); o `deep` estimado em 0,075
  contra 0,043–0,047 medidos — medir o pior caso (2 chamadas do Sonnet) antes de mexer.
- **O teto da rodada com a margem da reserva** (M2, CX-139): na rede inteira (~450 empresas com site) o plano soma estimativa +
  margem; acompanhar se alguma rodada para por `site_teto_insuficiente` (CX-138) e quantas leituras ficam `sem_saldo`.
- **`nao_cabe_no_poll`** (M3, CX-140): contar os jobs que fecham assim e os `sem_tempo_no_inicio` — o `Crawl-delay` e o robots
  lento de cada um dizem se o limite de 20 s do `Crawl-delay` precisa mudar.
- **A auditoria pelo `net._http_response` tem 6 h** (m2): a forma das respostas só se confere nesse prazo; depois, a chamada se
  prova em `function_edge_logs` (POST, status, duração). Ler as respostas dos polls **durante** a rodada.

### Herdado da 6.0 (registrado em 22/10 — [`INTEGRACAO-site-6-0.md`](INTEGRACAO-site-6-0.md); contratos CX-143–CX-153)

- **As metas da `038` medidas na amostra** (40 pessoas do piloto, 4 medidas): com a v3 + juiz v2 (vigente), 1 de 37 sem nota, M-a 3/3,
  M-b 14/14, M-d ok — mas **M-a com n = 3** (a rede tem só 3 decisores no setor e no porte pelo cadastro) e a nota **varia de uma
  medida para outra** (o Haiku 5.5 não aceita `temperature`: duas pessoas de influência cruzaram o corte de 70 de uma medida para
  outra, e o mesmo decisor passou e caiu na barreira). A 9.0 mede de novo na rede
  inteira e lê as justificativas texto a texto.
- **A leitura da indústria do cadastro na v3 não é estável** (1 de 4 "Software Development" fora dos setores); a v5 (a leitura fixa)
  perdeu o decisor mais aderente na barreira. A dona decide na 9.0 entre a v3, a v5 ou o setor calculado no SQL (saída sugerida). *(Atualizado pelo review: v3 × v5 foi empate e a vigente é a v6 — ver "Herdado do review da 6.0".)*
- **A copy**: 3 de 4 citaram o fato do site pelo trecho; 1 afirmou a paráfrase do fato (juntando trechos) e um lançamento de 2021 como
  novidade — ler cada texto da revisão 2 contra o objeto do site.
- **Custo medido**: site US$ 1,39 para 37 empresas (18 homes novas, 21 `deep` — o `deep` foi o maior gasto, US$ 0,73 de Sonnet); nota
  ~US$ 0,07 por 37 pessoas com a v3; copy US$ 0,024 por pessoa.

### Herdado do review da 6.0 (registrado em 22/10 — [`06_task_review.md`](06_task_review.md), seção "Tratamento"; contratos CX-154–CX-160)

- **O desenho da medida da nota (M3) — escrito ANTES de disparar**:
  - gravar a **regra de escolha** num pré-registro com hora, antes da 1ª chamada ("vale a versão que…");
  - candidatos: a **v6** (vigente, com o porte calculado) e, se existir até lá, a versão com o **setor do cadastro calculado no SQL**
    (a leitura de "Software Development" segue instável na v6). A v3 não é mais candidata: ela interpretava a faixa (M1);
  - **gente fora das 40** da amostra da 6.0, **2 amostras por pessoa**, e publicar a **variação dentro da mesma pessoa** (o Haiku 5.5 roda
    sem `temperature`; na 6.0, entre versões com o mesmo texto, uma pessoa variou 30 pontos). Conta: ~US$ 0,07 por 37 pessoas por amostra;
  - a **M-a com a redação decidida pela dona** — "setor" (a `038`) ou "setor e porte" (a techspec) — e com n suficiente: na rede do piloto
    há poucos decisores no setor e no porte, e a 9.0 pode precisar de outra conta.
- **Um caso de M-b com sinal** (m1): um cargo sem decisão em empresa que encaixa, com sinais fortes no perfil, para a dona decidir se o sinal
  pode promover acima de 70 (teto de 69 nas faixas abaixo da aprovação, ou não).
- **A regra do porte** (`ob_cx_porte_alcanca`, isolada): a dona confirma a da coordenação (a contagem decide quando existe; a faixa que
  encosta = "não dá para saber") ou troca pela variante do review (a faixa primeiro; a contagem só na faixa que encosta). Na amostra da 6.0
  a diferença foi uma pessoa (faixa 11-50, contagem 6). Medir quantas mudam de lado na rede inteira antes de ela decidir.
- **Ler cada copy contra o trecho e contra a DATA da página** (M2): o `fato_datado` só pega ano explícito com palavra de novidade; "a nova
  linha" sem ano, ou um anúncio antigo sem data no trecho, passam. Medir também a taxa de `copy_sem_lastro` e a da 3ª tentativa sem
  ganchos (na remedida: 1 de 4 sem texto, 1 de 4 escrita na 3ª).
- **Antes de começar**: as 5 rodadas de teste da 6.0 encerradas e as mensagens de teste apagadas (o bloco do `INTEGRACAO-site-6-0.md`) —
  senão as pessoas `copy_pronto` delas saem `ja_abordado_nesta_oferta`.

### Herdado do review da 7.0 (registrado em 22/10 — [`07_task_review.md`](07_task_review.md), seção "Tratamento"; contratos CX-161–CX-170)

- **A ida e volta da planilha na rede real** usa a edge `ob-cx-sheet` **v6**: as seis colunas do site e o **Porte** não vão ao banco na
  volta (CX-163, CX-167). A meta "aprovadas sem ajuste" da rodada real se lê junto com `nao_aplicadas` (que só deve trazer colunas que o
  dono de fato mexeu: cargo, empresa, indústria…).
- **Nenhuma migration que mude o texto** de `ob_cx_porte_planilha`/`ob_cx_pais_legivel`/`ob_cx_site_celulas` com revisão em voo é
  inofensiva para o banco — mas, pela v6, não muda mais a meta. Ajuste de texto que a dona pedir ao ler as células vira migration nova
  (com guarda de md5), não `UPDATE`.
- **O tempo na rede da dona** (811 pessoas, 482 empresas) fica em torno de 0,4–0,5 s por chamada (~0,85–1,3 ms por empresa + o laço por
  linha da revisão 2). A rede de 3.413 conexões não precisa ser testada para este critério.
- **Dois ramos que o dado real ainda não exerceu**: "Sim, pelo site aprofundado" (o "não" da home virado pelo deep) e "<oferta> (oferta
  desta análise): não encaixa" — se aparecerem, ler a célula; e, se surgir um "não" de confiança baixa cujo deep não aconteceu
  (`crawl_delay_alto` etc.), decidir com a dona se a célula diz isso (hoje 0 casos no cache).
- **LGPD da ida e volta** (m5 do review da 7.0): a planilha passa pela conversa em base64 (transcrito) e fica na lixeira do Drive até
  ser esvaziada; usar a rodada com menos gente e registrar as cópias e quando cada uma some, como no
  [`INTEGRACAO-site-7-0.md`](INTEGRACAO-site-7-0.md) §5.
- **Dívida aceita** (README): o "Bom alvo" conta aderência de qualquer versão da oferta, e "Ofertas que encaixam" filtra pela versão —
  0 casos no cache de hoje.

### Herdado da 8.0 e do review dela (registrado em 26/10 — [`08_task_review.md`](08_task_review.md), seção "Tratamento"; contratos CX-171–CX-184)

- **A skill que roda a 9.0 é a 0.7.1 com o tratamento do review** — só depois do commit, do PR e do **merge pela dona** e do
  `/plugin marketplace update` (decisão 16). A `054` entrou no commit `1a31645` antes de aplicada; o arquivo = o aplicado (md5
  `0012c107…`). Até lá, o time está na 0.7.0, que **não** roda em rede real.
- **O caminho do teto é o primeiro caminho real**: a rede inteira da dona tem ~US$ 30 de sites (plano da sessão real: US$ 30,06) contra o
  teto padrão de US$ 15 — o `TETO-NAO-CABE` aparece logo. É a primeira vez que uma das duas saídas (e talvez o `SITE-TETO`, o
  `ob_cx_site_cancel` e o religar) roda numa conversa: registrar qual a dona escolheu e por quê. O texto já diz que **sem o site lido
  ninguém é cortado como concorrente** e sugere a análise nova com teto maior (CX-181); e que **a nota e as mensagens não param no
  teto** (CX-180).
- **O tempo da leitura dos sites, medido sem kicks da conversa**: a fila **para entre as tentativas** e só o cron `35 * * * *` a acorda
  (CX-182). Na sessão real, os kicks da skill fizeram a leitura acabar em 22 min — sem eles, ~82. Medir como o dono vive: sair e voltar.
  Se a dona decidir pelo despertador no motor (abaixo), medir de novo.
- **`saida_cortada` da IA da home**: 15 de 39 chamadas na sessão real (38%; US$ 0,38 dos US$ 0,86), 42% na 5.0 — calibrar
  `MAX_TOKENS_IA`/o raciocínio do roteador; os 4 de 29 lotes do `/scrape/batch` que não deram ok entram na mesma conta.
- **Limpeza antes de começar**: a análise de teste **`5ff0afc0-06c9-461d-a123-bfb5e25488e9`** (`triada`; 775 itens `removido` com
  `fora_da_amostra_8_5`, recortados por `UPDATE` **sem evento** — não deve seguir) entra no bloco de encerramento que a sessão principal
  roda com a autorização da dona, junto das rodadas de teste da 6.0 e da `70d52cec`. Os 2 arquivos da `46d046ef` no Storage somem na
  purga de **28/10 07:45 UTC** (registro no [`INTEGRACAO-site-8-0.md`](INTEGRACAO-site-8-0.md)).
- **Perguntas para a dona** (cada uma muda motor, não texto):
  - **A IA sob o teto?** Hoje a nota, o juiz, o cartão de voz e as mensagens não param no teto (CX-49); pôr sob o teto é mudar as
    claims da nota e da copy (M1 do review).
  - **O motor deve acordar a fila do site sozinho?** Ex.: o cron do site mais frequente enquanto houver análise lendo, ou o kick que se
    agenda para a hora da próxima tentativa — hoje depende de alguém voltar à conversa (M3).
  - **O piso de confiança do corte de concorrente** e o que fazer quando o dono discorda de um corte — hoje ele **não volta pela
    planilha** e a skill só anota (m3).
  - **O dono escrever a mensagem de quem ficou `copy_sem_lastro`** — levada a ela em 26/10 pela sessão principal, com a recomendação
    "aceitar o texto que ela escrever"; exige mudar o `ob_cx_apply_copy_review` (viva, CX-59) (m4).
  - **O nome de quem disse "sim" no `start`** — o evento `enriquecimento_autorizado` (a autorização da leitura dos sites) leva o autor
    fixo `ob-cx-enrich`; um campo `autor` no `start` é mudança numa edge viva (m11).

## Subtarefas

- [ ] 9.1 Conferir o terreno: créditos do mês, catálogo, rodadas abertas, cron do site.
- [ ] 9.2 Rodar a análise pela skill até a planilha 1, registrando cada "sim".
- [ ] 9.3 Medir as metas do PRD e as da nota; ler texto a texto uma amostra de decisões, resumos e justificativas.
- [ ] 9.4 Registro em `VALIDACAO-site.md`, com as ressalvas; achados que viram dívida no `README.md`.
- [ ] 9.5 Decidir com a dona: plano pago e o próximo passo (a edge da sonda já foi apagada em 21/10).

## Detalhes de implementação

`techspec.md` § "Abordagem de testes → Testes E2E" e § "Riscos conhecidos"; o modelo é a 9.0 de
`prd-campanha-conexoes` (`PILOTO-conexoes.md`).

## Critérios de sucesso

- ≥ 85% das empresas com site lido; 100% das afirmações com evidência; custo ≤ US$ 0,01 (home) e ≤ US$ 0,05
  (aprofundamento) por empresa.
- 0 pessoas cortadas por "não é bom alvo"; concorrentes cortados com o motivo.
- As metas da nota (≥ 70% dos decisores-alvo com nota ≥ 70; ≥ 90% dos sem decisão abaixo de 50; `nota_sem_lastro`
  ≤ 30%), ou a ressalva escrita com o número.

## Testes da tarefa

- [ ] Testes unitários — rerrodar as suítes das tarefas 1.0–8.0, do arquivo, com o md5 conferido em `query_logs`.
- [ ] Testes de integração — a rodada inteira na infraestrutura real.
- [ ] Testes E2E — a própria rodada pela skill.

## Arquivos relevantes

- `prd.md`, `techspec.md`, `sonda.md`, `../../PILOTO-conexoes.md` (o modelo)
- **Criados:** `VALIDACAO-site.md`
