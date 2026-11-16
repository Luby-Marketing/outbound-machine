# Review: Task 7.0 - As seis colunas do site na planilha

**Revisor**: AI Code Reviewer
**Data**: 2026-10-22 (UTC)
**Arquivo da task**: 07_task.md
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A 7.0 põe na planilha da revisão 1 (e, por reaproveitamento, na da revisão 2) as seis colunas do site (RF-19). Também muda a coluna
**Porte**, que passa a dizer o que a nota viu (herdado do M1 da 6.0). O que o executor registrou confere com o que está no banco, na edge
e nos logs:

- **Migrations = arquivos.** As quatro (`053`, `053b`, `053c`, `053d`) estão em `schema_migrations` com o md5 do disco, e não há nada
  depois da `053d`.
- **Corpos = arquivos.** As seis funções têm `md5(prosrc)` igual ao corpo extraído dos arquivos.
- **Só funções `ob_cx_` mudaram.** Pelo `xmin`, em qualquer schema, desde a `053` mudaram só as três legíveis, as duas funções das
  células e a `ob_cx_review_row_values`. As cinco funções novas são `immutable`, têm `search_path` vazio e ACL só `postgres`. O
  `ob_tick` continua `066a986c…`.
- **Prova reversa por `diff` de corpo.** Da `023b` para a `053c`, a `row_values` muda só no que foi anunciado: a CTE `cat`, a CTE
  `emp`, as seis chaves, o Porte por empresa e a confiança no Motivo do concorrente.
- **Edge publicada = arquivo.** Versão 9 da plataforma, publicada às 20:27:06 UTC, `verify_jwt=false`, 33.284 bytes, `cc45140f…`.
- **Suítes do arquivo.** O md5 de cada uma em `query_logs` é o do disco. As suítes Node eu rodei de novo, e os 10 mutantes novos caem
  pela asserção que os nomeia.
- **A volta real.** Pelo Google Drive, gravou só nota e justificativa.

O núcleo é bom:

- a regra "sem leitura válida → célula vazia, nunca Não" está numa função pura;
- o bom alvo final é o mesmo da nota (`ob_cx_site_bom_alvo_final`);
- o motivo e a confiança aparecem em texto;
- o redirecionamento vem da coluna `redireciona_outro_dominio`;
- a "versão certa" da oferta da rodada vem do snapshot;
- o Porte bate com o `ob_cx_pessoa` em **598 de 598 pessoas reais**;
- o custo é por empresa, medido e não estimado;
- as colunas do site são retiradas na volta pela edge, com teste e mutante.

**Por que "com observações".** Há um problema Major, e ele não bloqueia a 8.0: nada sai para gente real e nenhuma rodada real está em
revisão.

- **M1 — a coluna Porte ficou volátil e continua sendo comparada na volta.** O texto dela agora depende do cache do site (o mercado) e
  de frases que o SQL controla. O apply marca como `editada` qualquer coluna de leitura que volte diferente, e esse carimbo nunca
  regride. Em `dry_run`, numa rodada da 6.0, só a troca do texto do Porte pelo de antes da `053` levou **10 de 10 linhas a `editada`**
  e a meta `aprovadas_sem_ajuste_pct` **de 100 para 0**, sem ninguém tocar em nada.
- Isso contradiz o princípio que a própria tarefa usou para as colunas do site (CX-163 e a decisão da sessão principal: o que vem do
  cache não conta como ajuste).
- A dívida do README declara só uma das três causas e diz que o efeito é inofensivo.

Precisa ser tratado antes da 9.0, que mede a revisão de verdade.

### Reconferido no banco, na edge, nos logs e no disco (só leitura; 22/10, ~21:05–21:32 UTC)

- **Migrations = arquivos** (`md5(array_to_string(statements, E'\n'))` contra o `md5sum` do disco, sem CR):

  | Migration | Versão (UTC) | md5 | Bytes | Arquivo |
  |---|---|---|---|---|
  | `ob_cx_planilha_site_v1a_colunas` | 20:20:18 | `5cd94a75…` | 24.175 | `053` |
  | `ob_cx_planilha_site_v1b_textos` | 20:22:00 | `2e40e205…` | 6.931 | `053b` |
  | `ob_cx_planilha_site_v1c_por_empresa` | 20:51:07 | `1a3185e6…` | 7.095 | `053c` |
  | `ob_cx_planilha_site_v1d_plpgsql` | 20:56:44 | `580f49c9…` | 7.209 | `053d` |

