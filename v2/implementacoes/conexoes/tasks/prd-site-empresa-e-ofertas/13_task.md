# Tarefa 13.0: Validação na rede da dona e com alguém do time (Windows e Mac)

> **Era a 9.0 até a revisão de 26/10** ("Rodada de validação no plano gratuito"). A revisão aprovada pela dona
> ([`revisao-leitura-local.md`](revisao-leitura-local.md)) levou a leitura do site para o computador de quem roda a skill,
> e a validação passou a ser a última tarefa. O texto foi reescrito: o que a revisão apagou está marcado como
> **obsoleto**, com o motivo; o resto segue valendo.

## Visão geral

A prova de que a sistemática funciona com a leitura do site no computador. Uma rodada pela skill **0.8.0**, na rede da
dona e no computador dela (Windows), de ponta a ponta até a planilha 1: oferta do catálogo novo, leitura dos perfis
reaproveitada, leitura dos sites pelo leitor local, triagem com concorrente, nota nova e planilha com as colunas do site.
Se a dona quiser, a rodada segue até as mensagens, sem ativar nada.

A tarefa mede as metas do PRD (revistas em 26/10) e as metas pré-registradas da nota, e compara as decisões locais com
as **76 leituras da nuvem** que estão no cache. Depois, **instala e roda no computador de uma pessoa não técnica do time,
com a conta dela, no Windows e no Mac** (decisão I e a resposta da dona sobre os dois sistemas). Fecha com os gestos da
dona que apagam a nuvem e, **só então**, com o aviso ao time da 0.8.0 (decisão D).

<skills>
### Conformidade com skills

- `outbound-campaigns:campanha-conexoes` — a rodada roda **pela skill**, inclusive a instalação do leitor.
- `outbound-campaigns:motor-outbound-base` (`como-falar-com-usuario.md`) — o que a pessoa do time ouve.
- `verification-before-completion`.
</skills>

<requirements>
- Rodada nova com uma das 3 ofertas do catálogo, escolhida pela dona; idioma e teto (agora **só dos perfis** — decisão
  E) perguntados pela skill.
- A leitura do site pelo leitor local que a **própria skill instalou e conferiu**, no computador da dona.
- Nenhuma mensagem enviada e nenhuma campanha ativada sem um "sim" explícito da dona, em separado.
- Metas do PRD (§ Objetivos, revistas em 26/10) medidas com número; as metas da nota comparadas pessoa a pessoa com a
  rodada `e57624d3`.
- **Custo do site em dinheiro = US$ 0**; a **cota do Claude por empresa** (home e aprofundamento, em equivalente de API) e
  o **tempo** medidos — e se a cota da assinatura aguentou a rede inteira.
- **A comparação com a nuvem:** as decisões locais contra as 76 leituras da nuvem do cache (concordância de bom alvo,
  concorrente e setor), com a regra escrita antes de reler.
- **Alguém do time, não técnico, no Windows e no Mac**, com a conta dela: a skill instala o leitor e roda uma análise sem
  ajuda técnica (o que ela precisou fica registrado).
- LGPD de encerramento: nenhum texto de página em computador nenhum depois da leitura (a pasta temporária vazia nos
  computadores usados), nada no bucket `cx-sites`, nada de página em log ou no estado local do leitor; planilhas
  purgadas.
- A nuvem apagada pela dona (edge `ob-cx-site`, bucket `cx-sites`, `CRAWL4AI_API_KEY`) **depois** da validação, e o
  aviso ao time da 0.8.0 **só depois disso**.
</requirements>

### Obsoletos pela revisão de 26/10 (o que a antiga 9.0 pedia e não vale mais)

- **"No plano gratuito"; créditos do mês; o 402 de crédito esgotado** — a leitura não usa mais o crawl4ai Cloud
  (decisões A e C). O que para a leitura por configuração agora é a cota do Claude, o login ou o leitor quebrado.
- **A meta de ≤ US$ 0,01 por empresa na home e ≤ US$ 0,05 no aprofundamento** (com o pior caso de 2 chamadas do Sonnet
  e as alavancas de custo da 4.0) — o site não custa dinheiro; mede-se a cota (PRD, Objetivos revistos).
- **A `saida_cortada` do jev** (10 de 24 na 5.0, 15 de 39 na 8.0, o `MAX_TOKENS_IA`) — o jev saiu. No lugar, medir a taxa
  de resposta do `claude -p` fora do esquema e sem lastro.
- **A auditoria dos polls pelo `net._http_response`** (que guarda só 6 h) — o leitor local não passa pelo `pg_net`. A
  prova é `ob_cx_site_calls`, o estado da rodada e o estado local do leitor.
