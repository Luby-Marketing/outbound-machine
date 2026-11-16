# Review: Task 4.0 - Aprofundamento dos bons alvos e o Markdown no Storage

**Revisor**: AI Code Reviewer
**Data**: 2026-10-21 (UTC)
**Arquivo da task**: 04_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A 4.0 entrega o que a tarefa pede, e o que foi conferido bate. As três migrations são iguais aos arquivos. A edge publicada
é igual ao arquivo, byte a byte. As suítes SQL rodaram do byte salvo, e as Node eu rodei de novo. O bucket está limpo: 99
objetos, todos com registro, e a lista da purga vazia. O núcleo é bom:

- o `deep` leva o `lido_em` da claim, e o `apply` v5 recusa resumo de outra leitura;
- o resumo tem validador com chaves fechadas, chamado pelo `apply` **e** por um CHECK;
- o gancho sem URL de página lida não existe nem na edge nem no banco;
- o disjuntor também vale para o Sonnet;
- o Markdown só sobe depois do resumo valer;
- o pedido ao Sonnet vai com `data_collection: deny`, `require_parameters` e sem `temperature`;
- as respostas e os eventos só levam contadores.

A integração mediu e corrigiu três defeitos (v7 → v8), e um deles (a guarda `depoisHome`) foi provado ao vivo.

**Por que MUDANÇAS SOLICITADAS.** Achei quatro problemas Major. Um deles reproduzi no código publicado:

1. **O `Crawl-delay` do site trava o aprofundamento** (M1, reproduzido). O sono entre as páginas não olha o prazo. Com
   `Crawl-delay` de 5 s ou mais e uma home com 8 ou mais links elegíveis, a leitura sempre passa do ponto em que o resumo
   ainda cabe. A tentativa paga a home e 4 a 8 páginas e volta `retentar/sem_tempo`, sem nunca chamar a IA. Na 2ª
   tentativa, mesmo resultado, e a empresa nunca ganha resumo. Com `Crawl-delay` alto (60, 3600), o `poll` dorme além da
   parede de 150/400 s, e isso quebra três contratos herdados: tempo, "custo nunca se perde" e o `finally` que solta o worker.
2. **A purga só roda quando há trabalho na fila** (M2). O cron da 5.0 chama o `ob_cx_site_kick`, e o kick só chama a edge
   com `has_work`. Nenhum dos dois olha o bucket. Numa fase sem rodadas, o Markdown vencido (inclusive páginas "sobre" com
   nomes) fica além dos 90 dias do RF-17. A 5.0 não recebeu esse contrato.
3. **O fato do gancho não é conferido, salvo os dígitos** (M3). A ordem de grandeza passa ("21 bilhões" contra um trecho
   com "21 milhões", reproduzido), e também lugar e adjetivo. O README diz "registrado para a 6.3", mas a `06_task.md` não
   tem nada sobre isso. Como a 6.0 vai fazer a copy citar "fato que está num gancho", o fato não conferido vira lastro da
   mensagem (RF-20).
4. **A meta de custo foi relatada como "2 de 3 dentro"** (M4). A Kev da v8 saiu do cache do provedor: 19 páginas em 41 e
   187 ms, com metade dos créditos. Lida do zero, ela custaria ≈ US$ 0,050. Em leitura nova, só a Sicoob ficou dentro
   (0,0447); a Sisprime ficou em 0,0507. Pelo critério da tarefa, o custo ≤ US$ 0,05 **não** foi cumprido com folga, e o
   pior caso (duas chamadas da IA) não foi medido. A decisão é da dona e precisa chegar a ela com o número certo.

Nenhum dos quatro toca produção viva: não há cron e a rodada de teste está inerte. Por isso nenhum é crítico. Mas M1 e M2
precisam estar resolvidos antes de a 5.0 ligar o cron, e M3 antes de a 6.0 escrever a copy.

### Reconferido no banco, na edge e no bucket (só leitura; 21/10, ~11:15–11:45 UTC)

- **Migrations = arquivos.** `md5(array_to_string(statements, E'\n'))` em `schema_migrations` contra o `md5sum` do disco:

  | Migration | md5 | Bytes | Arquivo |
  |---|---|---|---|
  | `ob_cx_site_v4a_prompt_deep` (09:45:19) | `cc7a3b87…` | 5.022 | `044` |
  | `ob_cx_site_v4b_resumo` (09:46:11) | `7df14e56…` | 15.536 | `044b` |
  | `ob_cx_site_v4c_apply_v5` (09:47:33) | `335a2484…` | 27.086 | `044c` |

- **Corpos = arquivo.** Extraí os 7 corpos `$$…$$` da `044b`/`044c` por regex (sem CR) e comparei com `md5(prosrc)`. Os 7
  batem, inclusive `ob_cx_site_apply` `ed087b8e…`. Atributos: os 5 ajudantes são imutáveis, com `search_path` vazio e fechados
  (ACL só `postgres`). A purga é `stable`, `SECURITY DEFINER`, com `search_path = public, pg_temp` e só `service_role`.
- **O diff `apply` v4 (`042e`) → v5 (`044c`)**, corpo contra corpo, tem exatamente os três trechos que o cabeçalho anuncia:
  resumo validado e prefixo da leitura, `storage_prefix` só no deep concluído (sem `coalesce`), e o `do update … where status
  in ('feito','falhou','cancelado')` que reabre o deep, mais o `deep_criado` do dry-run. Nada mais mudou.
- **Os dois CHECKs novos existem e estão validados** (`convalidated = true`).
- **Nada vivo mudou, pelos `statements`.** As três migrations só criam ou trocam funções `ob_cx_site_*`, adicionam dois
  CHECKs em `ob_cx_sites`, inserem as duas linhas novas do prompt e revogam ou concedem nas funções novas. Hoje: 480 funções
  fora do prefixo, 50 crons, 32 no prefixo. ⚠️ A foto `c1001a4c…`/`08f6879d…` do README não é reproduzível: a fórmula não foi
  registrada, e tentei seis variantes sem chegar ao mesmo md5 (m10).
- **Edge publicada = arquivo.** O `get_edge_function` foi salvo em arquivo (108.942 caracteres de JSON) e comparado em
  Python: **v8**, `verify_jwt=false`, `index.ts` com **104.677 bytes e md5 `d1ba54a4…`**, idêntico ao disco.