- **Corpos = arquivos** (`md5(prosrc)` × corpo `$$…$$` extraído por regex):
  - `ob_cx_review_row_values` `f27b4a29…` (`053c`);
  - `ob_cx_site_celulas` `e4eda264…` e `ob_cx_porte_planilha` `a2dd8a6a…` (`053d`, plpgsql);
  - `ob_cx_setor_legivel` `f99cfbb3…`, `ob_cx_pais_legivel` `3262a95b…` e `ob_cx_confianca_legivel` `8776378c…` (`053`).

  A cadeia de guardas fecha. A `053` exige `abd1bcdd…`, que é a `row_values` da `023b`. A `053b` exige `0bd8d9df…`/`6f2ed41d…`, os
  corpos da `053`. A `053c` exige `d977f458…`, o da `053`. A `053d` exige `8b968d72…`/`0ae0c254…`, os da `053b`. Não mudaram:
  - `ob_cx_apply_review` `70e48a8b…` e `ob_cx_apply_copy_review` `ad788418…`;
  - `ob_cx_review_rows` `d4337477…` e `ob_cx_copy_review_rows` `cdd9e390…`;
  - `ob_cx_pessoa` `7cd007b8…`.

  Quem chama a `row_values`: só essas quatro funções. Nenhuma view a usa.
- **Edge.** O `get_edge_function` devolve a versão 9, ACTIVE, `updated_at` 22/10 20:27:06 UTC. Isso fica depois da `053b` e antes da
  `053c`; nenhuma das duas fatias seguintes muda chave. O conteúdo, lido trecho a trecho, é o do arquivo. O download da CLI que o
  executor deixou no scratchpad (`t70/dl/…/index.ts`, das 20:27 UTC) tem `cc45140f…` e 33.284 bytes = o arquivo do repo, e a
  plataforma não registra publicação posterior. Eu não tenho a CLI nesta máquina.
- **Suítes do arquivo** (`query_logs`, `%PLACAR%`/`%ARQUIVO md5%`, 22/10 19:55–23:59; o md5 final de cada uma = o `md5sum` de agora):

  | Suíte | Hora (UTC) | md5 | Placar |
  |---|---|---|---|
  | `018` | 21:08 | `d5a40d3d…` (83.766 B) | **34/34** |
  | `025` | 21:14 | `9ba4b5b5…` (56.632 B) | **35/35** |
  | `006` | 21:15 | `a01cdab4…` (10.725 B) | **12/12** |

  O histórico da `018` tem duas rodadas que não passaram:
  - **20:43**, `047e48f4…`: estourou com `operator is not unique: unknown - unknown`, um erro de SQL e não uma reprovação. Por isso o
    "01–32 verdes" do registro não se prova pelo log (m4);
  - **20:50**, `5e33324…`: reprovou no 34 com 4.392/4.939 ms, com 50 empresas e cálculo por pessoa.

  Os tempos registrados pelas suítes conferem: `[018/34]` 663/1.248 ms e `[025/34]` 753/2.021 ms.
- **Node, rodado por mim** (Node 24.19, contra o `index.ts` = publicado): `021` **25/25**, `028` **12/12**, mutantes **35/35** e
  **17/17**. Instrumentei uma cópia dos runners no scratchpad para registrar a asserção que derruba cada mutante. Os 10 novos caem pela
  asserção que os nomeia, sem crash:
  - ida e títulos: `021` 03/04/20;
  - volta: `021` 21 e `028` 12;
  - a revisão 2 sem as colunas: `028` 01/12.
- **Paridade do Porte com o que a nota recebe, em dado real** (só leitura). Tomei as 598 pessoas do piloto `e57624d3` que têm empresa e
  o snapshot formato 2 da `46d046ef`. A frase da planilha bate com o `porte_alcanca`/`porte_minimo`/`mercado` do `ob_cx_pessoa` em
  **598 de 598**: 410 `sim`, 188 `nao`, 0 "não dá para saber" (a contagem decide em todas).
- **Custo real por empresa.** As 482 empresas do banco com o snapshot formato 2 levam **407 ms, ~0,85 ms por empresa**, com 43 leituras
  válidas. Só o `ob_cx_mercado_da_empresa` responde por 333 ms. A `row_values` do piloto (811 linhas, 483 empresas, snapshot formato 1)
  leva 77–86 ms.
- **As células reais** (as 43 leituras válidas do cache, snapshot da `46d046ef`, só textos por empresa e sem endereço):
  - nenhum código e nenhum "_" — os setores, países e motivos vêm todos traduzidos;
  - **vazio quando não dá para saber**: 27 sem países, 20 sem ofertas e 1 potencial cliente vazio;
  - o Concorrente "Sim (confiança alta)" aparece em 10;
  - **nenhum** "Sim, pelo site aprofundado" hoje: o ramo só é exercido pela fixture da `018/29`.
- **A volta real da `70d52cec`** está no banco:
  - os 2 itens estão `aprovado`, `2f4efdd7` com nota 65 e `0e6a549b` com a justificativa `3b56739f…`;
  - as marcas são `editada{nota}` e `editada{justificativa}`, sem coluna do site;
  - houve 1 evento `revisao1_aplicada` com `nao_aplicadas: {}`;
  - nada mudou em `ob_cx_sites` depois de 17:54:33.
