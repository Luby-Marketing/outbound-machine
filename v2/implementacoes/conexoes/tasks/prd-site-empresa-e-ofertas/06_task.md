# Tarefa 6.0: A nota e a mensagem usando o site

**Status:** ✅ concluída em 22/10/2026 (UTC); review (MUDANÇAS SOLICITADAS, 3 Major e 7 Minor) tratado no mesmo dia — seção "Tratamento"
de [`06_task_review.md`](06_task_review.md). Fica só **gesto da dona**: encerrar as 5 rodadas de teste e apagar as 7 mensagens de teste com
o primeiro nome (um bloco de SQL, ensaiado com rollback, no [`INTEGRACAO-site-6-0.md`](INTEGRACAO-site-6-0.md)), e apagar
`ob_cx_pessoa_v1_obsoleta`. Vigentes: nota **v6** + juiz v2, copy **v3** + juiz **v3** (`052`); edge `ob-cx-ai` **v9**.

## Visão geral

A nota deixa de exigir evidência (RF-18) e passa a ver a empresa pelo site; a mensagem pode citar fatos da empresa com
evidência (RF-20). O prompt da nota é **reescrito** sobre o formato 2 da oferta — absorvendo a `038`, que não é
aplicada. O dado do site entra pelo SQL (`ob_cx_pessoa`); a `ob-cx-ai` muda só a barreira.

<skills>
### Conformidade com skills

- `supabase` — prompts no banco.
- `verification-before-completion`.
</skills>

<requirements>
- Prompt `ob_cx_score_v1` reescrito: base = cargo + empresa contra setores, porte **do mercado da empresa** e cargos da oferta; sinais somam;
  ausência nunca reduz; contraindicação só quando vista. Metas pré-registradas da `038` mantidas.
- `ob_cx_pessoa`: `empresa.site` vira o objeto da leitura — **só campos com evidência conferida** e os ganchos com URL.
- O mercado da empresa chega à nota junto do porte: sede do cadastro → países do site → menor mínimo da oferta.
- `ob-cx-ai`: `site` em `CAMPOS` de evidência e no corpus da barreira da nota e da copy; tamanho da edge conferido
  (~97 KB hoje; teto do MCP ~120 KB — se passar, o deploy vai pela CLI, rodado pela dona).
- **`ob-cx-ai`: o corpus permitido da copy passa a ter da oferta SÓ `name` + `resolve`** (review da 1.0, M2). Hoje a
  barreira põe a oferta inteira no corpus (`textos(ctx.oferta)`, `index.ts:917`), e no formato 2 isso inclui os números e
  siglas dos sinais, cargos e contraindicações ("12 meses", "desde 1995", ERP, KYC, SUSEP, 200…): com o código publicado,
  "a Acme passou de 200 pessoas e ainda roda um ERP desde 1995" e "você assumiu a diretoria há menos de 12 meses" são
  aprovadas sem nada disso na pessoa. `sinais`, `cargos_*`, `contraindicacoes`, `porte_minimo` e `mercados` são **régua**,
  não **lastro**: trocar por `textos([ctx.oferta?.name, ctx.oferta?.resolve])`. A barreira da nota não muda (já usa só
  `name`).
- Prompt da copy (`ob_cx_copy_v1`): só fatos da empresa que estão nos ganchos; link continua proibido.
- O juiz da nota e o da copy continuam recebendo a pessoa — agora com o site.
</requirements>

### Herdado do review da 3.0 (registrado em 21/10 — [`03_task_review.md`](03_task_review.md), seção "Tratamento")

- **O `motivo` do bom alvo é um CÓDIGO, não um fato** (M5): `setor_da_oferta`, `sinal_da_oferta`, `pouca_informacao`,
  `concorrente`, `contraindicacao_em_todas`, `fora_dos_setores`, `nao_e_potencial_cliente` (`ob_cx_site_motivos_bom_alvo()`).
  Ele **não entra no `ob_cx_pessoa` como fato** sobre a empresa, nem na nota, nem na mensagem; o texto legível
  (`ob_cx_site_motivo_legivel`) é da planilha.
- **Evidência que não sustenta o valor (m8, limite conhecido):** o trecho é conferido na página (e campo de juízo tem
  20+ caracteres), mas "achado" não é "mostra o valor" — a releitura ainda teve aviso legal e título de formulário como
  trecho. **A nota e a mensagem usam só `setor`, `vende` e `publico`** da decisão (e os ganchos do resumo, 4.0), **nunca**
  `paises` nem `setor_regulado` como fato. A medida de quanto isso erra é da 9.0 (amostra lida texto a texto).

### Herdado do review da 4.0 (registrado em 21/10 — [`04_task_review.md`](04_task_review.md), seção "Tratamento")

