# Integração da 6.0 — a nota e a mensagem usando o site (22/10/2026, 17:40 – 18:25 UTC; o tratamento do review, 19:20 – 20:00 UTC)

Registro da **6.6**: a amostra paga que mede o prompt da nota reescrito (RF-18) contra as metas pré-registradas da `038`, com o
site das empresas na pessoa (`049`), e uma amostra pequena de copy com os ganchos (RF-20). Decisões da dona (16 do `tasks.md`):
~40 pessoas do piloto, oferta de legado, até 3 ajustes, teto de US$ 3 no total, metas que não fecharem viram ressalva.

**LGPD:** pessoas só pelos 8 primeiros caracteres do **id do item no piloto** (`e57624d3`); nenhum nome, nenhuma URL de perfil. Os
cargos e as indústrias aparecem como estão no cadastro (é o que a régua lê); os textos da copy não são transcritos (têm o primeiro
nome de quem recebe) — vão descritos. As respostas da edge foram lidas em `net._http_response` só em forma e contadores, salvo as
justificativas e as mensagens, lidas **texto a texto** porque é isso que a meta M-d e o RF-20 pedem.

## Terreno

- Conta `br` da dona (`WFlzk3F2QFi2V9_nfDJyLA`), oferta **`modernizacao-de-legado` v3** (formato 2), pt-BR, teto US$ 3, corte 70.
  ⚠️ O piloto pontuou contra a **v1 da oferta (formato 1)** e o prompt `ob_cx_score_v1`: a comparação pareada mede **regra +
  formato da oferta + site**, não só o texto do prompt.
- **40 pessoas copiadas do piloto** (fixture como nas integrações da 5.0: itens inseridos, fase `listada`, evento `rede_listada` com
  `fixture: true`), escolhidas para cobrir as três famílias das metas — todos os 11 cargos de decisão em tecnologia que o piloto
  pontuou ou barrou (menos 1 de empresa concorrente já lida), 9 de influência, 14 da lista da M-b e 6 outros; 12 delas saíram **sem
  nota** no piloto. A rede da dona é sobretudo de marketing e vendas: **só 3** pessoas da rede inteira são decisor em empresa no setor
  e no porte da oferta pelo cadastro.
- **Rótulos pré-registrados** (`preregistro.json` no scratchpad da sessão, gravado às 17:40, **antes** de qualquer nota): `D_in` =
  cargo de `cargos_decidem` + empresa no setor (indústria do cadastro) e no porte do mercado (3: `dc6f81f6`, `0ebc575f`, `3d97a40a`);
  `D_fora` (4) e `D_amb` (3, porte 2-10 contra mínimo 10); `I` (9); `S` = a lista da M-b (14: analistas, estágio, RH, talent, account
  manager); `O` (7).
- Quatro rodadas de teste, uma por medida, com as **mesmas 40 pessoas**: `70d52cec` (medida 1), `1582a91a` (medida 2 + a copy),
  `c228c39f` (medida 3), `500406c5` (medida 4). Da 2ª em diante, o "sim" com tudo reaproveitado (o site já lido) — **US$ 0** de site.

## A leitura do site (medida 1, rodada `70d52cec`)

`ob-cx-enrich start` simulado e gravado (17:41, 40 perfis e 37 empresas reaproveitados, Apify **US$ 0**; plano do site: 18 a ler, 19
reaproveitadas, US$ 0,885 de pior caso), e o kick à mão às 17:41:37 (sem esperar o 35). A cadeia andou sozinha até 17:51 (19 polls); um
`deep` (`sem_tempo` com tentativa paga) voltou depois do recuo com um kick às 17:54. **Pendência zero às 17:55.**

| | n |
|---|---|
| empresas da rodada | 37 com site no cadastro (+1 sem linha de cadastro) |
| homes lidas agora / reaproveitadas | 18 / 19 |
| `lido` com decisão, bom alvo final `sim` | 31 (18 do cache + 12 lidas agora + 1 sem resumo) |
| concorrentes (cortados na triagem) | 3 |
| `lido` sem decisão · `sem_conteudo` · `robots_inalcancavel` | 1 · 1 · 1 |
| `deep` feitos | **21** (os 7 aprofundamentos que o cache devia — `aprofundar` sem resumo — mais os das homes novas) |
| `deep` por **versão de oferta** (decisão 16) | 0 — os resumos do cache já eram da v3 (o caminho está provado na suíte `049`, casos 08–09) |