- **Drive.** Os três ids respondem "not found" no `get_file_metadata`: estão na lixeira. A pasta `t70/drive` do scratchpad está vazia.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `053_ob_cx_planilha_site.sql` (legíveis, células, Porte, `row_values`) | ⚠️ Problemas | 1 (M1: o Porte vira frase volátil e segue comparada) |
| `053b_ob_cx_planilha_site_textos.sql` | ✅ OK | 0 (é o exemplo do M1: uma troca de texto 2 min depois da `053`) |
| `053c_ob_cx_planilha_site_por_empresa.sql` | ✅ OK | 0 |
| `053d_ob_cx_planilha_site_plpgsql.sql` | ✅ OK | 0 |
| `edge-functions/ob-cx-sheet/index.ts` (v5 = versão 9) | ⚠️ Problemas | 1 (M1: `porte` fora do conjunto de leitura) |
| `018_ob_cx_score_review.test.sql` (34/34) | ⚠️ Problemas | 1 (M1: nenhum caso com o Porte mudando entre a ida e a volta) |
| `025_ob_cx_voz_copy.test.sql` (35/35) | ⚠️ Problemas | 1 (m3: limite de 2 s para 4 s quando a medida passou de 2 s) |
| `021`/`028` unit + mutantes (25/25, 12/12; 35/35, 17/17) | ✅ OK | 0 |
| `INTEGRACAO-site-7-0.md` | ⚠️ Problemas | 3 (m3, m4, m5) |
| `README.md` (CX-161…CX-166, Dívidas), `conexoes/CLAUDE.md`, `techspec.md`, `08_task.md` | ⚠️ Problemas | 2 (M1: a dívida do Porte subestimada; m1) |
| `07_task.md`, `tasks.md` | ⚠️ Problemas | 1 (m4: subtarefas e critérios sem marcar) |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado:

- nenhuma função fora do prefixo `ob_cx_` mudou;
- nenhuma rodada real está em revisão: os únicos arquivos de planilha dos últimos 3 dias são das rodadas de teste;
- a volta continua aplicando só nota, justificativa e mensagens;
- nada é enviado.

### 🟡 Problemas Major

**M1. A coluna Porte virou uma frase volátil (cache do site + texto do SQL) e continua comparada na volta: qualquer mudança dela marca
a linha `editada` para sempre e derruba a meta de "aprovadas sem ajuste", sem ninguém tocar na planilha.**

Antes da 7.0, o Porte era `ob_cx_porte(faixa, contagem)` ("51-200 funcionários"), estável. Agora é a frase de
`ob_cx_porte_planilha` ("51-200 funcionários (23 pessoas no LinkedIn) - alcança o mínimo de 200 funcionários (Brasil)"). O mercado
dela vem de `ob_cx_mercado_da_empresa(sede, decisão v2 do site válida, oferta)`. A edge v5 retira da volta só as seis colunas do site,
e o Porte vai ao banco:

```ts
// edge-functions/ob-cx-sheet/index.ts:209-210
const soLeitura = [...new Set(reconhecidas.filter((k): k is string => k !== null && CHAVES_SITE.has(k)))];
const chaves: (string | null)[] = reconhecidas.map((k) => (k !== null && CHAVES_SITE.has(k) ? null : k));
```

O `ob_cx_apply_review` (corpo vivo `70e48a8b…`, e o `ob_cx_apply_copy_review` tem o mesmo `ro_diff`) compara toda coluna que recebe. A
diferença vira carimbo `editada`, e esse carimbo é **monotônico** ("editada nunca volta a igual") e entra na meta da rodada:

```sql
when c.m_carimbo = 'editada' or c.nota_diff or c.just_diff or cardinality(c.ro_diff) > 0 then 'editada'
...
'aprovadas_sem_ajuste_pct', ... igual / (igual + editada + removida)
```

**Provado em `dry_run`** (só leitura) na rodada `500406c5` (`pontuada`, 10 na revisão, sem marcas). A mesma planilha que a ida
produz devolve `iguais 10`, `aprovadas_sem_ajuste_pct 100`. Com **só o texto do Porte de antes da `053`**, devolve `editadas 10`,
`nao_aplicadas {porte: 10}` e `aprovadas_sem_ajuste_pct 0`.

São três gatilhos, e o README declara só o primeiro:

1. **A leitura do site vence, é invalidada (`ob_cx_site_reler`) ou aparece entre a ida e a volta** de uma empresa cuja sede não está nos
   mercados da oferta. O README fala desse caso como "raro; não é aplicado nem gera pendência" e não diz que a linha fica `editada` para
   sempre e conta contra a meta.