- **A 9.5 antiga, "decidir o plano pago"** — não há mais plano a decidir.
- **"O motor deve acordar a fila do site sozinho?"** (pergunta da 8.0) — quem acorda a fila é o leitor local (decisão G).
- **O presumido** (a reserva de um claim vencido que nunca se liquidava) — a reserva em dinheiro do site saiu na 11.0;
  não há o que presumir.
- **O Markdown no bucket privado com prazo de 90 dias + 1 período do cron** — o texto não é guardado (decisão F); o
  bucket foi esvaziado na 10.0 e o cron saiu na 9.0.
- **O teto da rodada com a margem da reserva do site** (`sem_saldo`, `site_teto_insuficiente`, `SITE-TETO`, o caminho
  dos ~US$ 30 de sites contra o teto padrão de US$ 15) — o site saiu do teto (11.0). O `TETO-NAO-CABE` só aparece pelos
  perfis.
- **O tempo medido "sem os kicks da conversa"** — não há mais kick nem cron. O tempo agora se mede com a conversa
  **fechada** (decisão G).
- **"A skill que roda a 9.0 é a 0.7.1"** — roda a 0.8.0; a 0.7.1 não foi anunciada ao time (decisão D).

### Herdado da prova de 26/10 ([`revisao-leitura-local.md`](revisao-leitura-local.md) §3)

- **A estimativa a confirmar:** ~15–20 s por home e ~70 s por aprofundamento; com 4 empresas em paralelo, **~1h30 na 1ª
  leitura** de ~450 empresas e quase nada nas seguintes. **Cota com o Sonnet nas duas:** ~US$ 35–50 equivalentes na 1ª
  leitura de uma rede como a da dona (com o Haiku na home, ~US$ 15). Na nuvem, a mesma rede custaria ~US$ 16 em dinheiro.
- **Sonnet × Haiku na home:** o Sonnet concordou com a nuvem nas 3 homes da prova; o Haiku **mudou de ideia na Softplan**
  entre duas chamadas iguais. Se a cota apertar, a troca da home para o Haiku volta à dona **com o número medido aqui**
  (decisão B).
- **O resumo local da Softplan foi diferente do resumo da nuvem de 21/10** (legado e agentes "média" na nuvem; local:
  staff augmentation "média", agentes "nenhuma", legado caiu na conferência; 3 ganchos conferidos contra 4): a comparação
  com a nuvem é desta tarefa.

### Herdado do review da 3.0 (registrado em 21/10 — [`03_task_review.md`](03_task_review.md), seção "Tratamento")

- ~~**Custo da decisão da home × a meta de US$ 0,01** (m1/m2): medir de novo com `ob_cx_site_calls.tokens_*`.~~
  **Obsoleto** (a meta saiu). Os tokens continuam gravados: servem para medir a cota.
- **m8 — evidência que não sustenta o valor:** ler texto a texto uma amostra das decisões (país por depoimento de cliente,
  regulado por sigla, aviso legal) e registrar a taxa. **Vale** — agora com as decisões do Claude.
- **A sonda `ob-cx-probe-site`** foi apagada pela dona em 21/10 (m13 resolvido).

### Herdado do review da 5.0 (registrado em 22/10 — [`05_task_review.md`](05_task_review.md), seção "Tratamento")

- ~~**`saida_cortada` em 10 de 24 decisões da home**~~ — **obsoleto** (o jev saiu; ver acima).
- **Calibrar `ob_cx_site_parametros()` com o medido** — feito na 11.0 com as medidas da 9.0 e da 10.0. **Aqui:** conferir
  os parâmetros contra a rede inteira e registrar a diferença.
- ~~**O teto da rodada com a margem da reserva** (M2, CX-139)~~ — **obsoleto** (o site saiu do teto).
- **`nao_cabe_no_poll`** (M3, CX-140): contar os jobs que fecham assim e os `sem_tempo_no_inicio` no leitor local — o
  orçamento de tempo de cada `poll` continua no código. **Vale.**
- ~~**A auditoria pelo `net._http_response` tem 6 h**~~ — **obsoleto** (o leitor não usa o `pg_net`).

### Herdado da 6.0 (registrado em 22/10 — [`INTEGRACAO-site-6-0.md`](INTEGRACAO-site-6-0.md); contratos CX-143–CX-153)