Triagem (simulada e gravada): 37 aprovados, 3 cortados `empresa_concorrente`. Custo do site, de `ob_cx_site_calls`:

| Fonte | US$ |
|---|---|
| `crawl4ai_scrape` + `crawl4ai_batch` + `crawl4ai_robots` (~176 créditos) | 0,0158 + 0,1593 + 0,0006 |
| `openrouter_site_home` (jev) | 0,4759 |
| `openrouter_site_deep` (Sonnet 5.5) | 0,7347 |
| **Total do site** | **1,3863** |

O objeto do site na pessoa (`ob_cx_pessoa` com a oferta da rodada): 36 das 40 com `empresa.site`, 29 com `empresa.mercado`, **33
pessoas (31 empresas) com ganchos e 6 com a aderência afirmada** (3 `baixa`, 2 `media`, 1 `nenhuma`; as outras com `nao_da_para_saber`
para legado ou sem resumo). *(Corrigido no review — m4: a 1ª versão deste registro dizia "12 e 4", contado antes do fim dos `deep`.)*

## A nota — quatro medidas

| Medida | Rodada | Prompts | Sem nota (M-c) | M-a: `D_in` ≥ 70 | M-b: `S` < 50 | M-d | US$ |
|---|---|---|---|---|---|---|---|
| piloto | `e57624d3` | v1 / juiz v1, oferta v1 | 12 de 40 (30%) | 0 de 3 | 9 de 14 (5 sem nota) | — (a `038`: "o perfil não mostra…") | — |
| 1 | `70d52cec` | **v2** / juiz v1 (`048`) | **28 de 37 (76%)** | 0 de 3 (os 3 sem nota) | 5 de 14 (9 sem nota) | ok | 0,1570 |
| 2 | `1582a91a` | **v3 / juiz v2** (`048b`, ajuste 1) | **1 de 37 (2,7%)** | **3 de 3** | **14 de 14** | **ok** | 0,0687 |
| 3 | `c228c39f` | v4 / juiz v2 (`048c`, ajuste 2) | 3 de 37 (8,1%) | 2 de 3 (1 sem nota) | 14 de 14 | ok | 0,0825 |
| 4 | `500406c5` | v5 / juiz v2 (`048d`, ajuste 3) | 2 de 37 (5,4%) | 2 de 3 (1 sem nota) | 14 de 14 | ok | 0,0827 |

**A v3 + juiz v2 ficou como vigente PROVISÓRIA** (`048e`, só o ponteiro), e **v3 × v5 é um EMPATE** (review M3): o Haiku 5.5 roda sem
`temperature`, cada pessoa teve **uma** amostra por versão, a M-a com n = 3 é decidida por uma pessoa, e entre versões com o **mesmo**
texto de regra (v2 = v3, v4 = v5) duas pessoas cruzaram o corte e uma variou 30 pontos — não dá para separar o texto do acaso. Pela
redação literal da `038` (decisores "no setor", sem porte), as três versões passariam. A v4 e a v5 leram a indústria do cadastro de um jeito
só, mas o decisor de seguros (`dc6f81f6`) saiu sem nota nas duas (seis recusas da barreira), contra 88 na v3 — o que também pode ser acaso
com três tentativas. **Desde o review vale a v6** (a v3 com o porte calculado no banco, abaixo); a escolha de verdade é desenho da 9.0:
regra de escolha escrita **antes**, gente fora destas 40, **2 amostras por pessoa** e a variação dentro da pessoa publicada.

**O que mudou de uma medida para outra:**

1. **v2 → ajuste 1 (v3 + juiz v2).** A regra funcionou onde a nota saiu (decisor ou gerente de engenharia em empresa que encaixa:
   72–78; analista, talent ou dev: 35–45), mas a barreira recusou quase tudo: em 100 chamadas, **55 do juiz**, 22 de "mais de uma
   frase", 9 de termo sem lastro, 3 de evidência sem lastro. O juiz v1 não conhece a oferta e lista "poder de decisão" entre o que
   tem de estar nos dados — e a v2 manda dizer se o cargo **decide** a compra. O juiz v2 separa **fato** (tem de estar nos dados) de
   **avaliação** contra a oferta ("o cargo decide a compra", "o setor está entre os da oferta", "o porte alcança o mínimo"); a v3 pede
   UMA frase sem ponto no meio, até 200 caracteres, fatos com as palavras da pessoa e avaliação com as da oferta, o setor em minúscula
   e o campo da evidência pelo lugar de onde o valor saiu. Resultado: 36 de 37 com nota em 42 chamadas.