2. **Qualquer ajuste de texto numa migration futura** de `ob_cx_porte_planilha` ou `ob_cx_pais_legivel` torna `editada` cada linha de
   toda revisão em voo. A própria tarefa fez isso: a `053b` trocou "(23 no LinkedIn)" por "(23 pessoas no LinkedIn)" 2 minutos depois
   da `053`. E a 9.0 é exatamente quando a dona vai ler as células e pedir ajuste de texto.
3. **Uma planilha exportada antes da `053`** e importada depois: o caso provado acima. Hoje nenhuma está em voo; os registros dos
   últimos 3 dias são todos das rodadas de teste e posteriores à `053d`.

O motivo que a tarefa usou para tirar as colunas do site da comparação vale para o Porte. A CX-163 diz: "o valor vem de um cache com
validade própria e releitura — a ida e a volta podem diferir sem ninguém tocar na planilha". A decisão da sessão principal diz: "mexer
numa coluna do site não conta como ajuste". O Porte agora carrega o mercado vindo desse mesmo cache. Nenhuma suíte cobre o caso: a
`018/33` só prova que uma coluna do **site** mexida que chegasse ao banco viraria `editada`.

**Correção sugerida.** A mais barata não mexe em função viva: o Porte entra no conjunto de leitura da edge, como as seis colunas.

```ts
export const CHAVES_SO_LEITURA: ReadonlySet<string> = new Set([...COLUNAS_SITE.map(([k]) => k), "porte"]);
// ...e lerPlanilha usa CHAVES_SO_LEITURA no lugar de CHAVES_SITE; colunas_so_leitura passa a listar "porte" quando vier
```

Junto vão:

- um caso na `021`/`028` (Porte mexido não vai ao `p_rows`) e um mutante;
- um caso na `018` (Porte de texto antigo em `dry_run`, para documentar o efeito do banco);
- a dívida do README reescrita.

Alternativa, se a dona quiser manter o aviso `nao_aplicadas.porte`: o `apply` passa a contar `ro_diff` só em `nao_aplicadas`, sem
mudar o carimbo. Isso é mudar `ob_cx_apply_review`/`ob_cx_apply_copy_review`, que são vivos e exigem guarda e prova reversa.

### 🟢 Problemas Minor

**m1. "Ofertas que encaixam" mostra também as outras ofertas, na versão ativa do catálogo no momento da exportação (o desvio 3), e não
destaca a oferta da rodada.**

O contrato herdado diz:

- da 4.0: "a de versão diferente da do snapshot da rodada não aparece";
- da 6.0: "a aderência por oferta só vale na versão do snapshot da rodada… a mesma regra do `ob_cx_pessoa` (CX-147)".

O `ob_cx_site_da_pessoa` (o que a nota vê) leva **só** a oferta da rodada (`o.x ->> 'oferta_id' = p_oferta ->> 'id' and
o.x -> 'versao_oferta' = p_oferta -> 'version'`). A célula vai além disso:

- as outras ofertas casam com `p_catalogo`, a versão **ativa na hora da exportação** (`053d`, `ob_cx_site_celulas`), e não com algo
  congelado na rodada (RF-06);
- duas exportações da mesma rodada podem mostrar ofertas diferentes;
- a ordem é por aderência e depois por nome, então a oferta da rodada pode vir por último: "Agentes de IA: aderência média;
  Modernização de legado: aderência baixa".

A leitura é defensável: o RF-19 diz "ofertas" no plural, e o RF-16 liga o resumo a todas as ofertas ativas. A CX-162 registra o
comportamento. Mas ele não foi confirmado pela dona e mostra mais do que a nota viu, ao contrário do Porte, que foi desenhado para ser
exatamente "o que a nota viu".

**Correção:**

- confirmar com a dona (uma linha na lista de perguntas da 8.0/9.0);
- pôr a oferta da rodada primeiro, ou marcá-la — por exemplo `… "Modernização de legado (esta análise): aderência baixa"`;
- se a dona preferir o contrato literal, filtrar só a oferta da rodada.

**m2. Uma coluna chamada "Ofertas que encaixam" cujo conteúdo, às vezes, é só "não encaixa".**

Nas células reais (43 leituras válidas), **6 das 23** células não vazias dizem só "não encaixa":

- "Agentes de IA: não encaixa" (4);
- "…; Staff augmentation: não encaixa" (1);
- "…; Modernização de legado: não encaixa" (1).

Para um usuário não técnico, o título promete o contrário do conteúdo. O `nenhuma` é afirmação com evidência e pode aparecer — o
contrato só proíbe que "não dá para saber" vire "não". **Correção:** título como "Encaixe das ofertas (pelo site)", ou deixar o
`nenhuma` fora da célula. É decisão de texto da dona; a edge é dona dos títulos.

**m3. O limite da `025/34` dobrou de 2 s para 4 s na mesma mudança em que a volta da revisão 2 passou de 2 s, e o registro não diz.**

Os números:

- antes da 7.0, a mesma asserção media **1.307 ms** (19:49) e **1.327 ms** (17:31), com o limite em 2 s (a guarda do M2 da 6.0 da
  feature original);
- agora mede **2.021 ms**, com 600 empresas com site, e o limite é 4 s;
- o `INTEGRACAO-site-7-0.md` §7 só diz "o caso 34 de volume agora com empresa e site";
- a projeção da dívida (8 s perto de ~5 mil empresas) conta só o custo por empresa e esquece o ~1,3 ms **por linha** da volta da
  revisão 2, que já existia.

Com a rede de 3.413 conexões (~2 mil empresas, a revisão 2 com até ~600 linhas pelo teto de copy) a conta ainda fica em ~3–4 s,
abaixo dos 8 s. Mas a suíte agora deixa passar uma regressão de 2×.

**Correção:**

- registrar a mudança de limite e a soma "por empresa + por linha" na dívida;
- ou uma asserção por unidade, por exemplo `ms / empresas < 3` e `ms / linhas < 2`, com o limite total de 4 s.

**m4. Rastreio incompleto.**

- A `07_task.md` ficou com as subtarefas 7.1–7.4, os critérios de sucesso e os testes **sem marcar**, e a `tasks.md` também. Na
  5.0/6.0 o executor marcou cada item com a nota do que foi feito.
- O §7 do `INTEGRACAO-site-7-0.md` diz que a 1ª rodada da `018` teve "01–32 verdes e o 33 com um erro de precedência". O log mostra
  um **erro de SQL fora de asserção** (`operator is not unique`), sem placar, e isso não prova que 01–32 passaram.

**Correção:** marcar a `07_task.md` com a nota de cada item, como na 6.0, e escrever "a 1ª rodada estourou com erro de SQL (precedência
`-` × `->`), sem placar".

**m5. LGPD da ida e volta: "apagado no fim" (decisão 16) ficou parcial, e há cópias que o registro não inventaria.**

Onde ficaram dados de pessoa da ida e volta:

- **Lixeira do Drive.** As três planilhas estão lá. Juntas têm 2 pessoas com nome, cargo e link do perfil, mais 3 pessoas com as 6
  mensagens (com o primeiro nome). Ficam até a dona esvaziar a lixeira ou até o Drive apagar em 30 dias, por volta de 21/11. O
  registro diz isso.
- **Transcrito da sessão.** O conector devolve o CSV em base64 pela conversa, então o transcrito local da sessão do executor guarda o
  conteúdo. O registro não menciona.
- **Storage.** Os dois arquivos da `46d046ef` (export e upload do `dry_run`, com nomes e mensagens) só saem na purga do cron em
  **24/10 07:45 UTC**: às 07:45 de 23/10 terão ~10 h, abaixo das 24 h. Ficam ~35 h, a menos que uma ação na rodada os purgue antes.

**Correção:**

- uma linha no `INTEGRACAO` com as três cópias e quando cada uma some;
- a dona esvazia a lixeira;
- a 9.0, que repete a ida e volta, usa o mesmo cuidado e registra o transcrito.

**m6. A confiança do Concorrente aparece duas vezes na lista de quem saiu, e elas podem divergir.**

- A **coluna** "Concorrente (pelo site)" usa a confiança do bom alvo no cache **de agora**.
- O **Motivo** usa a do `motivo_detalhe`, gravada na triagem.

Depois de uma releitura do site, a mesma linha pode dizer "Sim (confiança alta)" e "… - confiança baixa". Hoje é raro (nada mudou em
`ob_cx_sites` desde 17:54) e está documentado na CX-162. **Correção opcional:** na lista de quem saiu, mostrar a confiança só no Motivo
(a que decidiu o corte), ou acrescentar "(na triagem)" a ela.

## ✅ Destaques Positivos

- **A regra num lugar só.** As seis células saem de uma função pura (`ob_cx_site_celulas`) que recebe a leitura válida; sem leitura, o
  objeto é vazio. O bom alvo usa `ob_cx_site_bom_alvo_final`, a mesma da nota. O motivo vem de `ob_cx_site_motivo_legivel`. Na amostra
  real não há nenhum "Não" por falta de dado.
- **O Porte é o que a nota viu, e isso está provado.** O mesmo `ob_cx_mercado_da_empresa` e o mesmo `ob_cx_porte_minimo` produzem a
  frase. A suíte confere a paridade com o `ob_cx_pessoa` em toda pessoa da fixture, e no dado real ela fecha em 598 de 598.
- **Desempenho medido, não chutado.** O executor achou a causa: funções SQL aninhadas com `search_path` fixo são preparadas a cada
  chamada. Mediu a correção — uma CTE materializada por empresa, depois plpgsql — provando que a saída é a mesma (md5 das 1.000 linhas
  igual). Por pessoa seriam 4,4 s em 1.000 linhas; agora são 0,66–0,75 s.