- **Suítes do arquivo** (`query_logs`, `%PLACAR%`/`%ARQUIVO md5%`; os md5 impressos = `md5sum` do disco hoje):

  | Suíte | Hora (UTC) | md5 | Placar |
  |---|---|---|---|
  | `044_ob_cx_site_resumo.test.sql` | 10:03:05 | `42065ebb…` (37.515 B) | **11/11** |
  | `006_ob_cx_blindagem.test.sql` | 10:05:17 | `a01cdab4…` (10.725 B) | **12/12** (arquivo sem mudança desde a 3.0) |
  | `042_ob_cx_site_decisao.test.sql` | 10:07:48 | `4fc26c9f…` (45.401 B) | **19/19** |
  | `040_ob_cx_site.test.sql` | 10:13:04 | `0d3719e4…` (91.854 B) | **36/36** (com rollback) |

  Uma tentativa por suíte na janela, sem rodada vermelha escondida. Nenhuma migration foi aplicada depois das 09:47.
- **Node, rodadas por mim** (Node 24.19) contra a v8: `043_ob_cx_site.unit.test.mjs` **75/75** (3,6 s) e
  `043_ob_cx_site.mutantes.mjs` **107 de 107 pegos** (6 min 12 s, com o M0 antes).
- **Integração conferida no banco** (`ob_cx_site_calls`, `ob_cx_sites`, `storage.objects`, `net._http_response`,
  `ob_cx_events`, só em forma):
  - os custos por empresa batem com a tabela do `INTEGRACAO` (Kev v7 0,0534; MadeiraMadeira 0,0569; Softplan 0,0573; Sicoob
    0,0448 com a 1ª tentativa; Sisprime 0,0508; Kev v8 0,0445);
  - os 5 resumos passam em `ob_cx_site_resumo_erro` (null), com 19–20 páginas, nível máximo 3 e nenhuma URL de equipe;
  - há 3 ou 4 ganchos por empresa e 4 aderências em 15;
  - todo `storage_prefix` é igual a `ob_cx_site_prefixo(slug, lido_em)`;
  - **99 objetos `text/markdown` em 5 prefixos, todos com registro, e o número de objetos por prefixo é igual ao de páginas
    do resumo**; `ob_cx_site_purga_lista(1000)` volta vazia; o bucket é privado, com 5 MiB e 0 policies;
  - as 5 respostas dos `poll` (270724…270765) têm 504–545 bytes, todas com 200 e só contadores; o 270765 traz
    `purga: {apagados: 20}`;
  - os eventos `site_*` só têm códigos (≤ 355 bytes);
  - rodada `6457647e`: zero job aberto, `has_work` falso, worker livre, nenhum presumido aberto; não foi tocada.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `edge-functions/ob-cx-site/index.ts` (v8, `d1ba54a4…`, 104.677 B) | ⚠️ Problemas | 8 (M1, M3, m1, m2, m3, m4, m5, m9) |
| `044_ob_cx_site_prompt_deep.sql` (prompt `ob_cx_site_deep_v1`) | ⚠️ Problemas | 1 (m3: pede "lançamento, expansão" como gancho) |
| `044b_ob_cx_site_resumo.sql` (validador, prefixo, chave, equipe, CHECKs, purga) | ⚠️ Problemas | 2 (M2: a purga não diz a ninguém que tem trabalho; m2: a lista de equipe) |
| `044c_ob_cx_site_apply_v5.sql` | ✅ OK | 0 |
| `044_ob_cx_site_resumo.test.sql` (11/11) | ✅ OK | 0 |
| `043_ob_cx_site.unit.test.mjs` (75/75) | ⚠️ Problemas | 1 (o caso 62 só usa `Crawl-delay: 7` com 2 páginas — não vê o M1) |
| `043_ob_cx_site.mutantes.mjs` (107/107) | ✅ OK | 0 |
| `040`/`042` (md5 fixados atualizados) | ✅ OK | 0 |
| `tasks/prd-site-empresa-e-ofertas/INTEGRACAO-site-4-0.md` | ⚠️ Problemas | 3 (M4, m10) |
| `conexoes/README.md` (CX-116…CX-122, Dívidas), `conexoes/CLAUDE.md`, `INDEX.md`, `techspec.md` | ⚠️ Problemas | 3 (M3 "registrado para a 6.3", M4 em CX-122, m10) |
| `05_task.md` / `06_task.md` (contratos para as próximas) | ❌ Faltando | 2 (M2, M3) |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. Não há cron, a rodada de teste está inerte, e nenhum achado perde dinheiro relevante
nem toca campanha viva hoje.

### 🟡 Problemas Major

**M1. O `Crawl-delay` dorme sem olhar o prazo: com 5 s ou mais o deep nunca chega ao resumo (pago, duas vezes), e com
valor alto o `poll` dorme além da parede** — `index.ts:1422`, `:1428-1429`; `parseRobots` `:609-611`.

```ts
const atraso = Math.max(0, Number(rb.crawlDelay ?? 0)) * 1000;          // sem teto
for (const [i, g] of (atraso ? urls.map((u) => [u]) : [urls]).entries()) {
  if (i) await c.ritmo.dormir(atraso);                                   // sem conferir o prazo
  const l = await c4Lote(c, g, nivel < NIVEIS_MAX);                      // a vez falha DEPOIS do sono
```

O laço só para quando o `c4Lote` não consegue mais a vez (`prazo − DEEP_FIM_MS − CHAMADA_MIN_MS` = 49 s), e isso acontece
**depois** do sono. A essa altura o relógio já passou de `prazo − DEEP_FIM_MS` = 52 s. Então `resta(c) < DEEP_FIM_MS` e o
resumo nem começa: `retentar/sem_tempo`, com a home e as páginas já pagas.

**Reproduzido** com o harness da `043` (as linhas 1–248 e as fixtures do deep, contra a v8), uma home com 19 links e o
`Crawl-delay` variando:

| `Crawl-delay` | Desfecho | Lotes pagos | Chamadas da IA | Créditos | Relógio no fim |
|---|---|---|---|---|---|
| 5 | `retentar/sem_tempo` | 8 | **0** | 4,5 | 53 s |
| 7 | `retentar/sem_tempo` | 7 | **0** | 4,0 | 55 s |
| 10 | `retentar/sem_tempo` | 5 | **0** | 3,0 | 56 s |
| 20 | `retentar/sem_tempo` | 3 | **0** | 2,0 | 66 s |
| 3600 | `retentar/sem_tempo` | 1 | **0** | 1,0 | **3.606 s** (`dormir(3.600.000)`) |

(Com 1 e 3 s a IA roda. O desfecho dessas linhas no harness é `sem_lastro` só porque o resumo de fixture cita páginas que
não estavam no lote.)

A consequência é dupla:

- Para um site com `Crawl-delay: 5` ou `10`, valores comuns, e um menu de 8 ou mais links, as 2 tentativas pagas vão embora
  e a empresa termina `tentativas_esgotadas` **sem resumo**. O `retentar` ainda refaz robots, home e lotes.
