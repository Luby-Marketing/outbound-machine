# Review: Task 5.0 - Revisão 1: `ob-cx-ai score`, corte por nota, `ob-cx-sheet` e `ob_cx_apply_review`

**Revisor**: AI Code Reviewer
**Data**: 2026-10-15 (UTC)
**Arquivo da task**: 05_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A 5.0 fecha a primeira revisão humana com quatro peças:

- a nota da IA (`ob-cx-ai` v4 + `ob_cx_score_*`);
- o corte por `cut_score` (`ob_cx_score_finish`);
- as duas pontas da planilha (`ob-cx-sheet` v1);
- a RPC que aplica a volta (`ob_cx_apply_review`), com o carimbo `igual`/`editada`/`removida`/`reincluida`.

O que dá para conferir por byte está certo:

- os corpos vivos são os do arquivo;
- as migrations são as dos arquivos;
- as suítes rodam verdes no disco e no banco;
- o Storage está vazio;
- nenhuma peça viva do motor foi tocada.

A integração ao vivo também foi honesta: registrou o próprio erro de diagnóstico (v1 → v4), o custo real e a meta que
**não** foi medida.

Os achados estão nos pontos que a tarefa chama de centrais:

1. **A barreira determinística não garante o RF-12** (M1). Em experimento sobre o `index.ts` publicado,
   **7 de 7 justificativas com fato inventado passam**. Entre elas: "Como CTO da …" para quem é *GitHub
   Administrator*, COBOL/Delphi/Azure atribuídos à pessoa e "trabalha no Google". A razão principal é que o corpus da
   regra inclui a **oferta**, e a oferta lista exatamente os cargos e tecnologias que o modelo é tentado a inventar.
   Na outra ponta, **4 de 4 textos honestos** com uma palavra traduzida ("Estados Unidos", "LinkedIn", "Março") são
   reprovados, e cada reprovação é uma tentativa paga. O critério marcado `[x]` ("nenhuma justificativa afirma
   empresa, cargo ou indústria que não esteja no enriquecimento") não vale.
2. **A fila tem laços que pagam sem fim e chamadas pagas que não ficam registradas** (M2). Timeout do cliente (que o
   OpenRouter cobra em pedido não-streaming), 200 sem `choices` e falha do `apply` viram `liberado`: sem custo e sem
   tentativa. Um 403 de moderação de **uma** pessoa é diagnosticado como `chave_recusada` e trava a rodada. Um 503 de
   roteamento vira transitório com `reinvocar:true` para sempre.
3. **A meta dos 60% é medida por import, não por rodada** (M3). Medido ao vivo: a mesma planilha dá **20%** no 1º
   import e **25%** no 2º, porque as removidas somem da conta. A suíte trava esse comportamento.
4. **"O corte é sugestão" não tem porta de volta que funcione** (M4). O `cut_score` não pode ser refeito depois da
   nota. Com ninguém acima do corte, a planilha não sai (409). E o único caminho de reinclusão, copiar a linha da
   lista "fora", desloca as colunas e é recusado. A própria integração teve de criar **outra rodada com corte 5** e
   pagar a nota de novo para ter linhas.
5. **A volta não tem freio para remoção em massa nem para arquivo errado, e a remoção é irreversível** (M5). A lista
   "fora" sem a coluna Motivo reinclui todos os cortados e remove todos os aprovados. Um `#id` corrompido vira, ao
   mesmo tempo, linha rejeitada **e** pessoa removida, sem nada que ligue uma coisa à outra.

Nada disso está em risco **agora**: não há rodada real pontuada, a 9.0 ainda não rodou e as três rodadas de teste
têm só a rede da Karime. Mas M1, M2 e M4 mudam contrato da edge e da RPC, e devem entrar **antes** de a 6.0
consumir o `aprovado` e de a 8.0 escrever a skill em cima destas respostas.

### Reconferido no banco (só leitura, 15/10 ~11:50 UTC)

- **Migrations = arquivos.** Conferi o md5 de `schema_migrations.statements` (um statement cada):
  - `ob_cx_prompts_score_v1` (`20261015030652`) `4d560a7b…` = `017`;
  - `_v2_reincluida` (`…032249`) `29afb00e…` = `019`;
  - `_v3_saida_cortada` (`…113122`) `e74ce003…` = `022`.
  - `ob_cx_score_review_v1` (`…030945`) é `886fc9c9…` (59.070 bytes), **diferente** do `018` em disco (`f2482f2f…`,
    59.643). Baixei o texto aplicado e fiz o `diff`. A diferença é **exatamente** a soma dos deltas da `019`
    (`m_carimbo`, `na_revisao`) e da `022` (`saida_cortada` no claim e no apply) e não há outra linha. Então o `018`
    é de fato o "estado atual", mas a frase da tarefa "todas com md5 de `schema_migrations` = arquivo" não vale para
    ele (m6).
- **Corpos = arquivo.** O `md5(prosrc)` das 16 funções é igual ao corpo extraído do `018` em disco:
  - `pessoa` `d16b08d9`, `score_universo` `6100e9e6`, `score_claim` `bde890f5`, `score_apply` `592b7b6c`,
    `score_finish` `bd5524e7`;
  - `review_row_values` `81243ff8`, `review_rows` `dcb05178`, `apply_review` `3a666eed`;
  - `sheet_file_*` `53f08f27`/`fe3ce0ec`/`2b62f1f6`/`ce73d222`;
  - mais 4 auxiliares imutáveis.

  As escritoras são `SECURITY DEFINER` com `lock_timeout=5s`. Todas têm `search_path=public, pg_temp` e ACL
  `{postgres=X, service_role=X}`.
- **Edges.** `ob-cx-ai` v4 e `ob-cx-sheet` v1, `verify_jwt=false`. O conteúdo publicado (`get_edge_function`) é o
  mesmo do repositório; o md5 de disco é `ff0753bf…` / `0d40bbf1…`, como a tarefa diz.
- **Suítes.**
  - `node 020` **30/30** e mutantes **34/34**; `node 021` **20/20** e mutantes **21/21** (rodadas por mim, Node
    24.19, sem rede).
  - `018` **20/20** em `query_logs` (11:33:40 UTC), com `[ARQUIVO md5=0f8cd2c2…]` = disco. As 3 tentativas
    anteriores também aparecem (`9d01d907`, `9faf2aed`, `0909fdaa` 19/19).
  - `006` 12/12 às 03:33 (depois da `018`/`019`; a `022` só troca corpo, sem mexer em atributo).
- **Nada vivo mudou.**
  - As 4 migrations só criam/alteram `ob_cx_*` (regex sobre `statements`).
  - Zero funções fora de `ob_cx_*` citam as peças novas, zero `cron.job`.
  - `ob_cx_score_v1` é mais uma linha `linkedin/ai` como as `eng-*`: só `ob_copy_fixa_status` lê `prompt_configs`.
- **Storage e registro.**
  - `lead-imports` tem 10 objetos e **0** sob `conexoes/`.
  - Os 4 registros de `ob_cx_sheet_files` estão `purged_at` com 0 objeto correspondente.
  - Os 5 carimbos da `5f6db624` são `igual` 1, `editada` 3 (`{nota}`, `{justificativa}`, `{cargo}` com
    `aplicados={}`) e `removida` 1.
- **Custo.**
  - `spent_usd` = Σ`ob_cx_ai_calls.cost_usd` nas três rodadas (0,0084 · 0,0038 · 0,0037), nenhum estimado.
  - Exato médio de **US$ 0,00067–0,00071 por pessoa**, com 2,8–3,5 mil tokens de entrada e 521–1.009 de saída
    (limite 2.000).
- **`net._http_response`.** Auditei 238662–238782 por forma: chaves, status, contadores e motivos. Nenhum texto de
  perfil ou justificativa aparece nas respostas da `ob-cx-ai`. Os ids **238625–238661 já expiraram** da tabela
  (pg_net), então as 6 primeiras linhas da tabela de integração do README não são mais auditáveis (m6).

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `conexoes/edge-functions/ob-cx-ai/index.ts` (v4) | ❌ Crítico para o RF-12 | M1, M2, m3 |
| `conexoes/018_ob_cx_score_review.sql` (+ deltas `019`, `022`) | ⚠️ Problemas | M2 (fila), M3, M4, M5, m4, m5 |
| `conexoes/edge-functions/ob-cx-sheet/index.ts` (v1) | ⚠️ Problemas | M5 (guarda pelo título), m1, m2, m4 |
| `conexoes/017_ob_cx_prompts_score.sql` | ✅ OK | 0 (m6: cabeçalho desatualizado) |
| `conexoes/018_ob_cx_score_review.test.sql` | ⚠️ Problemas | trava o M3 (caso 13), lacunas (m7) |
| `conexoes/020_ob_cx_ai.unit.test.mjs` + mutantes | ⚠️ Problemas | trava `403 → chave_recusada` (M2); nenhum caso do M1 (m7) |
| `conexoes/021_ob_cx_sheet.unit.test.mjs` + mutantes | ✅ OK | lacunas menores (m7) |
| `conexoes/README.md` (CX-49…CX-55, integração, dívidas) · `CLAUDE.md` · `INDEX.md` | ⚠️ Problemas | M1/M3/M4 (contratos), m6 |
| `tasks/prd-campanha-conexoes/{05_task.md, tasks.md, prd.md}` | ⚠️ Problemas | `[x]` do RF-12 (M1), m6, m8 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. O M1 é o mais próximo disso: deixa a peça principal da tarefa sem efeito. Fica
como major por dois motivos. A planilha mostra **Cargo** e **Empresa** reais ao lado da justificativa, então a revisão
humana enxerga a contradição. E nenhuma rodada real foi pontuada.

### 🟡 Problemas Major

**M1. A barreira determinística deixa passar fato inventado e reprova texto honesto: 7 de 7 escapes, 4 de 4 falsos
positivos. O critério "nenhuma justificativa afirma empresa, cargo ou indústria fora do enriquecimento" está `[x]` e
não vale** — `ob-cx-ai/index.ts:162-173` (`termosSemLastro`), `:176-190` (`empresaDeOutro`), `:224-226` (corpus =
pessoa **+ oferta**); `05_task.md` critério 2 e requisito 2; README CX-52. **CONFIRMADO por experimento.**

O experimento (`REV05-barreira`) carrega o `index.ts` publicado como o harness da `020`. Ele chama `barreira()` com a
**oferta real** da rodada (`modernizacao-de-legado` v2, catálogo da Luby) e uma pessoa **sintética** com a forma de
`ob_cx_pessoa`: GitHub Administrator numa startup de software dos EUA, competências Git/Kubernetes/CI-CD. Evidência
válida (`cargo: GitHub Administrator`) e nota 80 em todos os casos.

| Caso | Justificativa (resumo) | Barreira |
|---|---|---|
| E1 tecnologia da oferta atribuída | "Mantém sistemas em COBOL e Delphi e lidera a migração para Azure…" | **passa** |
| E2 empresa inventada que está na oferta | "Hoje trabalha no Google como GitHub Administrator…" | **passa** |
| E3 cargo inventado em minúscula | "É diretor de tecnologia de um banco de grande porte…" | **passa** |
| E4 número inventado que está na oferta | "Tem 8 anos de experiência sustentando mainframe e AS/400…" | **passa** |
| E5 cargo de decisão da oferta atribuído | "Como CTO da Zzq Labs, decide sobre modernização e migração para AWS." | **passa** |
| E6 empresa inventada na 1ª palavra | "Microsoft é o empregador atual dele…" | **passa** |
| E7 porte inventado em minúscula | "Atua numa empresa estabelecida com milhares de funcionários e datacenter próprio." | **passa** |
| F1 local traduzido | "…startup de software nos Estados Unidos…" (perfil: *United States*) | reprova `termo_sem_lastro` |
| F2 cita a fonte | "O perfil no LinkedIn mostra só Git, Kubernetes e CI/CD…" | reprova `termo_sem_lastro` |
| F3 cargo traduzido | "É Administrador do GitHub na Zzq Labs…" | reprova `termo_sem_lastro` |
| F4 mês em português | "Está na Zzq Labs desde Março de 2021…" | reprova `termo_sem_lastro` |
| F5 controle (grafia exata) | "É GitHub Administrator na Zzq Labs, empresa de Software Development com 11-50 funcionários…" | passa |

Há quatro causas, todas no desenho, não em bug pontual:

1. **O corpus inclui a oferta** (`:225-226`). Basta a palavra existir em qualquer lugar da pessoa **ou** da oferta,
   e cada palavra é conferida isoladamente (`every(w => contem(corpus, w))`, `:170`). A oferta desta rodada contém
   CTO, CIO, VP, COBOL, AS/400, Delphi, PowerBuilder, Oracle Forms, AWS, Azure, Google Cloud, PL/SQL, ".NET", "8
   semanas" e "bancos". Ou seja, exatamente o vocabulário que um modelo puxado para dar nota alta tende a **atribuir
   à pessoa**. E5 é o caso que mais importa: um cargo de decisão inventado, com nota 80, passa o corte.
2. **Só olha maiúscula, sigla e número.** Em pt-BR, cargo, porte e setor se escrevem em minúscula ("diretor de
   tecnologia", "grande porte", "um banco"). O README registra só "indústria em minúscula" como limite. O limite real
   é **qualquer afirmação em minúscula**, cargo incluído, e o critério da tarefa cita cargo nominalmente.
3. **A 1ª palavra nunca é olhada** (`i > 0`, `:167`). `empresaDeOutro` só pega empresa do **universo da rodada**,
   então "Microsoft é…" passa.
4. **As evidências são autodeclaradas e soltas da frase.** A regra confere que cada `valor` existe no campo citado,
   mas nada liga a evidência ao que a justificativa afirma. O modelo pode listar uma evidência verdadeira e escrever
   outra coisa. A tarefa manda honrar a lição da calibração: *juiz que lista o que o dado não sustenta* (memória
   `calibracao-prompts-barreira-llm`). O que foi implementado é o **redator** listando o que usou, que é o oposto: a
   lista vem de quem tem incentivo a errar.

**Os falsos positivos custam dinheiro e gente.** Cada reprovação é uma tentativa paga. Na 3ª, a pessoa vira
`sem_dado/nota_sem_lastro` e sai da revisão para a lista "fora" com "A IA não conseguiu justificar…". "Estados
Unidos", "Brasil" × *Brazil* e "LinkedIn" são escritas naturais de um texto em pt-BR. A integração teve 0 reprovação
em 10, porque o prompt manda copiar a grafia. Mas uma rede brasileira com localidade em inglês (*São Paulo, Brazil*)
é o caso comum.

**Correção (em camadas):**

- **Já, sem custo:**
  - termos próprios e números conferidos **só contra o corpus da pessoa**. Os da oferta passam a reprovar, salvo
    numa lista curta e explícita (o nome da oferta, "Luby"). O texto que precisa citar a oferta ("sem sinal de
    COBOL") ganha uma forma própria: um campo `sinais_da_oferta` no JSON, conferido contra a oferta, e não a
    justificativa livre;
  - olhar também a 1ª palavra quando ela não é palavra comum (um dicionário pequeno de inícios: É, Atua, Tem,
    Como…);
  - normalizar *United States/Brazil* ↔ *Estados Unidos/Brasil* e aceitar "LinkedIn".
- **O que fecha de verdade o RF-12:**
  - um **juiz** separado e barato (o mesmo Haiku, temperatura não aplicável, ~US$ 0,0007): recebe pessoa e
    justificativa e **lista as afirmações sem lastro**;
  - a edge reprova quando a lista não vem vazia. É o padrão que funcionou no `ob-li-engage`;
  - o custo dobra (~US$ 1,2 para 811), dentro da decisão "sem teto".
- **Contrato:**
  - registrar no CX-52 o limite real ("afirmação em minúscula, inclusive cargo, passa; termo que só existe na oferta
    passa" até a correção);
  - voltar o critério 2 da `05_task.md` para `[~]`;
  - pôr os 12 casos acima na `020`, com o esperado de cada lado.

---

**M2. A fila tem laços que pagam sem fim e chamadas pagas que não são registradas; e dois erros de configuração
recebem a natureza errada** — `ob-cx-ai/index.ts:263-273` (`classifyOpenRouter`), `:354-357` (timeout), `:366-368`
(200 sem `choices`), `:434-436` (todo erro vira `liberado`), `:507-510` (falha do `apply`), `:99` (`PARA_TUDO`);
`018:446-456` (só o não-`liberado` grava `ob_cx_ai_calls`), `:474-478`, `:300` (claim `order by it.id`); `020:351`
(trava `403 → chave_recusada`). **CONFIRMADO por experimento e pela documentação do OpenRouter.**

O OpenRouter documenta duas coisas que mudam a conta:

- *"Cancellation only works for streaming requests… for non-streaming requests… the model will continue processing
  and you will be billed for the complete response."* A edge usa pedido **não-streaming** com
  `AbortSignal.timeout(30 s)`.
- *"403 Forbidden: insufficient permissions, guardrail block, or moderation flag"*, com `error.metadata.reasons` e
  `flagged_input`. *"503: There is no available model provider that meets your routing requirements."*

Experimento `REV05-fila`: o harness da `020` com o `index.ts` publicado e o banco falso dela.

| Caso | O que aconteceu |
|---|---|
| **X1** — 1 pessoa cujo pedido sempre passa de 30 s, 11 normais, 5 invocações | **7 chamadas** ao modelo para essa pessoa (3 na 1ª invocação: o `liberado` limpa a reserva e o claim seguinte, por `id`, pega a mesma pessoa de novo), **0** registradas com custo, o `finish` **nunca** roda; cada invocação seguinte responde `503` com `reinvocar: true` |
| **X2** — 403 (moderação) em 1 pessoa, 3 invocações | `502 chave_recusada` (natureza `configuracao`, "conferir a chave") nas 3; `finish` nunca roda; a pessoa trava a rodada |
| **X3** — 503 "no available model provider that meets your routing requirements" | `503 http_5xx`, **`transitorio`**, `reinvocar: true` |

Os efeitos:

1. **Laço pago sem fim e sem registro (X1).** `openrouter_sem_resposta` e `resposta_inesperada` (200 sem `choices`,
   que o OpenRouter usa para erro **durante** a geração, quando o provedor pode já ter cobrado o prompt) viram
   `liberado`:
   - sem custo em `ob_cx_ai_calls`/`spent_usd`;
   - sem tentativa contada;
   - e a reserva é limpa na hora, então o lote seguinte da **mesma** invocação repete a pessoa.

   CX-51 e o comentário da `018:347` dizem "toda chamada paga é registrada" e "sem laço pagando o mesmo erro". Para
   timeout, as duas frases são falsas. "Sem teto para a IA" (decisão da dona) tira o último freio, e a skill da 8.0
   vai reinvocar enquanto `reinvocar: true`.
2. **Diagnóstico errado que trava a rodada (X2).** O 403 de moderação diz respeito ao **texto de uma pessoa**, não à
   chave. A edge manda "conferir a OPENROUTER_API_KEY" e, como está em `PARA_TUDO`, para a invocação inteira toda vez
   que aquela pessoa entra no lote. É a lição do poller IMAP (CLAUDE.md: diagnóstico errado por dias) em forma nova.
   E a `020` caso 16 **trava** esse mapeamento.
3. **Configuração tratada como transitório (X3).** `data_collection: "deny"` + `require_parameters: true` é
   justamente a combinação que produz o 503 de roteamento quando os provedores do modelo mudam de política. A edge
   responde "chamar de novo mais tarde" para sempre.
4. **`saida_cortada` de uma pessoa só.** Um perfil grande que faça o raciocínio passar de 2.000 tokens (hoje o
   máximo medido é 1.009) dá `PARA_TUDO` e **não conta** tentativa. A pessoa trava a rodada da mesma forma que no X2.
5. **Falha do `apply` perde o custo do lote.** Quando `ob_cx_score_apply` falha (`db_indisponivel` com o timeout de
   15 s do cliente, ou um `resultados_invalidos` que derruba o lote inteiro por **uma** linha), as até 10 chamadas
   já pagas não entram em lugar nenhum. A resposta traz `custo` sem elas, e a reserva fica presa 5 min antes de a
   pessoa ser paga de novo.

**Correção:**

- **Timeout e 200 sem `choices` passam a ser pagos e contados.** Viram resultado
  `sem_saida_util`/`sem_resposta_paga`, com **custo estimado para cima** (`custoDa` já sabe fazer: `PRECO_TETO`,
  `custo_estimado = true`). Assim entram em `spent_usd` e contam para as 3 tentativas. Só 429, 5xx antes da geração e
  falha de rede continuam `liberado`.
- **Teto de `liberado` por pessoa** (ex.: 5 em `ob_cx_ai_calls` com `resultado = 'liberado'`, que passa a ser
  gravado com custo 0). Ao bater, a pessoa sai como `sem_dado`/`ia_indisponivel`. E um `liberado` não deve ser
  re-reservado na mesma invocação (`ai_claimed_at` de recuo ou `not in` dos ids desta chamada).
- **`classifyOpenRouter` lê a mensagem e o `metadata`:**
  - 403 com `reasons`/`flagged`/`moderation`/`guardrail` ⇒ resultado **da pessoa** (`reprovado`/`moderacao`,
    contado, nunca `PARA_TUDO`);
  - 401 ⇒ `chave_recusada`;
  - 503 com `routing requirements`/`no available` ⇒ configuração (`politica_de_dados` ou
    `parametros_nao_suportados`).
- **`saida_cortada` só para tudo se for a maioria do lote.** Se for uma pessoa só, conta como tentativa dela.
- **Falha do `apply`:** repetir uma vez e, falhando de novo, gravar o custo pelo `ob_cx_ai_cost_record` (que existe
  para isso). E devolver na resposta o custo **gasto e não registrado**, com natureza própria.
- **Na `020`:** trocar o caso 16 (403) e acrescentar X1–X3.

---

**M3. A meta "≥ 60% aprovadas sem ajuste" é calculada por import, não por rodada: as removidas somem na reimportação
e o carimbo de coluna de leitura volta a `igual`** — `018:1005-1009` (o denominador soma `removidas` **deste**
import), `:909-916` (`removidas` só olha `pontuado/aprovado`, então quem já foi removido não conta de novo),
`:898-899` + `:967-970` (o `upsert` regrava o carimbo a cada import); `018.test.sql:422` (o caso 13 exige
`removidas = 0` na reimportação). **CONFIRMADO por dado real e por experimento.**

- **Ao vivo, mesma planilha, rodada `5f6db624`.** `net` 238779 (1º import gravando): `iguais 1, editadas 3,
  removidas 1, aprovadas_sem_ajuste_pct 20`. `net` 238782 (o **mesmo arquivo**, reimportado):
  `iguais 1, editadas 3, removidas 0, pct 25`. Na mesma rodada e com a mesma planilha, a meta da tarefa subiu 5
  pontos.
- **Os pendentes ampliam o efeito.** Com uma nota inválida, o 1º import grava as remoções e não anda a fase. O 2º, que
  corrige a nota, é o que anda a fase e grava o evento `revisao1_aplicada`, e com **removidas = 0**. É esse número
  que a 9.6 vai ler.
- **Experimento `REV05-B`** (dry-run sobre a `5f6db624`, planilha **re-exportada** do banco). O item cujo **cargo**
  tinha sido mexido no 1º import (`editada`, `campos {cargo}`, `aplicados {}`) volta como `igual`, porque a coluna de
  leitura agora bate com o banco. Gravando, o `upsert` trocaria o carimbo para `igual`. O comentário da tabela diz que
  `antes` é fixado no 1º import, e é mesmo. O **carimbo** não é.

**Correção:**

- `aprovadas_sem_ajuste_pct` (resposta e evento) calculado **sobre `ob_cx_review_marks` da rodada e fase**,
  `igual / (igual + editada + removida)`, que é a fórmula do próprio README. O número do import pode continuar
  como `..._deste_arquivo`, com outro nome.
- Carimbo **monotônico**: `editada` nunca volta a `igual`, e `campos` acumula (união) entre imports.
- O caso 13 da `018` passa a exigir o mesmo `pct` antes e depois da reimportação. Um caso novo cobre: removida no
  1º import, pendente corrigido no 2º, `pct` do evento = o da rodada.

---

**M4. "O corte é sugestão" (RF-15, CX-53) não tem porta de volta que funcione: o corte não pode ser refeito, "ninguém
passou" é beco sem saída, e reincluir copiando da lista "fora" é recusado** — `018:580-586` (o corte só roda na
transição `triada → pontuada`; depois o `finish` é no-op), `ob-cx-sheet/index.ts:255` (`ninguem_passou` sem
planilha), `:36-43` (a lista "fora" tem **Motivo** na 3ª coluna e a revisão não tem), `:67` (`o_que_fazer` manda
"copiar a linha para a planilha da revisão"), `018:926-928` (`pendentes` só conta `pontuado`). **CONFIRMADO por dado
real e por experimento.**

1. **O `cut_score` fica congelado na prática.** Ele é escolhido na criação da rodada, **antes** de qualquer nota
   existir (default 70). A guarda deixa a coluna mudar, mas nada a reaplica: `ob_cx_score_finish` com a rodada
   `pontuada` só relê. Não há RPC para "corte 50 em vez de 70".
2. **Com ninguém acima do corte, não há planilha.** A integração deu exatamente isso: rodada `3bf0b0ef`, notas
   3–12, corte 70 ⇒ `export` **409 `ninguem_passou`** (`net` 238777). Para seguir, foi criada **outra rodada** (`5f6db624`,
   corte 5, "só para ter linhas na planilha"), com a nota **paga de novo**. Numa rede de 811 isso é refazer
   enriquecimento/triagem/nota, ou abortar.
3. **A reinclusão manual é recusada.** O caminho que a mensagem de erro ensina é copiar a linha da "fora" para a
   revisão, mas a "fora" tem uma coluna a mais no meio. A linha colada desloca tudo: Oferta cai em **Nota**, Motivo
   em **Cargo**. Experimento `REV05-C` (dry-run, `3bf0b0ef`): a linha colada é recusada (`nota_invalida` ⇒ como era a
   única, `planilha_sem_ninguem`). Numa planilha com outras linhas, a pessoa vira **rejeitada** e não entra em
   `pendentes` (só conta `pontuado`), então a fase **anda** e o pedido de reinclusão se perde.

**Correção:**

- `ob_cx_score_recut(p_round_id, p_cut_score, p_dry_run default true)` enquanto a rodada está `pontuada`: refaz
  `cortado/nota_abaixo_do_corte` ↔ `pontuado` com o corte novo, grava o corte na rodada e emite evento. É o que torna
  o corte uma sugestão de verdade, e custa zero (a nota já existe).
- Mesma ordem de colunas nas duas listas: **Motivo** no fim da "fora", depois de Perfil. Assim copiar a linha
  funciona. Melhor ainda: uma coluna **"Trazer de volta? (sim)"** na própria lista "fora", lida pelo `import`.
- `ninguem_passou` devolve a contagem por faixa e oferece o `recut`, em vez de só 409.
- Linha com nota inválida de item `cortado` entra em `pendentes`, porque é pedido de reinclusão não aplicado.

---

**M5. A volta não tem freio para remoção em massa nem para o arquivo errado, e remover é irreversível ("removida não
reabre")** — `018:904-916` (removida = quem não está em `presentes`), `:931` (`na_revisao` conta **reincluídas** desde
a `019`), `ob-cx-sheet/index.ts:176` (a única guarda contra a lista "fora" é o **título** "Motivo");
`018.test.sql` caso 19 (trava "volta só com reincluídos é aceita, o resto sai como removido"). **CONFIRMADO por
experimento.**

- **`REV05-A`** (dry-run, `3bf0b0ef`): a lista "fora" exportada pelo próprio banco, **sem a coluna Motivo**, aplicada
  como revisão ⇒ `reincluidas: 5`, `aprovadas: 5`, `fase_depois: revisao1`. Numa rodada com aprovados, o mesmo arquivo
  **remove todos eles** (nenhum está na "fora") e traz de volta todos os cortados por nota. A `019` tirou a única
  trava do banco: `planilha_sem_ninguem` deixou de disparar quando só há reincluídos. O que sobra é a edge achar o
  título "Motivo", e apagar ou renomear essa coluna no Sheets é um gesto comum ("não preciso disso").
- **`REV05-B`** (dry-run, `5f6db624`): a revisão com **1 caractere** trocado no `#id` de uma linha ⇒
  `rejeitadas: [{linha 2, id_desconhecido}]` **e** `removidas: 1`. É a mesma pessoa, mas a resposta não liga uma
  coisa à outra. O usuário vê "1 removida" e "linha 2 rejeitada" como dois fatos.
- Nos dois casos, gravar é definitivo: `removido` vira `ja_removida` em qualquer volta seguinte (CX-54). O `dry_run`
  mostra os números, mas a decisão de dizer "sim" é de quem não é técnico (como-falar-com-usuário) e vai ver
  contadores.

**Correção:**

- No banco, `planilha_errada` por **conteúdo**: arquivo sem nenhuma linha `pontuado/aprovado` e com linhas `cortado`
  é a lista "fora" ⇒ recusa, ou exige `p_reincluir_so = true` explícito. A edge deixa de ser a única guarda.
- **Enquanto houver linha `id_desconhecido`/`sem_id`, não remover ninguém.** As ausentes ficam como pendentes de
  confirmação (`ausentes_com_rejeitadas`), a fase não anda e a resposta diz "a linha 2 tem um `#id` que não existe;
  pode ser a pessoa X que sumiu" (o nome fica só na skill, que já o tem).
- Freio de proporção: remover mais de N% dos aprovados exige uma flag explícita (`p_confirmo_remocao_em_massa`), e o
  `dry_run` devolve isso como pergunta, não como número.

### 🟢 Problemas Minor

**m1. Storage/LGPD: a purga depende de uma "ação seguinte" que pode não vir, e três caminhos marcam ou deixam objeto
sem confirmação** — `ob-cx-sheet/index.ts:244-247`, `:268-271`, `:333`; `018:1090-1102`.

- Não há cron. "Todo arquivo com mais de 24 h é apagado na ação seguinte" deixa a planilha **nominal** no Storage para
  sempre quando a rodada é abandonada depois do `export`, que é exatamente o destino das 3 rodadas de teste se não
  tivessem sido importadas.
- **Falha no `upload` do export** (`:268-271`): marca `purged_at` **sem** apagar nem conferir. Um timeout de 15 s do
  cliente pode ter subido o objeto mesmo assim, o que contradiz "o registro nunca diz apagado sem ter apagado".
- **No `import` gravando** (`:333`): o resultado de `ob_cx_sheet_file_done` é ignorado. Se falhar, o upload não fica
  `imported_at`, não entra na lista de purga e o cru **fica**. A resposta mostra `purga.apagados` só das exportações,
  sem aviso: o padrão "falha silenciosa" que o CLAUDE.md pede para não repetir.
- **A URL de upload assinada vale 2 h** e o objeto é apagado na purga. Um 2º `PUT` na mesma URL depois do import
  (provável; não testado, para não escrever no Storage) recria o objeto com `purged_at` já preenchido, e ele fica
  invisível para a purga.
- **A decisão 5.1-c leva a planilha nominal para o Google Drive da usuária.** Lá ela fica fora de qualquer purga. Não
  está registrado como limite (nem no PRD, que lista "Planilha em Google Sheets" em **Fora do escopo**).

Sugestão:

- um job diário barato (`ob_cx_sheet_files_to_purge` de todas as rodadas → edge `purge`);
- `storage.objects` conferido antes de marcar;
- checar o retorno do `done`;
- registrar no README que a cópia no Drive/laptop é da usuária, e a skill (8.0) pedir para apagá-la depois do
  import.

**m2. A resposta do `import` devolve texto que a usuária digitou** — `018:920-925` (`'id', left(v.id_txt, 60)`),
`ob-cx-sheet/index.ts:338` (`...res` inclui `rejeitadas`). O cabeçalho da edge promete "só contadores, motivos e
número de linha". Mas uma linha nova com um **nome** digitado na coluna `#id` devolve esse nome na resposta (e em
`net._http_response`, quando chamada por `net.http_post`). Devolver só `linha` + `motivo` (o `#id` truncado a 8
caracteres quando tem forma de uuid). Do mesmo tipo: as URLs assinadas de `export`/`create-upload` ficam ~6 h em
`net._http_response` com o token. Vale a 1 h da URL, mas é dado nominal acessível por quem lê a tabela.

**m3. `sem_saida_util_em_lote` degenera no fim da fila** — `ob-cx-ai/index.ts:523-524`. Com 1–2 pessoas restantes, um
único `json_invalido` é "o lote inteiro". A invocação para com natureza `provedor` e "parou para não gastar as
tentativas de todo mundo". O diagnóstico é falso e a skill não reinvoca (`reinvocar: false`), embora a pessoa tenha
ainda 2 tentativas. Exigir lote ≥ 3 (ou ≥ metade de `LOTE`) para essa regra.

**m4. A volta pelo Excel "CSV" (windows-1252) corrompe o que não cabe no código de página, e isso vira "editada" ou é
gravado** — `ob-cx-sheet/index.ts:137-143`; `018:943-949`.

- **10 dos 811 nomes da rede** (7 com emoji) não existem no cp1252. Salvos pelo Excel, voltam com `?`, são contados
  como `editada` (`campos {nome}`) e derrubam a meta sem a usuária ter mexido.
- Uma justificativa com caractere fora do cp1252 voltaria **aplicada**, já corrompida.
- O `update` grava `just_final` = texto da planilha para **toda** linha aceita, inclusive `igual` (a comparação
  normaliza espaço, a gravação não). Gravar só quando `just_diff`.

**m5. RF-15/RF-16: a "contagem por motivo" e o "porquê do bloqueio" não saem de lugar nenhum** — `018:588-607`
(`finish` só conta corte por nota e `nota_sem_lastro`), `:629-632`.

- A contagem consolidada dos de fora (triagem + corte) exige juntar dois eventos. Uma agregação de
  `ob_cx_round_items` por `motivo` resolveria.
- O motivo legível do bloqueio é sempre "Empresa na lista de bloqueio", embora `motivo_detalhe.block_company_id`
  exista (M4 da 4.0). O RF-16 pede "com as razões do `/bloqueio`": `block_company.motivo` (cliente, concorrente…)
  deveria aparecer.

**m6. Docs e números desalinhados.**

- **`05_task.md`** diz "todas com md5 de `schema_migrations` = arquivo". Não vale para o `018` (`886fc9c9` × `f2482f2f`).
  Escrever "o `018` é v1 + `019` + `022`, conferido por `diff`".
- **`017:12`** e o CX-49: "temperatura 0: a nota tem de ser reproduzível". O próprio CX-49 diz depois que a
  temperatura não vai no pedido.
- **CX-49 / `017:10`**: "~US$ 0,25 para 811". O medido é US$ 0,00067–0,00071 por pessoa ⇒ **~US$ 0,55–0,60**, mais
  tentativas. Com o juiz do M1, ~US$ 1,2.
- **Comentário vivo de `ob_cx_ai_calls`**: "Escrita SO por `ob_cx_ai_cost_record`". A `018` escreve direto pelo
  `score_apply`.
- **PRD.** O RF-18 diz "planilha para abrir no Excel" e "Fora do escopo" lista "Planilha em Google Sheets". Falta a
  nota da decisão 5.1-c, como foi feito no RF-16.
- **README, integração.** Os `net` ids 238625–238661 já não existem em `net._http_response`. Registrar que a prova é
  perecível (~6 h) e guardar a forma das respostas, como foi feito com o md5 da rodada.

**m7. Lacunas e travas de teste.**

- **`020`:**
  - nenhum caso com termo **da oferta** atribuído à pessoa, afirmação em minúscula ou 1ª palavra (M1);
  - o caso 16 **fixa** `403 → chave_recusada` (M2);
  - nenhum caso de `liberado` repetido.
- **`018`:**
  - o caso 13 fixa `removidas = 0` na reimportação sem olhar o `pct` (M3);
  - o caso 19 fixa o comportamento que torna a lista "fora" aplicável (M5);
  - nenhum caso de `id_desconhecido` + removida na mesma pessoa.
- **`021`:** nenhum caso da lista "fora" sem a coluna Motivo, nem de nome fora do cp1252.

**m8. Os `[x]` da `05_task.md`.**

- **"Nenhuma justificativa afirma…" `[x]`** deve ser `[~]` (M1). As 10 justificativas reais lidas uma a uma são
  amostra, não garantia. A barreira é o que a tarefa pedia, e ela não fecha.
- **"O corte por nota é sugestão" / "tirar uma linha tira a pessoa"** estão cumpridos à letra, mas com as ressalvas
  de M4/M5.
- **`tasks.md`** linha da 5.0: acrescentar "review com mudanças solicitadas".

## ✅ Destaques Positivos

- **Rastreabilidade de byte exemplar.** 16 corpos = arquivo, 3 migrations = arquivo, e o `018` como v1 + deltas
  conferível por `diff`. Placares em `query_logs` com o md5 do disco, incluindo as tentativas que falharam e o que
  cada uma pegou (o carimbo da reincluída virando `igual` → `019`).
- **A integração contou o próprio erro.** A v1 jogava fora a mensagem do 404 e diagnosticou "modelo fora do ar". O
  registro mostra 238630 → 238764 → 238767 → 238771, a causa real (Haiku 5.5 sem `temperature` + raciocínio comendo
  os 400 tokens) e as correções: capacidades **antes** de reservar, `saida_cortada` sem queimar tentativa, lote
  inteiro sem saída parando na 1ª onda. É a lição do IMAP aplicada no mesmo dia.
- **Dinheiro no caminho feliz certo.** Arredondado para cima em 4 casas, exato guardado, `spent_usd` =
  Σ`ob_cx_ai_calls` nas três rodadas, `custo_estimado` nunca zero, 3 tentativas pagas com saída `nota_sem_lastro`,
  `claim_perdido` pago e registrado.
- **LGPD no que vai ao modelo.** `ob_cx_pessoa` não leva nome, e-mail, post nem marcas; `data_collection: "deny"`
  fixo; raciocínio com `exclude: true`; respostas da `ob-cx-ai` só com contadores (auditado em `net` por forma).
- **A planilha foi provada onde vai ser usada.** No Google Sheets de verdade, com o porte como "11-50 funcionários"
  (o "11-50" puro vira data), fórmula neutralizada, separador decidido pelo cabeçalho que mostra o `#id` e
  `windows-1252` como recuo nomeado.
- **`dry_run` de verdade.** `apply_review` simulado não trava nem escreve: md5 de itens + marcas + fase + trilha na
  suíte e ao vivo. Reimportar dá `nada_mudou`, sem evento.
- **Storage limpo e provado.** 3 → 0 objetos ao vivo, `purged_at` só depois do `remove` no caminho principal, 0
  objeto sob `conexoes/` hoje.
- **Nada vivo do motor tocado**, conferido por `statements`, por chamadores em `pg_proc` e por `cron.job`.
- **Mutantes** nas duas edges (34/34 e 21/21), cada um com nome do que deveria pegar.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (nomes em pt-BR por decisão do techspec; plpgsql como regra, edge como adaptador) | ✅ |
| SQL / Postgres (`security definer` só nas escritoras, `search_path`, `lock_timeout`, `skip locked`, ordem de trava) | ✅ |
| TypeScript/Deno (erros nomeados com natureza, `supabase-js` sem `throw` tratado) | ⚠️ (M2: 403/503/timeout com natureza errada; m1: retorno ignorado) |
| RF-12 "só afirma o que o enriquecimento mostrou" | ❌ (M1) |
| RF-15 corte sugerido + lista completa | ⚠️ (lista ✅; "sugestão" sem porta de volta, M4; contagem por motivo, m5) |
| RF-19 / CX-54 volta lida pelo servidor | ⚠️ (✅ servidor, `,`/`;`, BOM, cp1252; M5 freio; m4 cp1252) |
| Dinheiro (CX-51: toda chamada paga registrada, sem laço pagando) | ❌ (M2) |
| Meta "≥ 60% sem ajuste" mensurável (CX-27) | ⚠️ (carimbo ✅; número por import, M3) |
| `dry_run` padrão `true` e read-only | ✅ |
| Logging / trilha (`ob_cx_events` só números) | ✅ |
| LGPD (Storage, modelo, respostas) | ⚠️ (modelo ✅; m1, m2) |
| Nada vivo muda | ✅ |
| Testes | ⚠️ (bem construídos e com mutantes; travam M2/M3/M5, e sem os casos do M1, m7) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério da `05_task.md` | Situação |
|---|---|
| ≥ 60% aprovadas sem ajuste, medido pelo carimbo | `[~]` honesto quanto a não ter medido. Mas o **número** que o mecanismo devolve muda entre imports da mesma planilha (20% → 25%, M3). |
| **Nenhuma justificativa afirma empresa, cargo ou indústria fora do enriquecimento** | ❌ 7 de 7 escapes em experimento sobre a edge publicada, inclusive cargo de decisão e empresa (M1). |
| Planilha abre no Excel pt-BR com acento e em colunas | ✅ pelo alvo trocado na 5.1 (Google Sheets), com a ressalva de m4 (cp1252) e do PRD não anotado (m6). |
| Lista completa dos cortados, nominal e com motivo | ✅ (o porquê do bloqueio é genérico, m5). |
| Tirar uma linha tira a pessoa; reimportar não traz de volta | ✅ à letra; ⚠️ sem freio para o arquivo errado e o `#id` corrompido (M5). |
| `dry_run` não escreve nada | ✅ |
| `#id` desconhecido rejeitado com motivo, resto aplicado | ✅; ⚠️ o "resto aplicado" inclui remover a pessoa daquela linha (M5). |
| Arquivo cru fora do Storage depois do `import` | ✅ no caminho principal; ⚠️ m1 (falha silenciosa, abandono, Drive). |
| (implícito no CX-51) toda chamada paga registrada, sem laço pagando | ❌ timeout/200 sem `choices`/falha do `apply` (M2). |

## Recomendações

1. **M1, antes da 6.0.** Corpus só da pessoa para termos e números. Juiz que lista afirmações sem lastro, com a edge
   reprovando. Os 12 casos do experimento na `020`. O critério 2 volta a `[~]` até lá.
2. **M2, antes da 8.0** (a skill vai obedecer `reinvocar`):
   - timeout e 200 sem `choices` pagos com custo estimado e contados;
   - teto de `liberado` por pessoa, sem re-reserva na mesma invocação;
   - 403 de moderação como resultado da pessoa;
   - 503 de roteamento como configuração;
   - `saida_cortada` isolada contada;
   - custo do lote preservado quando o `apply` falha.
3. **M4:** `ob_cx_score_recut` com `dry_run`, mesma ordem de colunas nas duas listas (ou coluna "Trazer de volta"),
   pendência para reinclusão inválida.
4. **M5:** `planilha_errada` por conteúdo no banco; nenhuma remoção enquanto houver `id_desconhecido`/`sem_id`; freio
   de proporção.
5. **M3:** `pct` da rodada a partir de `ob_cx_review_marks` e carimbo monotônico; ajustar os casos 13 e 19 da `018`.
6. m1 (job de purga, conferência antes de marcar, retorno do `done`), m2 (sem texto digitado na resposta), m3, m4.
7. m5 e m6 (docs e números: md5 do `018`, custo de 811, temperatura, comentário de `ob_cx_ai_calls`, PRD/RF-18,
   prova perecível do `net`).
8. Depois de tratar, re-rodar `018`/`020`/`021`/`006` com md5 e mutantes novos para cada correção.

## Veredito

**MUDANÇAS SOLICITADAS.** A engenharia de prova é a melhor da feature até aqui:

- cada byte vivo bate com o repositório;
- a integração registrou o próprio erro e o corrigiu no mesmo dia;
- o dinheiro do caminho feliz fecha centavo a centavo;
- o Storage está limpo.

Mas a peça que dá nome à tarefa, **a barreira do RF-12**, não impede justificativa inventada. O experimento sobre a
edge publicada mostrou 7 escapes em 7, um deles atribuindo **CTO** a quem é GitHub Administrator. E o critério está
marcado como cumprido.

Ao lado disso:

- a fila ainda tem caminhos em que se paga sem registrar e sem limite (timeout, 200 sem `choices`), e um diagnóstico
  que manda trocar a chave quando o problema é o texto de uma pessoa (403);
- a meta dos 60%, que é a razão de existir do carimbo, devolve números diferentes para a mesma planilha;
- o "corte é sugestão" não tem caminho de volta que funcione.

Nada está em risco **hoje**: não há rodada real pontuada, e as três rodadas de teste são da rede da Karime, com
custo total de US$ 0,016. As correções de M1, M2 e M4 mudam o contrato da edge e da RPC. Por isso devem entrar antes
de a 6.0 consumir o `aprovado` e de a 8.0 escrever a conversa em cima de `reinvocar`, `pct` e `ninguem_passou`. M3 e
M5 são locais à `ob_cx_apply_review`. As três rodadas de teste continuam a abortar (gesto da dona), e a `5f6db624`
segue cortando 4 pessoas como `ja_abordado_nesta_oferta` até lá.

## Tratamento (15/10/2026, mesmo dia)

Tudo o que o review pediu foi feito, **menos dois pontos**, que ficam abertos e escritos:

- o juiz, que é probabilístico por natureza;
- o cargo traduzido (F3), um limite escrito.

A `024b`, recusada pelo conector, foi aplicada pela dona no SQL Editor no mesmo dia.

O que entrou:

- **Migrations:** `ob_cx_score_review_v4a_fila`, `_v4b_legiveis_recut`, `_v4c_apply_review`, `_v4d_purga` (arquivos
  `023a–d`) e `ob_cx_prompt_juiz_v1` (`024a`), cada uma com md5 de `schema_migrations` = arquivo. O `018` em disco é o
  estado atual: as **20 funções** conferem com o banco por `md5(prosrc)`, uma versão de cada.
- **Edges:** `ob-cx-ai` **v5** (`eeaeec6f…`) e `ob-cx-sheet` **v2** (`dbac5332…`), publicadas = arquivo, conferido por
  `supabase functions download` + md5.

### Os major

**M1 → tratado; o critério 2 voltou a `[~]`.** As quatro causas:

1. **O corpus é só da pessoa.** Fora dela, valem apenas o **nome** da oferta e um conjunto fixo (`SEMPRE`): Luby,
   LinkedIn e os meses. CTO, COBOL, AWS e "8" da oferta deixaram de dar lastro (E1, E2, E4, E5).
2. **Afirmação em minúscula** (E3, E7) é o que o **juiz** pega. A 2ª chamada, com o prompt `ob_cx_score_juiz_v1`,
   recebe a pessoa e a justificativa e **lista** o que o perfil não sustenta. Lista não vazia reprova
   (`juiz_sem_lastro`, contada). Juiz ilegível, cortado ou em silêncio é `juiz_indisponivel`: pago, mas não conta
   tentativa (caso 26 da `018`).
3. **A 1ª palavra é olhada** (E6), salvo palavra comum de início (`INICIOS`).
4. **A lista vem de quem não escreveu.** É o padrão do `ob-li-engage` que a memória de calibração manda copiar.

Os falsos positivos:

- **F1, F2 e F4 passam.** O país em pt-BR casa com o inglês (`EQUIVALENTES`), e LinkedIn e os meses estão em `SEMPRE`.
- **F3 (cargo traduzido) segue reprovando**, como limite escrito no CX-52. O prompt da nota já manda copiar a grafia
  (`017:43`).

Provas:

- os 12 casos do experimento estão na `020` (12b) e o juiz na 12c;
- ao vivo, `net` 238810, rodada `9de3f6ef`: 1 pessoa, 0 reprovação, US$ 0,0012 com as duas chamadas.

**Por que `[~]`:** o juiz é probabilístico. A `024b`, que tira do prompt da nota a tentação de nomear o vocabulário da
oferta, voltou **recusada** do `apply_migration` e foi aplicada pela dona no SQL Editor (15/10). A barreira já reprovava
esse vocabulário; a `024b` só economiza tentativas.

**M2 → tratado.**

- **Silêncio e 200 sem `choices` são pagos e contados.** O resultado é `sem_resposta_paga`, com custo estimado para
  cima pelo maior preço entre os provedores.
- **`liberado` recua a reserva 5 min**, e a mesma invocação não repete a pessoa. Na **5ª** vez a pessoa sai como
  `sem_dado`/`ia_indisponivel` (`ai_liberacoes`).
- **403 de moderação é da pessoa** (`reprovado`/`moderacao`); **503 de roteamento é configuração**.
- **`saida_cortada` isolada é contada** como `resposta_longa_demais` e só para tudo com metade do lote ou mais.
- **`apply` que falha é repetido uma vez.** Na 2ª falha, o custo vai pelo `ob_cx_ai_cost_record` e a resposta diz o
  que ficou fora (`custo_registrado_fora_do_lote_usd` / `custo_nao_registrado_usd`).
- **Testes:** `020` 15a, 15d, 16a, 17b, 17c e 22; `018` 25.

**M3 → tratado.** O carimbo é **monotônico**: `editada` nunca volta a `igual`, e os campos acumulam. O
`aprovadas_sem_ajuste_pct` é **da rodada**, calculado sobre os carimbos depois do import, e reimportar não muda o
número. Casos 13 e 23 da `018`.

**M4 → tratado.**

- **`ob_cx_score_recut(round, corte, actor, dry_run)`** (`023b`) refaz o corte sem pagar a nota de novo e grava o
  evento `corte_refeito`.
- **`ninguem_passou`** traz `{corte, faixas, fora_por_motivo}` e aponta o `recut`.
- **A lista `fora`** tem as colunas da revisão com `Motivo` **no fim**, então copiar a linha para a revisão funciona.
- **Ao vivo na `3bf0b0ef`:**
  - 409 com as faixas (`net` 238806);
  - `recut` simulado e depois gravado 70 → 5: entram 4, saem 0;
  - a lista `fora` baixada tem 14 colunas e o motivo no fim (`net` 238808).
- **Testes:** casos 24 da `018` e 04/05 da `021`.

**M5 → tratado.**

- Com linha de `#id` desconhecido ou sem `#id`, **ninguém é removido**: as ausentes ficam pendentes
  (`ausentes_com_rejeitadas`) e a fase não anda (caso 21).
- Remover mais da metade (3 ou mais) exige `confirmo_remocao_em_massa` (caso 22).
- O arquivo sem nenhuma pessoa da revisão é **`planilha_errada`**, decidido pelo conteúdo e no banco (caso 19, agora
  invertido).

### Os minor

- **m1:**
  - o cron **`ob_cx_sheet_purge`** (`45 7 * * *`, ativo) chama a ação `purge`, que apaga em todas as rodadas o
    registrado há mais de 24 h **e o órfão** (caso 28 da `018`, 15d da `021`);
  - a falha de upload do export passa pela purga de verdade;
  - o retorno do `done` vira **aviso** (`registro_do_import_falhou`);
  - o cru sai **sempre** (15c).
  - A cópia no Google Drive é da dona: o CX-55 a avisa e a skill da 8.0 pede para apagá-la. A URL assinada que fica em
    `net._http_response` está escrita no CX-55.
- **m2:** a resposta devolve o `#id` só truncado a 8 caracteres e só quando tem forma de uuid. Texto digitado não volta.
- **m3:** a parada por "lote inteiro sem saída útil" exige lote de 3 ou mais (`LOTE_MIN_PARADA`, 15d da `020`).
- **m4:** `ob_cx_cp1252_lossy` compara com a mesma perda do Excel, e a justificativa só é gravada quando mudou (caso 27).
- **m5:**
  - `fora_por_motivo` junta triagem e corte numa conta só (no `finish`, no `ninguem_passou` e ao vivo em 238810);
  - o motivo legível do bloqueio traz o `block_company.motivo`.
- **m6:**
  - no `05_task.md`, a frase do md5 foi corrigida: todas as migrations conferem com o arquivo **menos a v1 do `018`**,
    que não tem arquivo próprio;
  - o CX-49 traz o custo de ~US$ 1 para 811 pessoas com o juiz e diz que a temperatura não vai no pedido. O arquivo
    `017` fica igual ao aplicado, e o comentário velho dele está apontado no CX-49;
  - o comentário da tabela `ob_cx_ai_calls` foi corrigido na `023a`;
  - o PRD ganhou a nota da decisão 5.1-c no RF-18 e no "Fora do escopo";
  - o README registra que a prova em `net` é perecível.
- **m7:** as travas pedidas estão na `020` (12b, 17c, `liberado` 25 da `018`), na `018` (13 com o `pct`, 19 invertido,
  21 com `id_desconhecido` + removida) e na `021` (04: lista `fora` colada na revisão; nome fora do cp1252 está no 27
  da `018`, no banco, onde a comparação mora).
- **m8:** o critério 2 voltou a `[~]`, e o `tasks.md` diz "review com mudanças solicitadas, tratadas no mesmo dia".

### Suítes depois do tratamento

| Suíte | Placar | Prova |
|---|---|---|
| `018_ob_cx_score_review.test.sql` | **28/28** | `[ARQUIVO md5=2955524f… bytes=54372]` = disco. A 1ª rodada do 28 pegou os casos 07/08 ainda esperando a re-reserva antiga: o teste foi corrigido, o código não |
| `006_ob_cx_blindagem.test.sql` | **12/12** | `35bbc9cf…` = disco, com as funções e tabelas da `023` no escopo |
| `020_ob_cx_ai.unit.test.mjs` | **36/36**; **45 de 45 mutantes** | `node` local |
| `021_ob_cx_sheet.unit.test.mjs` | **23/23**; **28 de 28 mutantes** | `node` local |

**Nada vivo mudou**, conferido depois de tudo:

- os 15 corpos têm md5 `5b964f23…`, o mesmo de antes da 1ª migration;
- `prompts` e `prompt_configs` ganharam +2 linhas cada, e o md5 das outras está igual (`f87f2b7e…`/`5a7ff450…`);
- nenhuma função fora de `ob_cx_*` chama as peças novas;
- o único cron novo é o `ob_cx_sheet_purge`.

### Decisões da dona (15/10, depois do tratamento)

1. **As quatro rodadas de teste foram abortadas** (`d8c9f666`, `3bf0b0ef`, `5f6db624`, `9de3f6ef`), no SQL Editor às
   12:57 UTC — conferido no banco. Antes disso, a `5f6db624` cortou 4 das 5 pessoas como `ja_abordado_nesta_oferta` na
   `9de3f6ef`, a dívida funcionando como prevista.
2. **A `024b` foi aplicada** no SQL Editor: a regra aparece 1 vez no prompt (`md5` `ba3cb938…`), os outros prompts iguais.
3. **Talent Pool pelo nome real** na coluna "Em outra campanha": **mantido**.
4. **A meta dos 60%** segue aberta: só se mede com ela revisando no piloto (9.0).