- **Guardas encadeadas por md5** em todas as fatias, prova reversa e nenhuma função viva além da `row_values`.
- **As colunas do site saem da volta na edge**, sem mexer nos dois `apply` vivos. A resposta diz `colunas_so_leitura`. A planilha
  antiga (sem as colunas) e a coluna repetida seguem importando, e os mutantes caem pela asserção certa.
- **Textos em português, testados como lista fechada.** Todo setor de `ob_cx_setores()` e todo mercado de `ob_cx_mercados()` têm
  tradução. Os títulos não têm "_". O redirecionamento vem da coluna da 3.0, nunca de `url_cadastro × url_lida`.
- **A ida e volta de verdade.** Os bytes voltaram iguais pelo Sheets, foram conferidos por md5, a justificativa editada chegou ao banco
  com o md5 do texto e o cache dos sites não mudou. Usou as rodadas de teste com menos gente.
- **Contratos CX-161–CX-166 e as seções "Herdado da 7.0"** já estão na `08_task.md`.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código | ✅ (funções puras pequenas, nomes em pt-BR como o resto da feature, guardas, `search_path` vazio, ACL só `postgres`) |
| TypeScript/Node.js | ✅ (edge: mudança pequena e testada; publicado = arquivo) |
| REST/HTTP | ✅ (contrato do `import` estendido sem quebrar: `colunas_so_leitura` a mais) |
| Logging | ✅ (nenhum conteúdo de planilha em log; só contadores) |
| React | — (não se aplica) |
| Testes | ⚠️ (suítes verdes do arquivo, mutantes precisos; falta o caso do M1, e a `025/34` com o limite afrouxado — m3) |
| LGPD | ⚠️ (m5: a lixeira, o transcrito e o Storage até 24/10) |
| Regras do repo (CLAUDE.md) | ✅ (só o projeto `pbvjsixlqnuzcnqahbxu`; `dry_run` antes de gravar; snapshot espelhado; nada do motor tocado) |

## O que dos critérios de sucesso NÃO foi cumprido

- "Import de planilha editada só aplica nota e justificativa; as colunas novas não geram pendência": **cumprido**. Mas a coluna Porte,
  que a tarefa mudou, gera `editada` sem edição humana (M1).
- "As 6 colunas nas duas revisões, com textos em português e sem código": **cumprido**. A ressalva de texto é o título "Ofertas que
  encaixam" (m2).
- Tempo abaixo de 8 s com ~285 linhas: **cumprido**, ~0,4/0,5 s.

## O que a 8.0/9.0 herdam (para o Tratamento registrar nos `0N_task.md`)

- **8.0:** enquanto o M1 não for tratado, a resposta do `import` pode trazer `nao_aplicadas.porte`. A skill precisa dizer que isso não
  foi ajuste da dona, não tratar como erro e não repetir o número da meta como se fosse dela. Depois do M1, `porte` entra em
  `colunas_so_leitura`.
- **8.0:** o texto que apresenta a planilha explica que "Ofertas que encaixam" traz **todas** as ofertas ativas, com "não encaixa"
  quando o site diz que não (ou o título novo, m2), e que a oferta desta análise é a da coluna "Oferta".
- **9.0:** **nenhuma migration que mude texto** de `ob_cx_porte_planilha`/`ob_cx_pais_legivel` enquanto houver revisão em voo, até o M1
  ser tratado. A meta "aprovadas sem ajuste" da rodada real se lê junto com `nao_aplicadas`.
- **9.0:** o tempo na rede da dona (811 pessoas, 482 empresas) fica em torno de 0,4 s pelo custo medido aqui (~0,85 ms por empresa). A
  rede de 3.413 não precisa ser testada para este critério.
- **9.0:** o ramo "Sim, pelo site aprofundado" (o "não" da home virado pelo aprofundamento) **nunca apareceu em dado real**. Se aparecer,
  ler a célula; e, se surgir um "não" de confiança baixa cujo aprofundamento não aconteceu (`crawl_delay_alto` etc.), decidir com a
  dona se a célula diz isso. O herdado da 4.0 deixou o ponto opcional, e hoje há 0 casos no cache.
- **Dívida aceita** (CX-162, README): o "Bom alvo" conta aderência de qualquer versão, e "Ofertas que encaixam" filtra pela versão. Há 0
  casos no cache de hoje (todas as versões dos resumos batem com o catálogo).

## Efeito em produção agora

- Nenhuma função do motor mudou; só `ob_cx_`.
- A `ob-cx-sheet` v5 está publicada e é usada só pela skill de conexões, que não deve rodar em rede real até a 8.0.
- Nenhuma rodada real está em revisão.
- A `70d52cec` está em `revisao1`, e a `46d046ef` segue em `copy`, com 2 arquivos no Storage até a purga. As duas entram no bloco de
  encerramento da 6.0, que é da sessão principal e não é achado desta tarefa.