- **As metas da `038` medidas na amostra** (40 pessoas do piloto, 4 medidas): com a v3 + juiz v2, 1 de 37 sem nota, M-a
  3/3, M-b 14/14, M-d ok — mas **M-a com n = 3** e a nota **varia de uma medida para outra** (o Haiku 5.5 não aceita
  `temperature`). Medir de novo na rede inteira e ler as justificativas texto a texto. **Vale** (a nota não muda nesta
  revisão).
- **A leitura da indústria do cadastro não é estável** (1 de 4 "Software Development" fora dos setores). *(Atualizado pelo
  review: v3 × v5 foi empate e a vigente é a v6 — ver "Herdado do review da 6.0".)* **Vale.**
- **A copy**: 3 de 4 citaram o fato do site pelo trecho; 1 afirmou a paráfrase do fato e um lançamento de 2021 como
  novidade — ler cada texto da revisão 2 contra o objeto do site. **Vale.**
- **Custo medido na 6.0** (site US$ 1,39 para 37 empresas; nota ~US$ 0,07 por 37 pessoas; copy US$ 0,024 por pessoa) —
  **registro**: o site agora custa US$ 0 em dinheiro; a nota e a copy seguem pelo OpenRouter e são medidas de novo.

### Herdado do review da 6.0 (registrado em 22/10 — [`06_task_review.md`](06_task_review.md), seção "Tratamento"; contratos CX-154–CX-160)

Tudo **vale** (a nota e a copy não mudam nesta revisão):

- **O desenho da medida da nota (M3) — escrito ANTES de disparar**:
  - gravar a **regra de escolha** num pré-registro com hora, antes da 1ª chamada ("vale a versão que…");
  - candidatos: a **v6** (vigente, com o porte calculado) e, se existir até lá, a versão com o **setor do cadastro
    calculado no SQL** (a leitura de "Software Development" segue instável na v6). A v3 não é mais candidata: ela
    interpretava a faixa (M1);
  - **gente fora das 40** da amostra da 6.0, **2 amostras por pessoa**, e publicar a **variação dentro da mesma pessoa** (o
    Haiku 5.5 roda sem `temperature`; na 6.0, entre versões com o mesmo texto, uma pessoa variou 30 pontos). Conta: ~US$
    0,07 por 37 pessoas por amostra;
  - a **M-a com a redação decidida pela dona** — "setor" (a `038`) ou "setor e porte" (a techspec) — e com n suficiente;
    a validação pode precisar de outra conta.
- **Um caso de M-b com sinal** (m1): um cargo sem decisão em empresa que encaixa, com sinais fortes no perfil, para a
  dona decidir se o sinal pode promover acima de 70.
- **A regra do porte** (`ob_cx_porte_alcanca`, isolada): a dona confirma a da coordenação (a contagem decide quando
  existe; a faixa que encosta = "não dá para saber") ou troca pela variante do review (a faixa primeiro; a contagem só na
  faixa que encosta). Na amostra da 6.0 a diferença foi uma pessoa (faixa 11-50, contagem 6). Medir quantas mudam de lado
  na rede inteira antes de ela decidir.
- **Ler cada copy contra o trecho e contra a DATA da página** (M2); medir a taxa de `copy_sem_lastro` e a da 3ª tentativa
  sem ganchos.
- **Antes de começar**: as 5 rodadas de teste da 6.0 encerradas e as mensagens de teste apagadas (o bloco do
  `INTEGRACAO-site-6-0.md`) — senão as pessoas `copy_pronto` delas saem `ja_abordado_nesta_oferta`.

### Herdado do review da 7.0 (registrado em 22/10 — [`07_task_review.md`](07_task_review.md), seção "Tratamento"; contratos CX-161–CX-170)

Tudo **vale** (a planilha não muda nesta revisão):

- **A ida e volta da planilha na rede real** usa a edge `ob-cx-sheet` (v7 desde a 8.0): as seis colunas do site e o
  **Porte** não vão ao banco na volta (CX-163, CX-167). A meta "aprovadas sem ajuste" se lê junto com `nao_aplicadas`.
- **Ajuste de texto que a dona pedir ao ler as células** vira migration nova (com guarda de md5), não `UPDATE`.
- **O tempo da planilha** na rede da dona fica em torno de 0,4–0,5 s por chamada.
- **Dois ramos que o dado real ainda não exerceu**: "Sim, pelo site aprofundado" e "<oferta> (oferta desta análise): não
  encaixa" — se aparecerem, ler a célula; e, se surgir um "não" de confiança baixa cujo deep não aconteceu, decidir com
  a dona o que a célula diz.