- **O lastro da copy é o `trecho` do gancho (texto da página, conferido) e a URL — NUNCA o `fato` sozinho** (M3; 6.3 e
  6.4). O `fato` é paráfrase do modelo: a edge v9 confere nele o **número com a grandeza** (21 milhões ≠ 21 bilhões) e as
  **palavras com maiúscula** no meio da frase (lugar, marca: "sede em Curitiba", "no Chile") contra o trecho ou o nome da
  empresa, mas **não** confere adjetivo nem afirmação ("líder nacional", "referência no setor"). Por isso, na 6.3: o que
  entra no corpus da barreira (`termo_sem_lastro`) é o **`trecho`** (e a URL), e o `fato` passa pela barreira como
  qualquer frase da copy; na 6.4, o prompt da copy recebe o fato como **sugestão** e o trecho como **o que se pode
  afirmar**. "A copy só cita fato da empresa que está num gancho" = está no **trecho** de um gancho.
- **O `motivo` por oferta do resumo não é fato** (texto livre que deduz — "o volume **sugere** fila repetitiva"): não entra
  no `ob_cx_pessoa` como fato sobre a empresa, nem no corpus da barreira; da aderência, só o código e as evidências
  (trecho + URL). Igual ao M5 da 3.0 para o motivo do bom alvo.
- **Nome próprio de pessoa num trecho não é lastro** (m2). A edge v9 derruba a evidência e o gancho cujo trecho (ou fato)
  tem um cargo (CEO, fundador, diretora, sócio, Dr. …) junto de um Nome Sobrenome, e não lê página de equipe, governança,
  conselho, corpo clínico (a lista do `ob_cx_site_url_de_equipe`, `044d`); "quem somos" e "sobre" **são** lidos. As duas
  regras são heurísticas: a barreira da copy recusa como lastro um trecho com nome próprio de pessoa, e a mensagem nunca
  cita pessoa da empresa que não seja o destinatário.
- **A versão da oferta no resumo (m8).** O resumo guarda `versao_oferta` de cada oferta **no momento do `deep`** e vale 90
  dias; a rodada usa o `offer_snapshot` congelado (RF-06), que pode ter outra versão. Contrato para o `ob_cx_pessoa`
  (6.2): casar `oferta_id` **e** `versao_oferta` com o snapshot da rodada; o resumo de **outra versão** só vale para as
  ofertas cuja versão casa — a oferta que não casa (ou que não está no resumo) é tratada como **sem resumo** ("não dá
  para saber"), **nunca** como "nenhuma". (Opcional, decisão da dona: o `deeps_faltando` criar o `deep` quando a oferta
  da rodada não está no resumo.)
- **O "bom alvo" final que a nota e a planilha consomem (m6, RF-14):** **home `sim`, OU `deep` com ≥ 1 oferta aderente**
  (aderência afirmada, com evidência conferida — `alta`, `media` ou `baixa`; `nenhuma` e `null` não contam). O `deep`
  existe também para o "não" de confiança baixa, e é ele que pode "virar a decisão": o `ob_cx_sites.decisao` da home não
  muda (é o registro da home), a regra acima é que decide. ⚠️ A interpretação de "aderente" (se `baixa` conta) é para
  confirmar com a dona antes da 6.2. O mesmo texto está na `07_task.md`.

### Herdado do review da 5.0 (registrado em 22/10 — [`05_task_review.md`](05_task_review.md), seção "Tratamento")

- **Quem chega à nota já passou pela leitura do site** (CX-131/CX-137): a triagem recusa enquanto há site pendente e, desde o
  review, também quando a rodada nunca recebeu o "sim" e tem empresa com site sem leitura válida. Mas "lido" não é "decidido":
  a empresa pode estar `lido` **sem decisão** (`decisao_indisponivel`, 7 dias — na integração, 4 de 17 pela `saida_cortada` do
  jev), `nao_e_o_site`, `sem_site`, `bloqueado`…, ou o resto da leitura pode ter sido **cancelado** (`ob_cx_site_cancel` — a saída do
  teto que acabou no meio, CX-138). Tudo isso é **"sem site"** para a nota e a copy ("não dá para saber"), nunca "não".
- **O concorrente já saiu na triagem** (CX-132): ninguém com `empresa_concorrente` chega à 6.0. O `motivo_detalhe` dele guarda a
  `confianca` (CX-142) — é da 7.0, não da nota.
- **A rede de proteção do RF-14** (decisão 13, CX-133): o "não" de quem é potencial cliente (`contraindicacao_em_todas`,
  `fora_dos_setores`) **aprofunda** — o resumo dele entra na regra do bom alvo final (home `sim` OU `deep` com ≥ 1 oferta
  aderente, herdado da 4.0) como qualquer outro.

## Subtarefas

- [x] 6.1 Prompt da nota reescrito (migração `048`, com a prova de que o texto antigo era o medido no piloto). — `048` (v2 + a
  guarda), `048b`–`048e` (os ajustes da 6.6); no review, a **v6** (`052`: a v3 lendo o porte calculado no banco).