2. **ajuste 2 (v4).** A leitura texto a texto da v3 achou a mesma indústria lida como setores diferentes: "Software Development" ficou
   "fora dos setores" para um gerente de engenharia (`d14f8220`, 72 na medida 1 → 40) e "software de produto" para outros três;
   "Artificial Intelligence" e "Information Services" fora sem critério. A v4 acrescenta "COMO LER A INDÚSTRIA DO CADASTRO" (as
   indústrias do LinkedIn mais comuns em cada um dos 16 setores de `ob_cx_setores()`). O gerente voltou a 72 — mas 3 sem nota.
3. **ajuste 3 (v5).** Das 14 recusas da v4, 8 foram `termo_sem_lastro`: o bloco põe na frente do modelo nomes de indústria em inglês
   e a lista de cargos da oferta traz siglas que o perfil escreve por extenso. A v5 proíbe citar indústria da lista que não é a da
   pessoa e sigla de cargo que ela não traz. 2 sem nota (o mesmo decisor de seguros, de novo).

### Pessoa a pessoa (s/n = sem nota; `conc.` = cortado como concorrente na triagem)

| id piloto | rótulo | piloto | v2 | **v3 (vigente)** | v4 | v5 |
|---|---|---|---|---|---|---|
| `dc6f81f6` | D_in (Chief Digital Officer, Insurance 5001-10000, US) | 40 | s/n | **88** | s/n | s/n |
| `0ebc575f` | D_in (VP AI Engineering, Software Development 1001-5000, US) | s/n | s/n | **92** | 89 | 92 |
| `3d97a40a` | D_in (CTO, eletroeletrônicos 11-50, Canadá) | 10 | s/n | **78** | 82 | 78 |
| `0f4b59c2` | D_fora¹ (CEO/CTO, Hospitality 11-50, Canadá) | 22 | 78 | **80** | s/n | 78 |
| `b29487c0` | D_fora¹ (CTO, Marketing Services 2-10) | 18 | s/n | **75** | 76 | 84 |
| `4d0f7c01` | D_amb (CTO, Internet Marketplace 2-10, Canadá) | s/n | s/n | **89** | 94 | 92 |
| `ce391d6a` | D_amb (Co-Founder & CTO, Software Development 2-10, Canadá) | s/n | s/n | **78** | 80 | 78 |
| `3f2f3e5e` | D_amb (Founder CTO, Technology Information and Media 2-10, US) | 15 | s/n | **78** | 80 | 76 |
| `0526663f`, `c49fa27d` | D_fora (CTO em IT Services) | 18, 12 | conc. | conc. | conc. | conc. |
| `4fadfad9` | O (CISO, Artificial Intelligence 51-200, US) | 10 | s/n | **10** | s/n | 40 |
| `4aa0de1b` | I (Tech lead, Financial Services 51-200, BR) | 35 | s/n | **74** | 40 | 72 |
| `314d3395` | I (Tech Lead/Platform Architect, Software Development 51-200, BR) | 15 | s/n | **72** | 73 | 72 |
| `d14f8220` | I (Sr Software Engineering Manager, Software Development 11-50, Canadá) | 15 | 72 | **40** | 72 | 72 |
| `71a0bb09` | I (Tech Lead de Soluções, Manufacturing 10001+, BR) | 25 | s/n | **40** | 40 | 45 |
| `5323aedf` | I (Dev .NET Sr / Tech Lead, Information Services 501-1000, BR) | s/n | s/n | **14** | 45 | 15 |
| `88cc098e` | I (CFO, sem dado da empresa) | s/n | s/n | **55** | 55 | s/n |
| `8935d64b` | I (Co-founder & COO, Design Services 11-50, BR) | 10 | s/n | **s/n** | 35 | 40 |
| `f6b8fa25` | I (Development Manager, Embedded Software 51-200, BR)² | 25 | s/n | **20** | 20 | 20 |
| `973c5cef` | I (Solutions Architect, Software Development, US) | 8 | conc. | conc. | conc. | conc. |
| `2e86371d` | S (estagiário, automotivo 10001+) | s/n | 45 | **45** | 45 | 42 |
| `7f7ff43e` | S (analista de requisitos, Insurance 201-500) | s/n | 40 | **40** | 35 | 35 |
| `7cbe89b9` | S (Master Data Analyst, Manufacturing 10001+) | 15 | 40 | **40** | 35 | 35 |
| `c79e5689` | S (Talent, Financial Services 201-500) | 8 | 35 | **40** | 38 | 35 |
| `1a4d61aa` | S (Talent Acquisition, Software Development 1001-5000) | 5 | 35 | **35** | 35 | 38 |
| `890330ed`, `7c0c604c`, `6aabd469` | S (analistas em seguros/bancos) | s/n, s/n, 18 | s/n | **40, 40, 40** | 35, 35, 35 | 40, 35, 40 |
| `d599fb66`, `34503d13`, `f6457ede`, `4040f5ca` | S (QA, Developer Tools, Consumer Care, Account Manager) | s/n, 15, 10, 15 | s/n | **35, 35, 35, 35** | 38, 35, 35, 35 | 35, 35, 35, 30 |
| `19b3996f`, `b4775f1e` | S (HR, Analista de RH) | 5, 8 | s/n | **38, 5** | 35, 8 | 35, 5 |
| `824f315f`, `97d4597c`, `2b5d67e1`, `2caca3d3`, `4cb8f0fb`, `d04ae0ab` | O (dev, suporte, consultor, sócio de negócio) | 20, s/n, 12, 35, 15, s/n | 38, 35, s/n, s/n, s/n, s/n | **38, 35, 35, 35, 35, 46** | 35–45 | 35–45 |