- As três planilhas estão na lixeira do Drive (m5).

## Recomendações

1. **M1** — tirar o Porte da comparação na edge (v6), com caso e mutante na `021`/`028`, um caso de `dry_run` na `018`, e reescrever a
   dívida no README. Ou, se a dona quiser o aviso, `ro_diff` só em `nao_aplicadas`, sem carimbo (função viva, com guarda).
2. **m1/m2** — duas perguntas para a dona (oferta da rodada em destaque? título da coluna e o "não encaixa"?) e, conforme a resposta,
   uma mudança em `ob_cx_site_celulas` (guarda pelo md5 `e4eda264…`) ou no título da edge.
3. **m3** — registrar o limite de 4 s e a conta "por empresa + por linha"; de preferência, uma asserção por unidade.
4. **m5** — anotar no `INTEGRACAO` as cópias que ficaram (lixeira até ~21/11, transcrito, Storage até 24/10 07:45); a dona esvazia a
   lixeira.
5. **m4** — marcar a `07_task.md` e a `tasks.md` com as notas de cada item; corrigir a frase da 1ª rodada da `018`.
6. **m6** (opcional) — uma confiança só na lista de quem saiu.

## Veredito

**APROVADO COM OBSERVAÇÕES.** A tarefa entrega o RF-19 com as garantias que o contrato pedia:

- célula vazia quando não dá para saber;
- o bom alvo final da nota;
- motivo e confiança em texto;
- a versão certa da oferta da rodada;
- as colunas do site fora da volta;
- o Porte igual ao que a nota recebe.

Tudo isso está provado por suítes do arquivo, mutantes precisos, dado real e uma ida e volta de verdade. O único Major (**M1**) não
estraga dado nem envia nada, mas falsifica para sempre a métrica da revisão por motivos que a dona não controla. Ele contradiz o
princípio que a própria tarefa adotou e deve ser tratado antes da 9.0, de preferência junto com a 8.0, que já mexe na skill que lê o
`import`. Os minors são decisões de texto da dona (m1, m2), registro (m3, m4) e higiene de LGPD (m5).

## Tratamento (22/10/2026, executor — decisões da sessão principal)

**Banco — uma migration nova**, `ob_cx_planilha_site_v1e_review` ([`053e`](../../053e_ob_cx_planilha_site_review.sql), 21:37 UTC,
`216032a2…`, 12.374 bytes; md5 de `schema_migrations` = arquivo). Guarda pelos corpos de antes (`ob_cx_site_celulas` `e4eda264…`,
`ob_cx_review_row_values` `f27b4a29…`). Corpos de agora = arquivo: `ob_cx_site_celulas` **`4bbf1e31…`** e `ob_cx_review_row_values`
**`56105422…`**. **Prova reversa** numa transação desfeita: o `create or replace` da `053c` (de `schema_migrations`) devolve `f27b4a29…`, o
da `053d` devolve `e4eda264…`, e o da `053e` devolve `56105422…` de novo. Nenhum apply, nenhuma `*_review_rows` e nenhuma função fora do
prefixo `ob_cx_` mudou.

**Edge `ob-cx-sheet` v6** — publicada pelo MCP (versão **10** da plataforma), **`cc5b5a99…`, 33.981 bytes**; publicado = arquivo pelo
`supabase functions download` (md5 igual).