- **LGPD da ida e volta** (m5): a planilha passa pela conversa em base64 e fica na lixeira do Drive até ser esvaziada;
  usar a rodada com menos gente e registrar as cópias e quando cada uma some, como no
  [`INTEGRACAO-site-7-0.md`](INTEGRACAO-site-7-0.md) §5.
- **Dívida aceita** (README): o "Bom alvo" conta aderência de qualquer versão da oferta, e "Ofertas que encaixam" filtra
  pela versão.

### Herdado da 8.0 e do review dela (registrado em 26/10 — [`08_task_review.md`](08_task_review.md), seção "Tratamento"; contratos CX-171–CX-184)

- ~~**A skill que roda a 9.0 é a 0.7.1**~~ — **obsoleto** (roda a 0.8.0; decisão D).
- ~~**O caminho do teto como primeiro caminho real** (~US$ 30 de sites contra o teto de US$ 15)~~ — **obsoleto** (o site
  saiu do teto). **Vale:** se o `TETO-NAO-CABE` aparecer pelos perfis, registrar qual das duas saídas a dona escolheu e por
  quê; e que **a nota e as mensagens não param no teto** (CX-180).
- ~~**O tempo medido sem kicks da conversa**~~ — **obsoleto** (sem kick nem cron). **No lugar:** medir como o dono vive
  agora — dar o "sim", **fechar a conversa**, voltar depois; a skill confere e religa o leitor se ele parou.
- ~~**`saida_cortada` da IA da home** (15 de 39 na sessão real)~~ — **obsoleto**.
- **Limpeza antes de começar** — **vale**: a análise de teste **`5ff0afc0-06c9-461d-a123-bfb5e25488e9`** (`triada`; 775 itens
  `removido` com `fora_da_amostra_8_5`, recortados por `UPDATE` **sem evento** — não deve seguir) entra no bloco de
  encerramento que a sessão principal roda com a autorização da dona, junto das rodadas de teste da 6.0, da `70d52cec` e
  das rodadas de teste da 9.0 à 12.0 que ainda estiverem abertas. *(Mudou: os 2 arquivos da `46d046ef` no Storage iam
  sumir na purga do cron de 28/10 07:45 UTC; o cron saiu na 9.0, e o bucket foi esvaziado na 10.0 — conferir que estão
  fora.)*
- **Perguntas para a dona** (cada uma muda motor, não texto):
  - **A IA sob o teto?** Hoje a nota, o juiz, o cartão de voz e as mensagens não param no teto (CX-49). **Vale.**
  - ~~**O motor deve acordar a fila do site sozinho?**~~ — **obsoleto** (decisão G: quem acorda é o leitor local).
  - **O piso de confiança do corte de concorrente** e o que fazer quando o dono discorda de um corte (ele **não volta pela
    planilha**). **Vale.**
  - **O dono escrever a mensagem de quem ficou `copy_sem_lastro`** (recomendação levada em 26/10: aceitar o texto que ela
    escrever; exige mudar o `ob_cx_apply_copy_review`, viva, CX-59). **Vale.**
  - **O nome de quem disse "sim" no `start`** (o evento `enriquecimento_autorizado` leva o autor fixo `ob-cx-enrich`). **Vale.**

### Herdado das tarefas 9.0–12.0 (a revisão de 26/10)

- **9.0:** a nuvem desligada (410 + cron fora) com o "sim" da dona; os motivos novos de configuração; um leitor por
  análise; a conferência de IP; o JavaScript calibrado; o registro em `INTEGRACAO-site-9-0.md`.
- **10.0:** o deep local calibrado (tempo e texto por página); o texto apagado ao gravar; o bucket vazio e os prefixos
  zerados; `INTEGRACAO-site-10-0.md`.
- **11.0:** o plano da etapa 5 em tempo e cota; o teto só dos perfis; o retomar com a causa nova; os parâmetros
  recalibrados; `INTEGRACAO-site-11-0.md`.
- **12.0:** o instalador (Windows e Mac) e a conferência; o leitor como processo próprio; a sessão real com a conversa
  fechada no meio; a publicação da 0.8.0 (merge pela dona) **sem aviso ao time**; `INTEGRACAO-site-12-0.md`.

## Subtarefas

- [ ] 13.1 Conferir o terreno: as rodadas de teste encerradas (o bloco da sessão principal, com o "sim" da dona); a nuvem
  desligada (a edge responde 410, o cron fora); o bucket vazio; o catálogo; a skill 0.8.0 publicada e o leitor instalado
  pela skill no computador da dona.