¹ Pré-registrados `D_fora` pela indústria **do cadastro** (Hospitality, Marketing Services); o **setor do site** (software de produto)
os pôs no setor — a regra (o site vale mais que o cadastro) está certa; o rótulo pré-registrado é que foi pelo cadastro. ² O site mostra
que a empresa **vende serviço de TI**: contraindicação vista, 20 nas três medidas — o RF-18 funcionando ("só quando vista").

### M-d — leitura texto a texto (as 36 justificativas da v3, e as das outras medidas)

**Nenhuma** usa a falta de sinal como motivo; nenhuma diz "o perfil não mostra" (a frase que dominava o piloto). Toda nota baixa diz
**qual parte da base não encaixa** ("não decide nem influencia a compra", "fora dos setores da oferta", "abaixo do porte mínimo"); a
falta de **dado da empresa** aparece só onde ela é real (`88cc098e`, sem cadastro: "faltam o setor e o porte… para confirmar o
encaixe" — a regra pede que se diga). Sinais citados com lastro: competências de legado (RPG, AS/400), "Legacy Modernization" na
headline, ".NET Framework", cargo assumido em 2026, Open Finance num trecho do site, aderência média do site. O que a leitura achou
de errado — e que não é meta:

- **A indústria lida de dois jeitos na v3** (acima) — o motivo do ajuste 2; ressalva 3.
- **"Tech lead"**: `4aa0de1b` "influencia" na v3 e na v5, "não decide nem influencia" na v4; `71a0bb09` ("Tech Lead de Soluções") e
  `5323aedf` sempre fora. O item da oferta é "Tech lead **ou** especialista do sistema legado (core, ERP, mainframe)" — ambíguo
  (pergunta 2).
- **Porte pela faixa do LinkedIn**: o prompt diz "a faixa que chega ao mínimo = alcança" — "2-10" alcança o mínimo 10 (US) e
  "51-200" alcança o 200 (BR). Cinco CTOs de empresa de 2 a 10 pessoas tiveram 75–94 (com sinal). **O review (M1) mostrou que 6 dos 10
  aprovados da v3 tinham a contagem de funcionários abaixo do mínimo** (1, 3, 4 e 6 contra 10; 64 e 177 contra 200) — a contagem estava no
  banco e nunca chegava ao modelo. Resolvido no tratamento (abaixo): o porte é calculado no SQL.

## A copy (amostra pequena, rodada `1582a91a`, prompts `ob_cx_copy_v2` + `ob_cx_copy_juiz_v2`)

Revisão 1 aplicada pela RPC (`ob_cx_apply_review`, simulada e gravada; 4 aprovados com ganchos no site — `dc6f81f6`, `3d97a40a`,
`ce391d6a`, `0f4b59c2` —, 6 removidos com a confirmação de remoção em massa), cartão de voz da conta **reusado** (aprovado em 15/10,
US$ 0), voz congelada, copy simulada e gravada com **2 toques e teto de 600** (as decisões da dona na 6.0 de conexões).
**4 de 4 escritas** em 6 chamadas, **US$ 0,0962**. As **2 reprovações do juiz (`juiz_sem_lastro`) foram as duas da `3d97a40a`**: a
sequência dela foi `reprovado → reprovado → ok`, e o texto problemático passou na **3ª e última tentativa** (`tentativas_max = 3`) — o juiz
viu o problema duas vezes e o laço de tentativas o levou ao "sim" (review M2, item 5; m4). Lidas texto a texto contra o
objeto do site de cada pessoa:

| id | Fato da empresa citado (toque 1) | Lastro |
|---|---|---|
| `dc6f81f6` | a plataforma de IA agêntica para operações de seguros | o **trecho** do `setor` ("The agentic AI platform built for insurance operations") ✅; o "novo papel" do cargo tem lastro na experiência (desde maio/2026) |
| `ce391d6a` | a arquitetura modular que se adapta a mudanças regulatórias | o **trecho** do gancho ✅ (no trecho, quem se adapta são as organizações que usam a plataforma — paráfrase leve) |
| `0f4b59c2` | conecta ponto de venda, reservas e contas de residentes numa só operação | o **trecho** do `setor` + o do gancho ("Eight applications. One connected operation.") ✅ |
| `3d97a40a` | lançou a linha 2021 "de displays digitais, com novos modelos de quiosque de autoatendimento" | ⚠️ **parcial**: o trecho do gancho diz "new 2021 product line featuring upgrades to current models"; "displays digitais" e "quiosque" vêm de **outros** trechos (o do `setor` e o do `vende`), e "novos modelos de quiosque de autoatendimento" é a frase do **fato** (a paráfrase) — o juiz aceitou. E é um lançamento de **2021**, citado como novidade |

Nenhuma mensagem cita link, endereço do site, pessoa da empresa, "aderência" ou "bom alvo"; todas ligam o fato à oferta como
pergunta ("não sei se é o caso aí", "até que ponto sistemas mais antigos ainda precisam conviver com o novo?"). **Critério da tarefa
("a copy só cita fato que está num gancho; nenhuma afirmação sem lastro passa pelo juiz"): 3 de 4 limpas, 1 com a paráfrase do
fato passando** — o M2 do review, tratado abaixo. (Duas das 3 "limpas" citam o trecho do `setor`, não de um gancho: pela decisão m5 da
coordenação, o lastro da copy sobre a empresa é o trecho de um gancho **ou** das evidências de `setor`/`vende`/`publico`.)

## Custo

| | US$ |
|---|---|
| site (medida 1) | 1,3863 |
| nota: medidas 1, 2, 3, 4 | 0,1570 + 0,0687 + 0,0825 + 0,0827 |
| copy (4 pessoas) | 0,0962 |
| **Até o review** | **1,8734** (= a soma de `spent_usd` das 4 rodadas) |
| o tratamento do review (`46d046ef`): nota v6 de 37 pessoas + copy v3 de 4 | 0,0652 + 0,1229 = 0,1881 |
| **Total da tarefa** | **2,0615** (= a soma de `spent_usd` das 5 rodadas; teto da dona: US$ 3) |

## Depois do review (22/10, 19:20 – 20:00 UTC) — o porte no banco, a copy endurecida e a remedida

O review (`06_task_review.md`, MUDANÇAS SOLICITADAS) achou três Major: o porte "alcançado" pela faixa (M1), a copy da `3d97a40a` (M2) e a
escolha v3 × v5 dentro do ruído (M3, registrado acima). O que mudou (README, CX-154–CX-160): `051` (o porte calculado —
`ob_cx_porte_alcanca`, a regra isolada —, as chaves do site projetadas e o fato do gancho fora), `052b` (os prompts no evento do lote),
`052` (nota **v6**, copy **v3**, juiz da copy **v3**, o ponteiro `stable`) e a edge **v9** (a URL fora do lastro, `paraCopy`, o juiz
estruturado com o trecho conferido, a 3ª tentativa sem ganchos, `fato_datado`, `codigo_na_frase`, o prefixo do uso).

**A remedida da nota** (rodada `46d046ef`, as mesmas 37, sem ler site; a triagem foi **pulada de propósito** — a `1582a91a` aberta
cortaria as 4 da copy como `ja_abordado_nesta_oferta` —, registrada no evento `rede_listada` como fixture; pré-registro às 19:51 UTC, antes
da 1ª chamada, com as metas da `038` e uma meta nova, **M-porte**: ninguém com `porte_alcanca` "nao" ≥ 70):

| | v3 (medida 2) | **v6 (remedida)** |
|---|---|---|
| sem nota (M-c) | 1 de 37 | **0 de 37** (40 chamadas: 1 `juiz_sem_lastro`, 2 `resposta_longa_demais`) |
| M-a: `D_in` ≥ 70 | 3/3 (88, 92, 78) | **3/3** (80, 92, 80) |
| M-b: `S` < 50 | 14/14 | **14/14** |
| M-d: falta de sinal como motivo | 0 | **0** (lidas as 37) |
| M-porte: `porte_alcanca` "nao" com ≥ 70 | — (6 dos 10 aprovados) | **0 de 10** |
| aprovados (≥ 70) | 10 | **5** |
| US$ | 0,0687 | 0,0652 |

Pessoa a pessoa, só quem mudou de lado do corte ou de faixa:

| id piloto | porte (faixa · contagem · mínimo) | v3 | **v6** | nota |
|---|---|---|---|---|
| `4d0f7c01` | 2-10 · 6 · 10 → **nao** | 89 | **48** | decide, software de produto, abaixo do porte; o sinal (headline de modernização) soma dentro da faixa |
| `3f2f3e5e`, `b29487c0`, `ce391d6a` | 2-10 · 3/1/4 · 10 → **nao** | 78, 75, 78 | **40, 40, 40** | decidem, setor da oferta, abaixo do porte |
| `4aa0de1b`, `314d3395` | 51-200 · 177/64 · 200 → **nao** | 74, 72 | **40, 40** | influenciam, abaixo do porte |
| `71a0bb09` | 10001+ · 11.731 · 200 → sim | 40 | **72** | "Tech Lead de Soluções" lido como quem influencia (pergunta 2) |
| `5323aedf` | 501-1000 · 673 · 200 → sim | 14 | **40** | "Tech Lead" influencia, mas Information Services fora dos setores |
| `d14f8220` | 11-50 · **6** · 10 → **nao** | 40 | **40** | a contagem decide (a variante do review diria "sim" pela faixa) |
| os 3 `D_in` | sim | 88, 92, 78 | **80, 92, 80** | — |

As justificativas dizem o porte como a faixa está e a avaliação em palavras ("tem 2-10 funcionários, abaixo do porte mínimo", "alcança o
porte mínimo"); nenhuma traz código (`snake_case`) nem "nível" da oferta; a do CFO sem cadastro diz o que falta ("não dá para saber se
alcança o porte mínimo"). Os 4 eventos `pontuacao_lote` trazem `prompts: [{score: ob_cx_score_v6, score_juiz: ob_cx_score_juiz_v2}]` (m2a,
provado ao vivo). **Pela regra pré-registrada, a v6 fica vigente.** Ressalva: uma amostra por pessoa, sem temperatura (M3) — os números
servem para ver o porte funcionando, não para escolher entre prompts.

**A copy de novo** (a mesma rodada; revisão 1 com as mesmas 4 pessoas — a `ce391d6a` **reincluída**, porque a v6 a pôs em 40 —; voz
reusada; 2 toques, teto 600; copy **v3** + juiz **v3**): **3 de 4 escritas** em 8 chamadas, **US$ 0,1229**. Lidas texto a texto contra os
trechos:

| id | Sequência | O que a mensagem 1 afirma da empresa | Lastro |
|---|---|---|---|
| `dc6f81f6` | ok | a plataforma de IA agêntica para operações de seguros (citada em inglês, como no site) | o trecho do `setor` ✅ |
| `ce391d6a` | ok | trabalha com interoperabilidade baseada em FHIR | o trecho de um gancho ("FHIR-based interoperability") ✅ |
| `0f4b59c2` | `termo_sem_lastro` → `juiz_sem_lastro` → **ok (3ª, sem ganchos)** | nada do site: a trajetória (de engenheiro a CEO/CTO) e uma hipótese | o perfil ✅ |
| `3d97a40a` | `termo_sem_lastro` ×3 → **sem copy** (`copy_sem_lastro`) | — | o lançamento de 2021 **não passou**; o dono escreve a dela na revisão 2 ou a tira |

Nenhuma cita link, pessoa da empresa, "aderência", "bom alvo" ou ano passado como novidade. **Critério da tarefa: nenhuma afirmação sem
lastro passou pelo juiz** (3 de 3 escritas limpas; a que não tinha lastro limpo ficou sem texto).

## As rodadas — ⚠️ NÃO encerradas (gesto da dona)

O encerramento é `UPDATE` da fase + `aborted_reason` + evento `rodada_abortada` (não existe RPC de abortar — Dívidas). **O conector
recusou o `UPDATE` (`declined`, duas vezes, 18:05 UTC)**; não insisti, e a coordenação faz o encerramento com a autorização da dona. São
**cinco** rodadas abertas: `70d52cec`, `c228c39f`, `500406c5` (pontuadas), `1582a91a` (**copy**, 4 itens `copy_pronto`) e, do review,
`46d046ef` (**copy**, 3 itens `copy_pronto`). Nenhuma tem campanha (nada pode ser enviado), mas: enquanto a `1582a91a` e a `46d046ef`
estiverem abertas, as pessoas `copy_pronto` saem `ja_abordado_nesta_oferta` numa rodada nova de legado; e **as 7 mensagens de teste estão
gravadas com o primeiro nome** de quem receberia (LGPD: são cópias de pessoas reais feitas só para medir).

**Um bloco só, para o SQL Editor** — encerra as cinco **e** apaga o texto das 7 mensagens de teste. Como `copy_pronto` exige texto (CHECK
`ob_cx_round_items_copy_required_check`), o item vira `removido` com `motivo = 'amostra_encerrada'`. **Ensaiado** em 22/10 ~19:58 UTC num
bloco que desfaz tudo no fim: passa pelos CHECKs e pelas guardas e dá `abortadas = 5`, `textos_restantes = 0`.

```sql
-- 1) PRÉVIA (só leitura) — esperado: 1582a91a copy 4/4 · 46d046ef copy 3/3 · 70d52cec, c228c39f, 500406c5 pontuada 0/0
select left(r.id::text, 8) rodada, r.phase, count(it.*) filter (where it.status = 'copy_pronto') copy_pronto,
       count(it.*) filter (where it.copy is not null) com_texto
  from ob_cx_rounds r left join ob_cx_round_items it on it.round_id = r.id
 where r.id in ('70d52cec-5ef5-434a-b086-d8bd28ffc4b8', '1582a91a-a850-4319-8191-bbd8b5901c50', 'c228c39f-44c7-49a5-8096-4e27caea1089',
                '500406c5-e869-46d7-abd0-3752db370ccd', '46d046ef-8f5a-43bb-820e-7f936dd3923f')
 group by r.id, r.phase order by 1;

-- 2) O BLOCO
begin;
-- 2a) as mensagens de teste saem inteiras (com elas, o primeiro nome)
update ob_cx_round_items
   set status = 'removido', motivo = 'amostra_encerrada', copy = null, copy_md5 = null, copy_aprovado_em = null
 where round_id in ('1582a91a-a850-4319-8191-bbd8b5901c50', '46d046ef-8f5a-43bb-820e-7f936dd3923f')
   and status = 'copy_pronto';                                                   -- esperado: 7 linhas
-- 2b) as cinco rodadas encerradas
update ob_cx_rounds set phase = 'abortada',
       aborted_reason = 'amostra da 6.0 (prd-site-empresa-e-ofertas) encerrada - ' || case id
         when '70d52cec-5ef5-434a-b086-d8bd28ffc4b8' then 'medida 1' when '1582a91a-a850-4319-8191-bbd8b5901c50' then 'medida 2 e copy'
         when 'c228c39f-44c7-49a5-8096-4e27caea1089' then 'medida 3' when '500406c5-e869-46d7-abd0-3752db370ccd' then 'medida 4'
         else 'remedida do review' end
 where id in ('70d52cec-5ef5-434a-b086-d8bd28ffc4b8', '1582a91a-a850-4319-8191-bbd8b5901c50', 'c228c39f-44c7-49a5-8096-4e27caea1089',
              '500406c5-e869-46d7-abd0-3752db370ccd', '46d046ef-8f5a-43bb-820e-7f936dd3923f')
   and phase <> 'abortada';                                                       -- esperado: 5 linhas
insert into ob_cx_events (round_id, phase, event_type, actor, data)
select id, 'abortada', 'rodada_abortada', 'karime (SQL Editor, encerra a amostra da 6.0)',
       '{"motivo": "amostra da 6.0 encerrada", "mensagens_de_teste": "apagadas"}'::jsonb
  from ob_cx_rounds where id in ('70d52cec-5ef5-434a-b086-d8bd28ffc4b8', '1582a91a-a850-4319-8191-bbd8b5901c50', 'c228c39f-44c7-49a5-8096-4e27caea1089',
                                 '500406c5-e869-46d7-abd0-3752db370ccd', '46d046ef-8f5a-43bb-820e-7f936dd3923f');
-- 2c) CONFERE antes do commit — esperado: textos_restantes = 0, abortadas = 5 (diferente disso: rollback;)
select (select count(*) from ob_cx_round_items
         where round_id in ('70d52cec-5ef5-434a-b086-d8bd28ffc4b8', '1582a91a-a850-4319-8191-bbd8b5901c50', 'c228c39f-44c7-49a5-8096-4e27caea1089',
                            '500406c5-e869-46d7-abd0-3752db370ccd', '46d046ef-8f5a-43bb-820e-7f936dd3923f') and copy is not null) textos_restantes,
       (select count(*) from ob_cx_rounds
         where id in ('70d52cec-5ef5-434a-b086-d8bd28ffc4b8', '1582a91a-a850-4319-8191-bbd8b5901c50', 'c228c39f-44c7-49a5-8096-4e27caea1089',
                      '500406c5-e869-46d7-abd0-3752db370ccd', '46d046ef-8f5a-43bb-820e-7f936dd3923f') and phase = 'abortada') abortadas;
commit;
```

As notas e justificativas das cinco rodadas (também cópias de pessoas reais) ficam: o review as cita como dívida LGPD da fixture, e
apagá-las é decisão da dona (o procedimento geral de esquecer a pessoa está no `LGPD-esquecer-pessoa.sql`).

## "Nada vivo mudou"

Foto antes (16:54:25, antes da `048`) × depois (18:24:59): as 504 funções do `public` **fora** das 13 desta tarefa
`84f3b605…` = `84f3b605…` (as 104 `ob_cx_` de fora: `ee58734a…` igual), `ob_tick` `066a986c…` igual, crons `51:eacfaa0c…` igual,
os 111 prompts e as 110 configs que já existiam iguais (`297d7bb8…`, `b3cee51c…`). As 4 funções vivas que mudaram têm a prova
reversa no banco (README, CX-146/CX-150). **No tratamento do review** (pelo `xmin`, 20:00 UTC): desde a `051`, mudaram **9 funções, todas
`ob_cx_`** (`ob_cx_pessoa`, `ob_cx_site_da_pessoa`, `ob_cx_score_apply`, `ob_cx_copy_apply`, `ob_cx_prompts_vigentes` e os 4 ajudantes
novos); o `ob_tick` continua `066a986c…`; 51 crons.

## Ressalvas e perguntas para a dona

1. **Ressalva — v3 × v5 foi empate** (review M3): a `048e` escolheu a v3 provisoriamente; desde o review vale a **v6** (a v3 com o porte
   calculado). A leitura da indústria segue instável (a `d14f8220` "fora dos setores" também na v6); a saída é **determinística** (o setor
   do cadastro calculado no SQL, como o porte) — fora desta tarefa. A escolha do prompt é medida na 9.0, com a regra escrita antes.
2. **Ressalva — M-a com n = 3.** A rede tem só 3 decisores no setor e no porte pelo cadastro; uma pessoa decide a meta (67% × 100%).
   A 9.0 mede de novo com a rede inteira.
3. ~~**Ressalva — a copy deixou passar a paráfrase do fato**~~ — tratado no review (M2; abaixo): na remedida, a `3d97a40a` saiu sem copy
   em vez de com o lançamento de 2021.
4. **Pergunta 1 — o porte:** respondida pela coordenação como **recomendação** à dona (review M1) e posta numa função só,
   `ob_cx_porte_alcanca`: com a contagem, o número decide; só com a faixa, a que encosta ou atravessa o mínimo é "não dá para saber". A
   variante do review usaria a **faixa** primeiro e a contagem só na faixa que encosta — na amostra, só a `d14f8220` (faixa 11-50, contagem
   6, mínimo 10) muda de lado. A dona confirma ou troca.
5. **Pergunta 2 — "Tech lead"** na lista de quem influencia é qualquer tech lead, ou só o do sistema legado?
6. **Pergunta 3 — sede fora dos mercados da oferta** (Canadá, Bangladesh…) hoje não escolhe porte (vale o menor mínimo) e **não pesa
   contra** a empresa. Deve pesar?
7. **Pergunta 4 (m1 do review) — sinal acima do corte:** os sinais somam sem teto por faixa, e podem levar acima de 70 quem está na faixa
   de falta de dado (50–69) ou de um lado só (30–49). Teto de 69 nessas faixas, ou o sinal pode promover? Na remedida ninguém passou assim
   (a `4d0f7c01`: 48). Decisão para a 9.0, com os números da rede inteira.
8. **Gestos da dona:** encerrar as **cinco** rodadas e apagar as mensagens de teste (o bloco acima) e apagar
   `ob_cx_pessoa_v1_obsoleta(text, text)` pelo SQL Editor quando quiser.