| Achado | Decisão | Feito | Prova |
|---|---|---|---|
| **M1** — o Porte volátil comparado na volta | CORRIGIR na edge | `CHAVES_SO_LEITURA` = as seis do site + `porte`: a volta reconhece o Porte, **não o manda ao banco** e o lista em `colunas_so_leitura`; as colunas de leitura de antes (cargo, empresa, indústria…) seguem comparadas. A dívida do README reescrita: os três gatilhos e o que fica (o banco compara toda coluna que **recebe** — a garantia é da edge, único cliente das RPCs) | `021/22` (o mesmo `p_rows` com o Porte de hoje e o de antes da `053`; planilha sem a coluna importa) + mutante "o Porte volta a ir ao banco"; `028/13` + mutante; **`018/35`** (o cenário do review em fixture: sem o Porte 13 iguais/100%, com o Porte de antes da `053` **13 editadas, `nao_aplicadas {porte: 13}`, meta 0%**); e o **cenário na `500406c5`** em `dry_run` (só contadores): como a v6 manda, **10 iguais / 100%**; com o Porte de hoje (v5), 10 iguais / 100%; com o Porte de antes da `053`, **10 editadas / `{porte: 10}` / 0%** |
| **m1** — a oferta da rodada no meio das outras | CORRIGIR | `ob_cx_site_celulas` (`053e`): **a oferta desta análise primeiro e marcada** — "Modernização de legado (oferta desta análise): aderência alta" —, na versão do `offer_snapshot`; as outras **depois**, na versão **ativa** na hora da exportação (escrito na CX-168) | `018/29` (a: "(oferta desta análise): aderência alta; Agentes de IA: aderência baixa"; b: a da análise, média) |
| **m2** — "não encaixa" numa coluna "que encaixam" | CORRIGIR | **"não encaixa" só para a oferta desta análise**; das outras, só as que encaixam (alta/média/baixa). Nenhuma encaixando e a da análise também não: a célula diz isso **uma vez** ("<oferta> (oferta desta análise): não encaixa"); sem a da análise na versão certa e sem outra encaixando: vazia | `018/29` (n: todas `nenhuma` → uma frase só; o: a da análise fora do resumo e só outra encaixando → "Agentes de IA: aderência alta"; a: a `nenhuma` do staff augmentation sumiu) |
| **m3** — o limite da `025/34` dobrou de 2 s para 4 s sem registro | CORRIGIR | registrado no `INTEGRACAO-site-7-0.md` §7; os casos `018/34` e `025/34` medem primeiro as 1.000 linhas **sem empresa** (limite **< 2 ms por linha**, a guarda do M2 da 6.0 da feature original) e depois as mesmas em 600 empresas com site (custo **a mais por empresa < 3 ms**); o limite total saiu. A dívida de escala soma "por empresa + por linha" | `[018/34]`: sem empresa 53 / 533 ms, com site 645 / 1.141 ms → **0,05 / 0,53 ms por linha, 0,99 / 1,01 ms por empresa**; `[025/34]`: sem empresa ida 83 / volta 1.297 ms, com site 763 / 1.995 ms → **0,08 / 1,30 ms por linha, 1,13 / 1,16 ms por empresa** |
| **m4** — rastreio incompleto | CORRIGIR | `07_task.md` com o `**Status:**`, as subtarefas, critérios e testes marcados com a nota de cada um; `[x] 7.0` na `tasks.md`; a frase da 1ª rodada da `018` corrigida ("estourou com erro de SQL fora de asserção, sem placar") | os arquivos |
| **m5** — LGPD da ida e volta | REGISTRAR | `INTEGRACAO-site-7-0.md` §5: a **lixeira do Drive** até ~21/11 (a dona esvazia), o **transcrito** da sessão (o CSV passou em base64 pela conversa), e os 2 arquivos da `46d046ef` no **Storage até 24/10 07:45 UTC** (a purga do cron leva); para a 9.0, o mesmo cuidado | o registro |
| **m6** — a confiança do concorrente duas vezes na lista de quem saiu | CORRIGIR | `ob_cx_site_celulas` devolve também `concorrente_simples`, e `ob_cx_review_row_values` o usa para quem saiu: a coluna diz "Sim"/"Não" e a confiança aparece **só no Motivo** (a gravada na triagem). Na revisão (quem passou) a coluna segue com a confiança da leitura | `018/29` (a cortada: "Sim"), `018/30` (Motivo "… - confiança baixa" + coluna "Sim"; quem passou com o site dizendo concorrente: "Sim (confiança baixa)") |

**Suítes depois do tratamento** (do arquivo; md5 e placar em `query_logs`, `%ARQUIVO md5%`/`%PLACAR%`, uma tentativa cada):

| Suíte | Hora (UTC) | md5 | Placar |
|---|---|---|---|
| `018` | 21:58 | `7524f0c2…` (90.016 B) | **35/35** (casos 29, 30, 33, 34 ajustados; **35** novo) |
| `025` | 22:05 | `5ba7fc56…` (58.194 B) | **35/35** (o 34 por linha e por empresa) |
| `006` | 22:06 | `a01cdab4…` (10.725 B) | **12/12** (as funções da `053e` na guarda pelo prefixo) |
| `021` (Node, contra o `index.ts` = v6 publicada) | — | — | **26/26**; mutantes **36/36** (1 novo) |
| `028` (Node) | — | — | **13/13**; mutantes **18/18** (1 novo) |

**O que a 8.0/9.0 herdam** — registrado nas seções "Herdado do review da 7.0" da [`08_task.md`](08_task.md) e da [`09_task.md`](09_task.md) (hoje [`13_task.md`](13_task.md)):
o Porte em `colunas_so_leitura` (a skill não trata como ajuste nem como erro), a frase da oferta desta análise, a confiança do concorrente
só no Motivo, nenhuma migration de texto com efeito na meta, os dois ramos ainda não vistos em dado real, o cuidado de LGPD da ida e volta e
a dívida aceita do bom alvo × versão. **Não foi feito:** a alternativa do M1 que mexeria nos applies vivos (`ro_diff` só em
`nao_aplicadas`) — não foi pedida; as rodadas de teste seguem abertas (o encerramento é da sessão principal com a dona).