- Com valor alto, o `setTimeout` real passa dos 150 s da requisição e dos 400 s do worker. O `apply` nunca chega, e o custo
  pago não é gravado: viola "custo nunca se perde". O `finally` (purga, `worker_release` e kick) não roda: viola o m7 da 3.0.
  O lease do worker prende a fila por 420 s, e a claim seguinte repete o mesmo job (a presunção conta tentativa). São duas
  paradas de 420 s e dois presumidos de US$ 0,145 abertos que ninguém liquida.

O caso 62 da `043` usa `Crawl-delay: 7` com **2** páginas, então nunca chega ao sono que estoura. O requisito "`Crawl-delay`
respeitado (lote menor)" está cumprido na letra (o intervalo é respeitado) e quebrado no efeito (o resumo nunca acontece).

*Correção sugerida:* o robots já é lido **antes** de pagar a home do deep, então a decisão pode sair de graça.

```ts
// depois do robotsDe, antes do c4Scrape da home (nada pago ainda)
const passo = Math.max(atraso, c.ritmo.intervalo);
const cabem = Math.floor((c.prazo - DEEP_FIM_MS - CHAMADA_MIN_MS - c.now() - SCRAPE_HOME_ESTIMADO_MS) / passo);
if (atraso > CRAWL_DELAY_MAX_MS || cabem < PAGINAS_MIN_DEEP) return sai("falhou", "crawl_delay_alto"); // sem custo
// e no laço: nunca dormir se, depois do sono, a próxima página e o resumo não cabem
if (i && c.now() + atraso + CHAMADA_MIN_MS > c.prazo - DEEP_FIM_MS) break nivel;
```

Outra saída é ler só as páginas que cabem: menos páginas, nunca pular o intervalo. Na `043`, casos com `Crawl-delay` 5, 10,
30 e 3600 sobre 19 links: a IA é chamada, ou a volta é sem custo; nenhum `dormir` cruza o prazo; `ms` ≤ `PRAZO_MS`. Na
rodada de mutantes, "dorme sem conferir o prazo" e "sem teto do Crawl-delay". Registrar o código `crawl_delay_alto` no
`ob_cx_site_motivo_legivel` ou na planilha, se ele for aparecer para o dono.

---

**M2. A purga do Markdown vencido depende de haver trabalho na fila: o RF-17 ("enquanto o resumo valer") só vale se alguém
chamar o `poll`** — `index.ts:1587-1588` (a purga só no `finally` de um `poll` que tomou o worker); `044b:256-273`.
`ob_cx_site_has_work` e `ob_cx_site_kick` (`041d`) não citam a purga nem o Storage, conferido pelo `prosrc` no banco.

A 5.0 (`05_task.md`, herdado da 2.0) diz que o cron `ob_cx_site_poll` "chama `ob_cx_site_kick()`, que só chama a edge
**com trabalho** (`has_work`)". Logo, quando nenhuma rodada lê site (entre análises, ou depois do piloto), a fila fica vazia,
o kick não chama ninguém e a purga não roda. Ficam no bucket:

- o Markdown de toda leitura que venceu (90 dias);
- o de leitura invalidada pelo `ob_cx_site_reler` sem rodada ativa;
- o de empresa apagada do cache.