- [x] 6.2 `ob_cx_pessoa` com o site (migração `049`). — `049`/`049b`; no review, `051` (o porte calculado e as chaves projetadas, sem o
  `fato` do gancho).
- [x] 6.3 Barreira da `ob-cx-ai` com `site`, **e o corpus da oferta na copy reduzido a `name` + `resolve`** (M2 do review
  da 1.0); deploy e snapshot. Do site, entra no corpus o **`trecho`** dos ganchos e das evidências, **nunca o `fato`** nem
  o `motivo` (M3 do review da 4.0, acima). — edge v8; no review, **v9** (a URL também sai do lastro; a copy vê `paraCopy`; o juiz
  estruturado; a 3ª tentativa sem ganchos; `fato_datado`; `codigo_na_frase`; o prefixo do uso; os prompts no lote), versão 13 da
  plataforma, `508e0069…`, publicado = arquivo.
- [x] 6.4 Prompt da copy ajustado (migração `050`): o `trecho` é o lastro; o `fato` é sugestão (M3 do review da 4.0). — `050`; **revisto
  pelo review** (M2): o redator não recebe mais o `fato` — copy v3 + juiz v3 (`052`).
- [x] 6.5 Suítes `020`/`027` ajustadas (casos de `site`), mutantes verdes. — `020` 45/45 (58/58), `027` 43/43 (70/70).
- [x] 6.6 Amostra paga pequena: notar de novo ~40 pessoas da rodada `e57624d3` e comparar pessoa a pessoa com as
  metas pré-registradas. — quatro medidas + a remedida do review (rodadas `70d52cec`, `1582a91a`, `c228c39f`, `500406c5`, `46d046ef`),
  US$ 2,06 de US$ 3.

## Detalhes de implementação

`techspec.md` decisões 3 e 7; `038_ob_cx_prompt_score_sinal.sql` (as metas e o texto-base da regra); `prd.md` RF-18 e
RF-20.

## Critérios de sucesso

- [x] Na amostra: decisores no setor e porte da oferta com nota ≥ 70 em ≥ 70%; cargos sem decisão < 50 em ≥ 90%;
  `nota_sem_lastro` ≤ 30%; nenhuma justificativa usando a falta de sinal como motivo (lido texto a texto). — v3: 3/3, 14/14, 1 de 37,
  ok; **v6 (a vigente, remedida do review): 3/3, 14/14, 0 de 37, ok**, e nenhum dos 10 com `porte_alcanca` "nao" ≥ 70. ⚠️ Uma amostra
  por pessoa, sem temperatura, M-a com n = 3: os números mostram as regras funcionando, **não** escolhem entre prompts (M3 — a 9.0 mede).
- [x] A copy só cita fato da empresa que está **num trecho do site — o de um gancho ou o das evidências de `setor`/`vende`/`publico`
  da decisão** (decisão m5 do review: é o que o RF-20 chama de "evidência no resumo"); nenhuma afirmação sem lastro passa pelo juiz. —
  ❌ na 1ª amostra (a `3d97a40a` passou na 3ª tentativa — M2); **✅ na remedida** com a copy v3 + juiz v3 + edge v9: 3 de 3 escritas
  com lastro em UM trecho, e a `3d97a40a` ficou sem texto (`copy_sem_lastro`) em vez de com o fato de 2021.

## Testes da tarefa

- [x] Testes unitários — `020`/`027` (barreira com `site`), mutantes. Na `027`, os dois casos do M2 (oferta no formato 2
  real, pessoa sem ERP/1995/12 meses no perfil: as duas frases **reprovadas** por `termo_sem_lastro`) e **um mutante que
  devolve a oferta inteira ao corpus** (tem de ser pego). — e os do review (X1/X4, `fato_datado`, `codigo_na_frase`, juiz estruturado,
  3ª tentativa sem ganchos, `paraCopy`, prefixo e prompts no lote). Banco: `049` 15/15 e as reruns `040`/`018`/`025`/`044`/`045`/`006`.
- [x] Testes de integração — a amostra paga do 6.6 (e a remedida do review).
- [ ] Testes E2E — coberto pela 9.0.

## Arquivos relevantes

- `017_ob_cx_prompts_score.sql`, `024b_…`, `038_ob_cx_prompt_score_sinal.sql`, `018_ob_cx_score_review.sql`
  (`ob_cx_pessoa`), `026_ob_cx_prompts_voz_copy.sql`, `edge-functions/ob-cx-ai/index.ts`
- **Criados:** `048_ob_cx_prompt_score_v2.sql`, `049_ob_cx_pessoa_site.sql`, `050_ob_cx_prompt_copy_site.sql`, `048b`–`048e`,
  `049b`, `049_ob_cx_pessoa_site.test.sql`, `INTEGRACAO-site-6-0.md`; no review, `051_ob_cx_porte_alcanca.sql`,
  `052_ob_cx_prompts_review_6_0.sql`, `052b_ob_cx_apply_prompts_lote.sql`