- [ ] 13.2 Pré-registro, com hora e antes da 1ª chamada: a regra de escolha da nota (M3), a regra da comparação com a
  nuvem (quais campos e o que conta como concordar) e as metas.
- [ ] 13.3 Guardar os campos de comparação das **76 leituras da nuvem** — só os códigos (bom alvo, motivo, confiança,
  concorrente, setor, potencial cliente), sem trecho — e relê-las no leitor local (`ob_cx_site_reler`). Sem isso, a
  rodada reaproveitaria o cache da nuvem por 90 dias e não haveria o que comparar.
- [ ] 13.4 Rodar a análise pela skill até a planilha 1, no computador da dona, registrando cada "sim"; **fechar a
  conversa durante a leitura dos sites** e voltar (a skill confere e religa o leitor se ele parou).
- [ ] 13.5 Medir as metas do PRD e as da nota; o tempo e a cota por empresa; a comparação com as 76; ler texto a texto uma
  amostra de decisões, resumos, justificativas e mensagens.
- [ ] 13.6 Alguém do time, não técnico, **no Windows e no Mac**, com a conta dela: a skill instala o leitor e roda uma
  análise. Registrar o tempo da instalação, os erros, as perguntas que a pessoa fez e a cota no plano dela. **Pergunta
  para a dona antes de começar:** que rede essa pessoa analisa — a dela, se a conta do LinkedIn dela estiver conectada,
  ou uma amostra da rede de uma conta que já está — e quem é a pessoa em cada sistema.
- [ ] 13.7 Registro em `VALIDACAO-site.md`, com as ressalvas; achados que viram dívida no `README.md`.
- [ ] 13.8 Decidir com a dona as perguntas abertas (a IA sob o teto, o piso do concorrente, o `copy_sem_lastro`, o autor
  do "sim") e as que esta validação medir (o Haiku na home, se a cota apertou; a referência de tempo, se não fechou).
- [ ] 13.9 Aposentar a nuvem — gestos da dona, pelo painel: apagar a edge `ob-cx-site`, o bucket `cx-sites` e a
  `CRAWL4AI_API_KEY`. Conferir pela lista de edges, de buckets e de segredos; atualizar `CREDENCIAIS.md`, `INDEX.md` (só
  as linhas desta feature) e o README. **Só então** avisar o time da 0.8.0.

## Detalhes de implementação

`techspec.md` § "Abordagem de testes → Testes E2E" e § "Riscos conhecidos" (os riscos novos da revisão); a revisão
[`revisao-leitura-local.md`](revisao-leitura-local.md) §3 (os números da prova) e §5 (as decisões A–I); o modelo é a 9.0
de `prd-campanha-conexoes` (`PILOTO-conexoes.md`).

## Critérios de sucesso

- ≥ 85% das empresas com site lido; 100% das afirmações com evidência; **custo do site em dinheiro = US$ 0**; a cota por
  empresa (home e aprofundamento) e o tempo medidos. A referência de ≤ 30 min a mais fica como ressalva com o número se
  não fechar.
- A concordância com as 76 leituras da nuvem medida pela regra pré-registrada, com as divergências lidas caso a caso.
- 0 pessoas cortadas por "não é bom alvo"; concorrentes cortados com o motivo.
- As metas da nota (≥ 70% dos decisores-alvo com nota ≥ 70; ≥ 90% dos sem decisão abaixo de 50; `nota_sem_lastro`
  ≤ 30%), ou a ressalva escrita com o número.
- Uma pessoa não técnica do time instalou e rodou pela skill **no Windows e no Mac**, com a conta dela; o que ela
  precisou de ajuda está registrado.
- Nenhum texto de página nos computadores usados depois da leitura, no bucket ou em log.
- A nuvem apagada pelos gestos da dona, e o time avisado da 0.8.0 só depois.

## Testes da tarefa

- [ ] Testes unitários — rerrodar as suítes das tarefas 1.0–12.0, do arquivo, com o md5 conferido em `query_logs` (SQL) e
  os mutantes (Node).
- [ ] Testes de integração — a rodada inteira na infraestrutura real, com o leitor no computador da dona.
- [ ] Testes E2E — a própria rodada pela skill, e a da pessoa do time no Windows e no Mac.

## Arquivos relevantes

- `prd.md`, `techspec.md`, [`revisao-leitura-local.md`](revisao-leitura-local.md), `sonda.md`, `../../PILOTO-conexoes.md`
  (o modelo)
- `INTEGRACAO-site-9-0.md` … `INTEGRACAO-site-12-0.md` (criados pelas tarefas da revisão)
- **Criados:** `VALIDACAO-site.md`