É texto inteiro de página, e páginas "sobre" e "quem somos" trazem nomes (m2). O critério da tarefa ("nenhum objeto no
bucket sem o registro; expirado removido") passa na integração só porque houve `poll` logo depois. Nada o garante no regime
do cron. O contrato não foi passado à 5.0: a `05_task.md` não cita a purga.

*Correção sugerida (registrar na `05_task.md`, 5.3, e no CX-119):* o `ob_cx_site_kick` chama a edge **também** quando
`cardinality(ob_cx_site_purga_lista(1)) > 0`. O `poll` sem job já purga (`tomou` é verdadeiro mesmo com a claim vazia). Não
pôr isso no `has_work`, que é "a mesma regra da claim" e que a triagem da 5.0 vai esperar: a triagem não pode ficar presa a
uma purga. Outra saída é um cron diário próprio com `action: "purga"`. A prova é um caso na `040`/`044`: fila vazia mais um
objeto vencido ⇒ o kick chama. No `LGPD-esquecer-pessoa.sql` e no `09_task.md`, hoje `13_task.md` ("Markdown só no bucket privado, com prazo"),
o prazo passa a ser "90 dias + no máximo 1 h", e não "até a próxima rodada".

---

**M3. O `fato` do gancho só tem os dígitos conferidos, e a 6.0 vai usá-lo como lastro da mensagem (RF-20)** —
`index.ts:1331-1332` (`numerosNoTrecho`) e `:1354-1357`. O contrato não está na `06_task.md`.

Reproduzido com `montarResumo` (texto sintético; o validador `resumoErroJS` da `043`, porte da `044b`, devolve `null` para
os três):

| Fato (sintético) | Trecho conferido na página | Resultado |
|---|---|---|
| "Atende mais de 21 **bilhões** de segurados" | "Atendemos 21 **milhões** de segurados" | **aceito** |
| "Faturou R$ 2,6 **bilhões** em 2024" | "Faturamos R$ 2,6 **milhões** em 2024" | **aceito** |
| "**Líder nacional** em seguro digital, **com sede em Curitiba e operação no Chile**" | "Atendemos 21 milhões de segurados" | **aceito** (sem número, nada é conferido) |

A integração já mostrou o terceiro caso ao vivo: a cidade da Sicoob veio do cadastro (Dívidas do README). O README diz
"registrado para a 6.3", mas a `06_task.md` não tem nenhuma linha da 4.0. Só tem os herdados da 3.0, e o grep por "fato",
"paráfrase" e "4.0" não acha nada. A 6.0 diz "Prompt da copy: só fatos da empresa que estão nos ganchos" e "a copy só cita
fato da empresa que está num gancho". Se o `fato` entrar no corpus da barreira (`termo_sem_lastro`), a paráfrase não
conferida vira lastro: "bilhões", "líder nacional" e "Chile" passariam. É o "100% das afirmações com evidência" do PRD.

*Correção sugerida:*

- (a) Na `06_task.md`, como "Herdado do review da 4.0": o lastro da copy é o **`trecho`** (texto da página, conferido) e a
  URL. O `fato` é sugestão, passa pela barreira como qualquer frase da copy e nunca entra no corpus. O `motivo` por oferta
  (texto livre que deduz, Dívidas) não entra no `ob_cx_pessoa` como fato, igual ao M5 da 3.0.
- (b) Na edge, endurecer o barato: número **com a grandeza** (`mil|milhão|milhões|bilhão|bilhões|mi|bi|%`, `R$`/`US$`)
  igual no fato e no trecho. A palavra com maiúscula no meio do fato (lugar, marca, pessoa) também tem de estar no trecho ou
  no nome da empresa. O que não bate cai e conta em `descartados.ganchos`. Na `043`, os três casos acima e um mutante "a
  grandeza não é conferida".

---

**M4. O critério "≤ US$ 0,05 por empresa, medido" não foi cumprido, e o relatório diz "2 de 3 dentro"** —
`INTEGRACAO-site-4-0.md` (tabela "Por empresa" e "Contra as metas"), README CX-122.

Em `ob_cx_site_calls`, a Kev da v8 (claim `4848472b…`) teve os dois lotes em **41 ms e 187 ms**, com **5,25 créditos para 19
páginas**. Na v7, do zero, foram 3,1 s e 5,0 s, com **11,00 créditos** para as mesmas 19. O próprio relatório anota "metade:
páginas no arquivo do provedor", mas soma a Kev como "dentro". Com os créditos de uma leitura nova, a Kev v8 dá 0,011 +
0,00025 + 0,0389 ≈ **US$ 0,050**. Em leitura nova, a v8 fica assim:

| Empresa | Páginas | US$ (leitura nova) |
|---|---|---|
| Sicoob | 19 | 0,0447 ✅ |
| Kev | 20 | ≈ 0,050 (no limite) |
| Sisprime | 20 | 0,0507 ❌ |

Mediana ≈ 0,050, ou seja, no limite, e não abaixo. Além disso:

- o **pior caso** não foi medido: 2 chamadas do Sonnet, quando a 1ª vem sem lastro ou cortada (≈ 0,07–0,09 por empresa);
- o `retentar` refaz a leitura inteira.

A home da 3.0 terminou com "acima da meta — decisão da dona". Aqui a dona vai receber "2 de 3 dentro", quando o número
honesto é "no limite, com uma acima, e sem o pior caso".

*Correção sugerida:*

- Corrigir a tabela, o "Contra as metas" e o CX-122, separando a leitura servida do arquivo do provedor (créditos e duração
  do lote).
- Registrar nas Dívidas a meta não cumprida com folga, com as alavancas para a dona escolher:
  - **cache de prompt** do prefixo fixo: as instruções e o catálogo são ≈ 2,8 mil + ≈ 6 mil caracteres, iguais para todas as
    empresas. O OpenRouter repassa `cache_control` ao Anthropic, e isso economiza ~US$ 0,005–0,007 por empresa (estimativa a
    medir);
  - `TEXTO_DEEP_MAX` em 20 mil;
  - menos páginas no nível 2, que hoje come 17–19 das 20 com o menu da home.
- Medir o pior caso numa empresa, com a 2ª chamada forçada (sem chamada nova paga, se der para reusar a resposta guardada).

### 🟢 Problemas Minor

**m1. A aderência que a conferência tira não é contada: o "resumo conservador" não tem diagnóstico** — `index.ts:1349-1352`,
`:1360-1361`.

`descartados` só tem `evidencias` e `ganchos`. Uma oferta com evidência boa, mas com motivo vazio ou com um número do motivo
fora da evidência, vira `null` (não dá para saber) sem deixar rastro. Reproduzido: duas ofertas descartadas por isso e
`descartados = {evidencias: 0, ganchos: 0}`. A resposta crua do modelo não é guardada (certo, por LGPD). Então os 11 "não
dá para saber" de 15 da integração não se separam entre "o modelo disse" e "a edge tirou". A Dívida do README atribui tudo
ao prompt, sem prova.

*Correção:* `descartados.aderencias` (edge, validador `044b` e os 38 casos). Medir de novo nas 5 empresas antes de calibrar.

**m2. "Página de equipe nunca é lida" é mais estreito do que parece; nome de pessoa chega ao resumo só barrado pelo prompt**
— `index.ts:106` (`EQUIPE`) e `044b:29-37`.

Reproduzido com o `EQUIPE` publicado. `/quem-somos`, `/sobre/nossa-historia`, `/governanca-corporativa`,
`/conselho-de-administracao`, `/corpo-clinico`, `/nossos-medicos`, `/advogados`, `/professores`, `/colaboradores`,
`/especialistas`, `/staff` e `/investidores/administracao` **não** são equipe e são escolhidas. `quem-somos` e `sobre` são
a **2ª prioridade** da escolha. Um gancho com o nome de um diretor, num trecho dessas páginas, passa na edge e no validador
(reproduzido, sintético). A Dívida do README cobre o nome fora de página de equipe. O que falta:

- ampliar a lista (o mesmo texto na edge e na `044b`, e a paridade da `043`/73 pega);
- registrar na `06_task.md` que a barreira da copy não aceita como lastro um trecho com nome próprio de pessoa;
- deixar escrito que o falso positivo do outro lado (`/time-tracking`, `/people-analytics`, `/management-...` de produto) é
  aceito de propósito.

**m3. Blog e notícias são lidos e podem virar gancho, e o PRD põe "blog e notícias como gatilho de mensagem" fora do escopo**
— `index.ts:107` (o `EXCLUIR` não tem `blog`, `noticias`, `news`, `imprensa` nem `press`); `044`, que pede como gancho "um
lançamento, um mercado novo, … uma expansão".

Na integração, a Softplan teve 1 página de blog ou notícia lida, sem gancho dela desta vez (contagem por URL). É uma escolha
de escopo: ou o `EXCLUIR` ganha esses caminhos, ou o gancho de página de blog e notícia é marcado e a 6.0 não o usa. Levar à
dona.

**m4. O lote cortado grava só o custo das linhas que chegaram ("página não entregue não é cobrada" não está provado)** —
`index.ts:87-88`, `:1283`, `:1292`.

Ao abortar o NDJSON, perde-se a linha `summary.cost`. Se o provedor terminar e cobrar o lote mesmo com o cliente
desconectado, o custo fica abaixo do real. Isso vai contra a regra da 3.0 ("custo desconhecido não é zero";
`CREDITOS_DESCONHECIDOS` numa leitura boa sem cabeçalho). A integração não teve lote cortado.

*Correção:* no corte, gravar as páginas pedidas e não entregues ao preço médio por página observado, com o motivo
`lote_cortado_estimado`; ou provar com a doc do provedor e citá-la no CX-121.

**m5. As páginas internas não passam pelo "host e robots a cada salto"** — `index.ts:1205-1220`, `:1276`.

A escolha confere a origem e o robots da URL **pedida**, mas quem segue o redirecionamento de `/servicos` → outro domínio ou
caminho proibido é o provedor. A edge só aceita a linha cujo `url` é a pedida, e não se sabe se o provedor devolve a pedida
ou a final. O herdado da 3.0 (m3/m6) fala das páginas internas.

Do mesmo trecho: a "mesma origem" é estrita (`www.` × raiz). Uma home cujos links são todos do outro host dá um deep de **uma
página** que fica 90 dias como aprofundado.

*Correção:* se o resultado do provedor trouxer a URL final (`redirected_url` ou equivalente), descartar a página de outra
origem ou proibida pelo robots. Tratar `www.`/raiz como a mesma origem para a escolha. Um deep com menos de N páginas leva o
motivo `deep_raso` (ou `retentar`). Casos na `043`.

**m6. O "não" de confiança baixa é aprofundado, mas nada deixa o aprofundamento "virar a decisão" (RF-14)** — `044c`
(o deep só grava `resumo`), `ob_cx_sites.decisao` intocada.

O PRD justifica o RF-14 com "ler mais páginas pode virar a decisão". Hoje o deep produz aderência por oferta e o bom alvo
continua "não". A 7.0 vai mostrar "não é bom alvo" ao lado de "ofertas que encaixam: alta". Hoje há zero casos no cache
(todos os aprofundados são "sim"), mas o caminho vai existir.

*Correção:* decisão da dona, registrada na `07_task.md` ou na `05_task.md`. Por exemplo: aderência alta ou média com
evidência ⇒ a planilha mostra "bom alvo pelo site aprofundado"; ou o deep revisa o `bom_alvo` com motivo em código.

**m7. O cache do provedor torna a "releitura" uma cópia possivelmente velha** — evidência na Kev v8: os lotes em 41/187 ms,
pouco mais de meia hora depois da leitura v7, e a home do deep em 90 ms.

A Kev "relida e reaprofundada" pelo `ob_cx_site_reler` recebeu o arquivo do provedor, não o site de agora. É aceitável para
custo, mas o CX-114 ("ler de novo o site da X sem esperar os 90 dias") promete uma leitura nova.

*Correção:* conferir na doc do provedor se há um parâmetro para ignorar o cache e usá-lo no caminho do `reler` (ou
registrar o limite no CX-114 e na skill: "o site pode vir do arquivo do provedor"). Separar cache × leitura nova nos números
de custo (M4).

**m8. O resumo fica preso às versões das ofertas ativas no momento do deep, por 90 dias** — `index.ts:1347-1352`
(`versao_oferta` = a versão de então).

Uma oferta nova, ou editada depois, não aparece no resumo até a releitura. A rodada usa o `offer_snapshot` congelado
(RF-06), que pode ter outra versão.

*Correção (contrato para a 6.0, no `ob_cx_pessoa`):* casar `oferta_id` e `versao_oferta` com o snapshot da rodada; o que
não casa é "não dá para saber" e nunca "nenhuma". Opcional: o `deeps_faltando` também cria deep quando a oferta da rodada
não está no resumo.

**m9. A edge tem 104.677 bytes: sobram ~15 KB até o teto de ~120 KB do `deploy_edge_function`** — a 4.0 acrescentou
~19,6 KB (a v6 tinha 85.024).

As correções deste review somam 2–4 KB, e a 9.0 vai calibrar. As linhas de comentário são 21,8% dos bytes (22.800).

*Correção:* deixar pronto, antes da próxima mudança, o caminho da CLI (`supabase/functions/ob-cx-site/` no scratchpad,
`--project-ref` explícito, `--no-verify-jwt`; o comando é rodado pela dona). Ou mover o cabeçalho longo para o README, que
já tem o CX-121. Registrar o tamanho no `INDEX.md` como na `ob-cx-ai`.

**m10. Números e processo:**

- "22 das 482 empresas têm slug com `%`" (CX-118 e `044b`): no banco são **21** de 482. Nenhum slug tem `!`, nenhuma chave
  colide e nenhum slug sai da regex da edge (conferido), mas nada impede um slug futuro com `!`. Um CHECK ou um aviso no
  `ob_cx_companies` resolveria.
- "maior arquivo 20,5 KB": o maior é da Sicoob, 21.291 bytes.
- "a purga do mesmo poll apagou os 20 … **antes** do `deep` novo subir os 20 dele": no poll 270765, o deep da Kev subiu às
  11:11:41 e a purga roda no `finally`, **depois**. O resultado é o mesmo, a ordem não.
- A foto "nada vivo mudou" (`c1001a4c…`, `08f6879d…`) não diz a fórmula e não se reproduz. Registrar a consulta junto do
  md5.
- A feature inteira (1.0–4.0) segue **sem commit**: o m14 da 3.0 pediu commit entre tarefas.

## ✅ Destaques Positivos

- **O contrato herdado, item por item, está no código e nas provas:**
  - m1: o `deep` leva o `lido_em` exato da claim. O `apply` v5 compara e cancela `leitura_trocada`/`sem_leitura_da_home`.
    O mutante "lido_em reformatado" é pego.
  - m2: a purga lista o bucket **por pasta de empresa** e pega o prefixo antigo, a empresa sem cache, a leitura sem resumo
    e a invalidada (`044`/10). Ao vivo, apagou os 20 da Kev.
  - m7: o validador com chaves fechadas em todos os níveis, no `apply` **e** no CHECK, devolvendo o código e nunca o valor,
    com 38 casos com paridade TS × SQL.
  - O disjuntor vale para o Sonnet e para o lote (`043`/68–69).
  - 403/502 só viram situação com o código do provedor.
  - O `reler` derruba a validade, e o deep atrasado não grava na leitura nova.
- **"Gancho sem URL não existe" em duas camadas.** A edge só aceita a URL de uma página **lida** e procura o trecho **na
  página daquela URL**, não em qualquer uma. O banco recusa `url_fora_das_paginas`. O defeito do jev na sonda está fechado.
- **O Markdown nunca fica sem registro por desenho.** Ele só sobe depois de o resumo valer. O upload que falha apaga os
  irmãos e o resumo vai sem prefixo. O resumo recusado pelo banco fecha o deep com o mesmo custo e deixa os objetos para a
  purga. O CHECK amarra o `storage_prefix` à leitura.
- **A medida mudou o código, e a mudança foi provada ao vivo.** São os três ajustes v7 → v8: o número do fato no trecho, o
  texto em 24 mil e a guarda `depoisHome`. A Sisprime voltou sem custo no poll 270761. Cada ajuste tem um mutante.
- **O pedido ao Sonnet segue as armadilhas conhecidas:** `deny` + `require_parameters`, sem `temperature`,
  `reasoning: low/exclude`, com 0 token de raciocínio medido em 6 chamadas e `json_schema` strict com `enum` só dos ids
  ativos. Os sinais do perfil ficam fora do resumo da empresa (mutante).
- **LGPD em forma, conferida em quatro lugares:** a resposta (só contadores), os eventos (só códigos), o log (caso 71, com
  sentinela) e o bucket (privado, sem policy, `text/markdown`). Ao modelo vai só o cadastro da empresa.
- **As metas de páginas e ganchos foram cumpridas:** 19–20 páginas, de 3 a 4 ganchos com URL por empresa, zero gancho sem
  URL e 5,5–11,25 créditos (≤ 25).
- **Os mutantes têm qualidade.** São 39 novos, cada um com uma garantia nomeada. Os melhores transformam em teste os
  achados da própria integração: "o número do fato fora do trecho", "a home do deep paga sem vez para o lote" e "o texto
  volta a 32 mil".
- **A integração seguiu as regras da casa:** segredo do Vault dentro do SQL, respostas lidas só em forma, nenhum objeto
  aberto e a rodada da dona preservada.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (`CLAUDE.md`: só `pbvjsixlqnuzcnqahbxu`, segredo em Edge Secret/Vault, sem DROP/TRUNCATE, migrations aditivas, `dry_run` padrão nas RPCs) | ✅ |
| TypeScript/Deno (arquivo único, `handler(req, now, dormir)`, `supabase-js` com `error` conferido, timeout de 8 s no cliente, inclusive Storage) | ⚠️ (M1: sono sem prazo) |
| REST/HTTP (falha fechada, códigos pela natureza, `x-li-secret`) | ✅ |
| Falhas pela natureza (RF-24; disjuntor; 403/502 com código) | ✅ |
| Tempo e orçamento (< 150 s, custo nunca se perde, `finally`) | ❌ (M1) |
| Evidência e RF-20 (gancho com URL, trecho conferido, fato) | ⚠️ (M3, m1) |
| Logging/LGPD (só contadores; Markdown só no bucket privado; prazo de guarda) | ⚠️ (M2, m2) |
| Custo e metas (≤ 25 créditos ✅; ≤ US$ 0,05) | ❌ (M4) |
| Testes (`044` 11/11, `042` 19/19, `040` 36/36, `006` 12/12, `043` 75/75, 107/107 mutantes) | ⚠️ (nenhum caso de `Crawl-delay` que chegue ao prazo; nenhum de grandeza no fato) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério (`04_task.md`) | Situação |
|---|---|
| ≥ 2 ganchos com URL por empresa aprofundada; nenhum gancho sem URL gravado | ✅ 3–4 por empresa; 0 sem URL (edge + validador) |
| Custo por empresa ≤ 25 créditos e ≤ US$ 0,05, medido | ⚠️/❌ Créditos ✅ (5,5–11,25). US$: em leitura nova, 1 de 3 dentro na v8 (a Kev "dentro" saiu do cache do provedor), mediana ≈ 0,050, pior caso não medido (M4) |
| Nenhum objeto no bucket sem o registro; expirado removido | ✅ hoje (99/99, lista vazia, a Kev provou a releitura). ⚠️ "Expirado removido" depende de um `poll`, e no regime do cron não há `poll` sem trabalho (M2) |
| Requisito: `Crawl-delay` respeitado (lote menor) | ⚠️ O intervalo é respeitado, mas com ≥ 5 s e menu de 8+ links o resumo nunca acontece, e um valor alto passa da parede (M1) |
| Requisito: evidência conferida em todos os níveis; gancho sem URL descartado | ✅ (o fato em si não é conferido além dos dígitos — M3) |
| Herdado da 2.0 (m1, M1, m2, m7) e da 3.0 (robots antes do GET, host a cada salto, disjuntor, 403/502, `reler`, tempo) | ✅ quase todos; ⚠️ m7 cobre a URL de equipe e não o nome (m2); os saltos das páginas internas são do provedor (m5); o tempo quebra com `Crawl-delay` (M1) |

## Recomendações

1. **M1 primeiro.** Edge v9: a decisão sobre o `Crawl-delay` antes de pagar a home do deep, e nenhum sono que cruze
   `prazo − DEEP_FIM_MS`. Casos 5/10/30/3600 na `043` e dois mutantes. Sem chamada paga nova: o harness basta.
2. **M2 junto, antes de a 5.0 ligar o cron:** o kick também chama a edge quando a lista da purga não está vazia, sem mexer
   no `has_work`. O contrato vai na `05_task.md` (5.3) e no CX-119, e o caso na `040`/`044`.
3. **M3:** registrar na `06_task.md` o "Herdado do review da 4.0" (lastro = `trecho`, nunca `fato`; motivo por oferta não é
   fato; nome próprio no trecho não é lastro; versão da oferta, m8). Na edge, a grandeza e as palavras com maiúscula do fato
   no trecho. Casos e um mutante na `043`.
4. **M4:** corrigir o `INTEGRACAO`/CX-122 separando o cache do provedor, registrar a meta como dívida com o número honesto e
   levar à dona as alavancas (cache de prompt, 20 mil caracteres, menos páginas). Opcional: medir uma empresa com a 2ª
   chamada.
5. **m1** (descartados por aderência) antes de calibrar o "resumo conservador". **m2/m3** (lista de equipe, blog e notícias)
   com a dona, porque mudam a cobertura. **m4/m5** (custo do lote cortado, salto do provedor, `www.` × raiz) na mesma v9.
6. **m6, m7, m8:** registros e decisões (RF-14 com a dona; o `reler` × cache do provedor; versão da oferta para a 6.0).
7. **m9, m10:** caminho da CLI pronto, números do relatório corrigidos, fórmula da foto "nada vivo", commit da feature até
   aqui.
8. Depois do tratamento: `043` e mutantes de novo, `044`/`040`/`042`/`006` pelo envelope, a v9 conferida por bytes, e só
   então marcar a 4.0 no `tasks.md`. A rodada `6457647e` continua com a dona.

## Veredito

**MUDANÇAS SOLICITADAS.** O que foi conferido bate:

- as migrations, os corpos, o prompt e a edge são iguais aos arquivos;
- as suítes passam (11/11, 19/19, 36/36, 12/12 do byte salvo; 75/75 e 107/107 rodados por mim);
- o bucket está sem órfão;
- o contrato herdado está honrado;
- a LGPD em forma está conferida;
- a integração corrigiu o que mediu.

Impedem a aprovação dois defeitos que a 5.0 vai herdar no instante em que ligar o cron:

- o `Crawl-delay` que tira o resumo de toda empresa que o declara e pode travar o worker (M1, reproduzido);
- a purga que só roda com trabalho na fila (M2, LGPD).

Impedem também dois pontos que a 6.0 e a dona vão ler como verdade:

- o fato do gancho, que não é conferido e iria para a mensagem como lastro (M3);
- a meta de custo, relatada como quase cumprida, quando está no limite e com o pior caso de fora (M4).

As correções cabem numa edge v9, num ajuste do kick (a migration da 5.0 pode levar), em registros na `05`/`06_task.md` e
na correção do relatório. Nenhuma pede chamada paga nova.

## Tratamento (21/10/2026, executor — decisões da sessão principal)

**Banco — duas migrations novas** (nenhum DROP, nenhum TRUNCATE; só funções do prefixo `ob_cx_site_` e uma linha de dado):

- **`ob_cx_site_v4d_review`** ([`044d`](../../044d_ob_cx_site_review_4_0.sql), 12:02 UTC, `9aee9dad…`, 14.379 bytes) — o
  `ob_cx_site_kick` **v3** (M2), o `ob_cx_site_resumo_erro` **v2** (m1) e o `ob_cx_site_url_de_equipe` **v2** (m2);
- **`ob_cx_site_v4e_resumo_equipe`** ([`044e`](../../044e_ob_cx_site_resumo_equipe_retirado.sql), 12:36 UTC, `73e51c82…`, 1.845
  bytes) — só dado: tira da linha o resumo que o validador atual recusa (1 linha, a Sisprime — achado do tratamento, abaixo).

md5 de `schema_migrations` = arquivo nas duas. Corpos = arquivo por md5 de `prosrc`: `url_de_equipe` `8f3a51c0…`, `resumo_erro`
`772163cd…`, `kick` `f6c63aa2…`; o `has_work` **não mudou** (`fdf8a987…`). **Estado atual: `044b` + `044c` + `044d`.**

**Edge `ob-cx-site` v9** — `1f651c4c…`, **109.195 bytes** (a v8 tinha 104.677; +4,5 KB), publicada pelo MCP (cabe: < 118 KB) e
**publicado = arquivo por bytes** (`get_edge_function` salvo em arquivo, `cmp_pub.py`: 109.195 / `1f651c4c…` nos dois, `iguais
True`), `verify_jwt=false`, ACTIVE.

**Suítes** (SQL do arquivo pelo envelope, placar conferido em `query_logs` com o md5 do arquivo enviado; uma tentativa cada):

| Suíte | Hora (UTC) | md5 | Placar |
|---|---|---|---|
| `044_ob_cx_site_resumo.test.sql` | 12:12 | `bda54399…` (43.985 B) | **12/12** |
| `042_ob_cx_site_decisao.test.sql` | 12:15 | `4fc26c9f…` (sem mudança) | **19/19** |
| `040_ob_cx_site.test.sql` | 12:20 | `c7c5febd…` (92.462 B) | **36/36** (kick vivo `f6c63aa2…`) |
| `006_ob_cx_blindagem.test.sql` | 12:21 | `a01cdab4…` (sem mudança) | **12/12** |
| `043_ob_cx_site.unit.test.mjs` (Node 24) | — | `6665ef5e…` | **79/79** |
| `043_ob_cx_site.mutantes.mjs` | — | `f62aa554…` | **123 de 123** pegos (M0 antes) |

### Achado → feito → prova

| Achado | O que foi feito | Prova |
|---|---|---|
| **M1** `Crawl-delay` dorme sem olhar o prazo | O robots já é lido antes de pagar a home do `deep`: `Crawl-delay` > **`CRAWL_DELAY_MAX_MS` = 20 s** → `falhou/crawl_delay_alto` **sem custo**; até 20 s, a home só é paga se depois dela couber também o intervalo do site (`depoisHome + atraso`); o intervalo vem **antes de cada pedido** (a home foi o 1º — antes, a 1ª página saía 6 s depois da home); **nenhum sono passa de `prazo − DEEP_FIM_MS − FOLGA_MS`** (sem página nenhuma = `retentar/sem_tempo`; com páginas, segue para o resumo). **Achado junto:** no relógio real, o lote cortado no limite deixava o resumo a ms de `DEEP_FIM_MS` e ele voltava pago — `FOLGA_MS` = 1 s antes do limite (`fimLeitura` e a vez do lote) | `043` **76** (19 links: 5 s = 9 páginas, 10 s = 5, o resumo começa com o tempo inteiro, um sono do site por página, `ms` ≤ `PRAZO_MS`; 30 e 3.600 s = sem custo, sem sono, nada pedido ao provedor), **77** (Crawl-delay 20 s com o deep começando aos 20 s: volta sem custo), 62 e 67 ajustados; mutantes **"sem teto do Crawl-delay"**, **"dorme sem conferir o fim da leitura"**, "a home sem contar o intervalo", "nenhum sono entre os pedidos" e "sem a folga do corte" — **pegos**; CX-123 |
| **M2** a purga só roda com trabalho | `ob_cx_site_kick` v3 (`044d`): `has_work` falso **e** `ob_cx_site_purga_lista(1)` não vazia → chama a edge com `{"action": "poll", "purga": true}` (e devolve `purga: true`); o `has_work` **não muda**. A edge, com `purga: true`: não lê prompt nem oferta, toma **só o lease** (claim com `p_rounds` vazio), purga, solta e **não encadeia** (sem isso, uma purga que falha viraria laço de chamadas — o relógio é o cron). Registrado na `05_task.md` (bloco "Herdado do review da 4.0" e a 5.3: o cron chama o kick sem condição própria; prazo do Markdown = 90 dias + no máximo um período do cron), na `09_task.md`, hoje `13_task.md` (LGPD) e no CX-119/CX-125 | `044` **12** (a claim com `p_rounds` vazio só toma o lease mesmo com trabalho; a cópia do kick vivo: nada a purgar = `sem_trabalho`, lease válido = `worker_em_voo`, `secret_ausente` e a chamada `{"action":"poll","purga":true}` na fila do `pg_net`, desfeita); `040` com a cópia escopada também na purga; `043` **78** e 4 mutantes pegos; **ao vivo:** kick → `request_id` 271320, 200 em 966 ms, `processados: 0`, **`purga: {apagados: 20}`**, `kick: null`, custo 0 (os 20 objetos da Sisprime) |
| **M3** o fato só tem os dígitos conferidos | Edge: `numeros` com a **grandeza** (mil/k, milhão/mi/M, bilhão/bi/B, tri, % — e `2,6` = `2.6`); `fatoConferido`: o número com a grandeza **e** as palavras com maiúscula no meio de cada frase do fato (lugar, marca) no trecho ou no nome da empresa (do cadastro); o que não bate cai em `descartados.ganchos`. `06_task.md`: o lastro da copy é o **`trecho`** (6.3: o corpus da barreira leva o trecho, nunca o fato nem o motivo; 6.4: o fato é sugestão) | `043` **79** (os 3 casos do review — "21 bilhões" × "21 milhões", "R$ 2,6 bilhões" × "milhões", "sede em Curitiba e operação no Chile" — caem; a grandeza igual e o nome da empresa passam; "2,6 mi" = "2,6 milhões", "21 mil" ≠ "21.000", "5 bi" ≠ "5 bairros") e 63; mutantes **"a grandeza não é conferida"** e **"a palavra com maiúscula não é conferida"** pegos; CX-124 |
| **M4** a meta de custo relatada como "2 de 3" | `INTEGRACAO-site-4-0.md` e CX-122 corrigidos: a Kev da v8 saiu do arquivo do provedor (19 páginas por 5,25 créditos, lotes em 41/187 ms) — em leitura nova ≈ 0,050; **1 de 3 dentro na v8, mediana no limite**, pior caso não medido. **A doc do provedor não tem "sem cache" no `/scrape`** (o `fresh` é só do `/serp`; sempre novo só trocando o `engine` para `browser-light`/`browser`); a leitura fria foi medida numa empresa **nunca aprofundada**, a **Pipefy** (autorizado até ~US$ 0,10): 19 páginas novas por **10,5 créditos**, Sonnet **US$ 0,0373**, **aprofundamento US$ 0,0481** (o poll inteiro, com a home relida e a IA dela, US$ 0,061). Com ela: **2 de 4 abaixo, mediana ≈ 0,049**. Dívida com as alavancas e os números (cache de prompt ≈ −0,004; texto em 20 mil ≈ −0,002; 20 → 12 páginas ≈ −0,004; saída menor ≈ −0,002 a 0,003) — a escolha é da dona | `ob_cx_site_calls` (5 linhas da Pipefy), `net._http_response` 271321 (200, 507 bytes, só contadores), `spent_usd` 1,0287 → 1,0895; `INTEGRACAO-site-4-0.md` § "Depois do review" |
| **m1** aderência tirada sem contagem | `descartados.aderencias` (edge `montarResumo`; validador v2 na `044d`, **opcional** — os resumos de antes seguem válidos; o porte da `043` igual) | `044` 01 (casos 39–41), `043` 63 e 79 (2 tiradas contadas), 74 (44 casos em paridade); mutante pego |
| **m2** página de equipe estreita; nome de pessoa | Lista mais larga, **o mesmo texto** na edge e na `044d` (governança, conselho, diretoria, liderança, administração, colaboradores, staff, corpo clínico, médicos, advogados, professores, especialistas, directors, executives, doctors…; prefixos nossos-/nossas-); "quem somos" e "sobre" **seguem lidos**; **cargo + Nome Sobrenome** no trecho ou no fato derruba a evidência/o gancho (`temPessoa`); página de equipe nunca é lida, então nenhum gancho/trecho dela existe (e o validador recusa a URL). O falso positivo de produto (`/time-tracking`) é aceito de propósito (Dívidas). `06_task.md`: nome próprio no trecho não é lastro | `043` 60 (governança, conselho, corpo clínico, médicos, RI/administração fora; "quem somos" dentro), 73 (o texto da `044d` = o da edge), 79 (CEO João Silva; Dr. Paulo Souza; "São Paulo" sem cargo passa); `044` 03 e casos 42–44; mutantes pegos |
| **m3** blog e notícias | Fora da escolha (o PRD: não são gatilho de mensagem): `blog(s)`, `noticia(s)`/`notícias`, `news`, `imprensa`, `sala-de-imprensa`, `press`, `na-midia`, `artigos`, `articles` | `043` 60; mutante pego; a Pipefy da v9: 20 páginas, nenhuma de blog ou notícias |
| **m4** custo do lote cortado | Registrado (Dívidas): a correção barata se a fatura mostrar cobrança e a conciliação pelo saldo antes/depois de um corte de propósito (~5 créditos) — não feita (a integração não teve corte) | README, Dívidas |
| **m5** salto do provedor; `www.` × raiz | A doc do provedor **não** traz a URL final (a linha do lote: `url` pedida, `ok`, `result`, `cost`, `effort`) — registrado como limite. **`www.` × raiz e `http` × `https` do mesmo host = o mesmo site**, lido pela origem da home (o robots dela) | `043` 60 (nos dois sentidos); mutante pego; README, Dívidas |
| **m6** o "não" aprofundado não vira a decisão | Registrado na `06_task.md` e na `07_task.md`: o **bom alvo final** que a nota e a planilha consomem = **home `sim` OU `deep` com ≥ 1 oferta aderente** (alta/média/baixa com evidência; ⚠️ se `baixa` conta é para confirmar com a dona) | — |
| **m7** o `reler` × o arquivo do provedor | A API não tem "sem cache" no `/scrape`; o caminho sempre novo é trocar o `engine` (mais lento, preço do motor). Ligar isso no `reler` pede o sinal atravessar a home (o `apply` dela zera `invalidado_em`): coluna no job + três funções da fila — **registrado como limite**, com o desenho, para a dona (README, Dívidas) | — |
| **m8** versão da oferta no resumo | Contrato na `06_task.md` (6.2): casar `oferta_id` **e** `versao_oferta` com o snapshot da rodada; o que não casa = sem resumo, nunca "nenhuma" | — |
| **m9** a edge perto do teto | 109.195 bytes, publicada pelo MCP; o caminho da CLI escrito no README (Dívidas) e no `INDEX.md` — gesto da dona quando passar de ~118 KB | — |
| **m10** números e processo | 21 (não 22) slugs com `%` e nenhum com `!` (README, techspec; o comentário da `044b` aplicada fica como foi); maior arquivo **21.291 bytes**; a purga da Kev rodou **depois** do upload do `deep` novo; **a fórmula da foto "nada vivo mudou"** registrada (`INTEGRACAO` § 5) — e reproduz os md5 de antes (`c1001a4c…`, `50:08f6879d…`). Commit: não feito (instrução da sessão principal) | foto igual às 11:56 e às 12:39 UTC: 480 funções fora do prefixo `c1001a4c…`, crons `50:08f6879d…`, prompts `5f3bc74d…`, configs `cd49cc85…`, policies `ce45a760…`, buckets `36e45055…` |

**Achado do próprio tratamento — o CHECK prende a linha antiga.** A lista de equipe mais larga deixou o resumo da Sisprime (v8,
cita `/governanca` — nenhum gancho nem evidência dela) fora do contrato. O Postgres confere o CHECK em todo update da linha: o
`ob_cx_site_reler` da Sisprime voltou **`23514 ob_cx_sites_resumo_conteudo_check`** e não gravou nada (o comentário da `044d`
dizia que o `reler` resolveria — não resolve; o arquivo ficou como foi aplicado). A `044e` tirou o resumo fora do contrato (resumo,
prefixo, modelo e `aprofundado_em` nulos; a decisão da home fica) e a purga sem trabalho levou o Markdown (inclusive o da página de
governança). Regra registrada nas Dívidas: migration que aperta um validador chamado por CHECK leva a limpeza das linhas.

**Ao fim:** 99 objetos no bucket (os 79 de antes + os 20 da Pipefy), lista da purga vazia, `has_work` falso, worker solto, nenhum
presumido aberto. A rodada `6457647e` continua aberta (gesto da dona). Nada vivo fora do prefixo mudou. Sem commit.
