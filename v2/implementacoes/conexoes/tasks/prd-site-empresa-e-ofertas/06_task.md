# Tarefa 6.0: A nota e a mensagem usando o site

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

## Subtarefas

- [ ] 6.1 Prompt da nota reescrito (migração `048`, com a prova de que o texto antigo era o medido no piloto).
- [ ] 6.2 `ob_cx_pessoa` com o site (migração `049`).
- [ ] 6.3 Barreira da `ob-cx-ai` com `site`, **e o corpus da oferta na copy reduzido a `name` + `resolve`** (M2 do review
  da 1.0); deploy e snapshot. Do site, entra no corpus o **`trecho`** dos ganchos e das evidências, **nunca o `fato`** nem
  o `motivo` (M3 do review da 4.0, acima).
- [ ] 6.4 Prompt da copy ajustado (migração `050`): o `trecho` é o lastro; o `fato` é sugestão (M3 do review da 4.0).
- [ ] 6.5 Suítes `020`/`027` ajustadas (casos de `site`), mutantes verdes.
- [ ] 6.6 Amostra paga pequena: notar de novo ~40 pessoas da rodada `e57624d3` e comparar pessoa a pessoa com as
  metas pré-registradas.

## Detalhes de implementação

`techspec.md` decisões 3 e 7; `038_ob_cx_prompt_score_sinal.sql` (as metas e o texto-base da regra); `prd.md` RF-18 e
RF-20.

## Critérios de sucesso

- Na amostra: decisores no setor e porte da oferta com nota ≥ 70 em ≥ 70%; cargos sem decisão < 50 em ≥ 90%;
  `nota_sem_lastro` ≤ 30%; nenhuma justificativa usando a falta de sinal como motivo (lido texto a texto).
- A copy só cita fato da empresa que está num gancho; nenhuma afirmação sem lastro passa pelo juiz.

## Testes da tarefa

- [ ] Testes unitários — `020`/`027` (barreira com `site`), mutantes. Na `027`, os dois casos do M2 (oferta no formato 2
  real, pessoa sem ERP/1995/12 meses no perfil: as duas frases **reprovadas** por `termo_sem_lastro`) e **um mutante que
  devolve a oferta inteira ao corpus** (tem de ser pego).
- [ ] Testes de integração — a amostra paga do 6.6.
- [ ] Testes E2E — coberto pela 9.0.

## Arquivos relevantes

- `017_ob_cx_prompts_score.sql`, `024b_…`, `038_ob_cx_prompt_score_sinal.sql`, `018_ob_cx_score_review.sql`
  (`ob_cx_pessoa`), `026_ob_cx_prompts_voz_copy.sql`, `edge-functions/ob-cx-ai/index.ts`
- **Criados:** `048_ob_cx_prompt_score_v2.sql`, `049_ob_cx_pessoa_site.sql`, `050_ob_cx_prompt_copy_site.sql`
