# Integração da 7.0 — as seis colunas do site na planilha (22/10/2026, UTC)

Registro da tarefa [7.0](07_task.md): o banco (`053` + as fatias `053b`/`053c`/`053d`), a edge `ob-cx-sheet` **v5**, as suítes e
a ida e volta de verdade pelo **Google Sheets** (decisão 16 da dona: um agente faz a ida e volta pelo conector do Google Drive). Nenhum
nome, perfil ou texto de pessoa neste documento — só ids curtos de item, contadores e md5.

## 1. O que foi aplicado

| Migration (`schema_migrations`) | Arquivo | md5 (= arquivo) | Bytes | O quê |
|---|---|---|---|---|
| `ob_cx_planilha_site_v1a_colunas` (20:20 UTC) | [`053`](../../053_ob_cx_planilha_site.sql) | `5cd94a75…` | 24.175 | as seis chaves, os legíveis (`ob_cx_setor_legivel`, `ob_cx_pais_legivel` — 273 códigos do CLDR pt-BR —, `ob_cx_confianca_legivel`), `ob_cx_site_celulas`, `ob_cx_porte_planilha`, a `ob_cx_review_row_values` nova (guarda: o corpo da 023b e as regras que ela reusa) |
| `ob_cx_planilha_site_v1b_textos` (20:22) | [`053b`](../../053b_ob_cx_planilha_site_textos.sql) | `2e40e205…` | 6.931 | três frases lidas célula a célula nas rodadas de teste ("pessoas no LinkedIn", o mercado mais curto, o bom alvo sem parêntese duplo) |
| `ob_cx_planilha_site_v1c_por_empresa` (20:51) | [`053c`](../../053c_ob_cx_planilha_site_por_empresa.sql) | `1a3185e6…` | 7.095 | o porte e as colunas do site calculados **uma vez por empresa** (CTE materializada), não por pessoa |
| `ob_cx_planilha_site_v1d_plpgsql` (20:56) | [`053d`](../../053d_ob_cx_planilha_site_plpgsql.sql) | `580f49c9…` | 7.209 | as duas funções das células em plpgsql (mesma regra, mesmo texto) |

Corpos no banco = arquivos: `ob_cx_review_row_values` `f27b4a29…` (053c), `ob_cx_site_celulas` `e4eda264…` e `ob_cx_porte_planilha`
`a2dd8a6a…` (053d), `ob_cx_setor_legivel` `f99cfbb3…`, `ob_cx_pais_legivel` `3262a95b…`, `ob_cx_confianca_legivel` `8776378c…` (053).
As cinco funções novas: `immutable`, `search_path` vazio, só o `postgres` executa (nem `service_role`).

**Função viva que mudou: só `ob_cx_review_row_values`** (`abd1bcdd…` → `f27b4a29…`). A guarda da `053` exigia o corpo da 023b; a
**prova reversa** rodou numa transação desfeita: o `create or replace` da migration `ob_cx_score_review_v4b_legiveis_recut`, lido de
`schema_migrations`, devolve **`abd1bcdd…`** e o da `053c` devolve **`f27b4a29…`** de novo. `ob_cx_apply_review` (`70e48a8b…`),
`ob_cx_apply_copy_review` (`ad788418…`), `ob_cx_review_rows` (`d4337477…`), `ob_cx_copy_review_rows` (`cdd9e390…`) e
`ob_cx_pessoa` (`7cd007b8…`) **não mudaram**. Nada fora do prefixo `ob_cx_`; nada do motor.

**Edge `ob-cx-sheet` v5** — publicada pelo MCP (versão **9** da plataforma), `cc45140f…`, **33.284 bytes**; publicado = arquivo pelo
`supabase functions download` (md5 igual).

## 2. O tempo (o achado do `statement_timeout` da 6.0 da feature original)

Rodadas sintéticas (pessoas, empresas e sites de fixture), tudo desfeito no fim. "Ida" = `ob_cx_review_rows`/`ob_cx_copy_review_rows`
(o export); "volta" = o apply em `dry_run` (o import roda o mesmo laço).

| Momento | Rodada sintética | Revisão 1 (ida / volta) | Revisão 2 (ida / volta) |
|---|---|---|---|
| `053`/`053b` (por pessoa) | 285 pessoas em 50 empresas | 1.378 / 1.538 ms | 1.385 / 1.547 ms |
| idem — suíte `018/34` | 1.000 pessoas em 50 empresas | **4.392 / 4.939 ms** (reprovou o limite) | — |
| `053c` (por empresa) | 285 pessoas em **170** empresas | **366 / 525 ms** | **355 / 531 ms** |
| `053c` | 1.000 pessoas em 600 empresas | 1.239 / 1.816 ms | 1.219 / 2.465 ms |
| `053c` × `053d` na mesma transação (só a `row_values`) | 1.000 em 600 | 1.253 ms → **785 ms**, md5 das 1.000 linhas **igual** (`66d809db…`) | |
| suítes depois da `053d` | 1.000 em 600 | `018/34`: **663 / 1.248 ms** | `025/34`: **753 / 2.021 ms** |

**~285 linhas: ~0,5 s** (requisito: abaixo de 8 s). A proporção 600/1.000 é a da rede da dona (482 empresas para 811 pessoas). O custo
que sobra é **por empresa distinta da rodada**, e a maior parte é o `ob_cx_mercado_da_empresa` do `ob_cx_pessoa` (~0,85 ms por chamada:
duas `ob_cx_pais_da_sede`, cada uma varrendo os 35 mercados), que fica como está (mudar o mercado é mudar o que a nota vê). Projeção: o
limite de 8 s chega perto de ~5 mil empresas numa rodada (~8 mil conexões); a maior rede conhecida no banco tem 3.413 (Dívidas do README).

## 3. A ida e volta pelo Google Sheets — revisão 1 (rodada de teste `70d52cec`, 2 pessoas na revisão)

| Passo | Resultado |
|---|---|
| `export` (edge v5, `fase: revisao1`, `lista: revisao`) | 200 · `revisao1-quem-passou.csv` · **1.449 bytes**, md5 `30b8a69a…` · UTF-8 com BOM, vírgula, CRLF · **19 colunas**, as seis do site depois de Porte · 1 pessoa com as colunas do site preenchidas, 1 com elas **vazias** (sem leitura válida) |
| Google Drive: planilha 1 (CSV convertido em planilha Google) | id `1Mm16cu-iPHPRwup7dga20E5Tt0Za2chott220jgLkAw` |
| Baixada de volta como CSV | **1.444 bytes**, md5 `e74486a6…` = o export **sem o BOM e sem o CRLF final**; célula a célula, **iguais** (19 × 3) |
| Edição (na cópia baixada) | Nota da linha `2f4efdd7`: 78 → **65** · Justificativa da linha `0e6a549b` reescrita (texto de teste, sem dado de pessoa; md5 `3b56739f…`) · **Concorrente (pelo site)** da `2f4efdd7`: Não → **Sim** · **Países (pelo site)** da `0e6a549b`: vazio → **Brasil** |
| Google Drive: planilha 2 (a editada, passando pelo Sheets de novo) | id `1_Um3ruQUOo-d1bn4_UTnYW5T7qcI1ZXhFxofy47a30I` · baixada: md5 **`a6452958…` = a editada, byte a byte** (1.335 bytes) |
| `create-upload` + `PUT` na URL assinada | upload `be45bd5b…` · HTTP 200 |
| `import` em **dry_run** | aprovadas 2 · **editadas 2** (`editadas_por_coluna: {nota: 1, justificativa: 1}`) · pendentes 0 · **`nao_aplicadas: {}`** · `colunas_so_leitura`: as **seis** · fase segue `pontuada` |
| `import` **gravando** (rodada de teste: seguro) | os mesmos contadores · `alteracoes: 4` · fase → `revisao1` · purga: 2 arquivos (export e upload) apagados do Storage |

**Conferido no banco depois** (só md5 e contadores):

- `2f4efdd7`: `aprovado`, **nota 65**; a justificativa com o **mesmo md5 de antes** (`fb0fbae3…`) — e o md5 da célula que voltou do Sheets é
  o mesmo.
- `0e6a549b`: `aprovado`, nota 72; a justificativa com md5 **`3b56739f…` = o md5 do texto editado** (byte a byte).
- `ob_cx_review_marks`: `editada[nota/nota]` e `editada[justificativa/justificativa]` — **nenhuma coluna do site em `campos`**.
- O resto da rodada (`cortado`/`sem_dado`/`suprimido`) com o mesmo md5 de antes (`acfee42b…`); o cache `ob_cx_sites` com o mesmo md5
  (`a18b9221…`) — a mudança nas colunas do site **não foi aplicada em lugar nenhum**; 1 evento novo (`revisao1_aplicada`).

## 4. A ida e volta pelo Google Sheets — revisão 2 (rodada de teste `46d046ef`, 3 pessoas com mensagem) — só `dry_run`

| Passo | Resultado |
|---|---|
| `export` (`fase: revisao2`) | 200 · `revisao2-mensagens.csv` · **3.819 bytes**, md5 `d6ba782b…` · **21 colunas** (as 19 + Mensagem 1 e 2) · a "Ofertas que encaixam" com `;` e `:` numa linha |
| Google Drive: planilha 3 | id `1TZyNNjl21e9ZlbYOef3zot99pkGZH3o5kUhf9eabwpI` |
| Baixada como CSV | md5 `df32839c…` = o export sem BOM e sem CRLF final; células iguais; **as 6 mensagens com o mesmo md5 do banco** (`md5(copy->>'t1')`/`'t2'`) |
| Edição | **Ofertas que encaixam** da 1ª linha trocada · **Bom alvo** da 3ª linha → "Não" (md5 do arquivo `133b7ae5…`) |
| `create-upload` + `PUT` + `import` em **dry_run** | upload `5f37b0a9…` · aprovadas 3 · **iguais 3** · **editadas 0** · `nao_aplicadas: {}` · `aprovadas_sem_ajuste_pct: 100` · `colunas_so_leitura`: as seis — mexer nas colunas do site **não conta como ajuste** |

Nada gravado na `46d046ef`.

## 5. Limpeza — onde ficaram cópias com dado de pessoa (m5 do review) e quando cada uma some

| Cópia | O que tem | Até quando | Quem tira |
|---|---|---|---|
| **Lixeira do Google Drive** — `1Mm16cu-…`, `1_Um3ruQUOo-…`, `1TZyNNjl…` (`trash_file`; o conector **não tem exclusão definitiva**; a busca não as acha e o `get_file_metadata` responde "not found") | revisão 1: 2 pessoas com nome, cargo e link do perfil; revisão 2: 3 pessoas com as 6 mensagens (com o primeiro nome) | até a dona **esvaziar a lixeira**, ou o Drive apagar sozinho em 30 dias — **~21/11/2026** | a dona |
| **Transcrito da sessão do executor** (local, do Claude Code) | o conector devolve o CSV **em base64 pela conversa**: os três CSVs (ida e volta) passaram pelo transcrito | enquanto o transcrito local existir | a dona (é arquivo local da máquina dela) |
| **Storage `lead-imports`** — os 2 arquivos da `46d046ef` (export e upload do `dry_run`) | 3 pessoas com nome e as mensagens | a purga do cron **`ob_cx_sheet_purge`** só leva arquivo com mais de 24 h: às 07:45 UTC de 23/10 eles terão ~10 h, então saem em **24/10 07:45 UTC** (~35 h no total), ou antes, na próxima ação da edge nesta rodada | o cron |
| Storage — os 2 arquivos da `70d52cec` | — | **já apagados** (o import real purga o cru e as exportações da fase) | — |
| Cópias locais dos CSVs (scratchpad) | — | **apagadas** depois de anotar os md5 | — |

Para a **9.0**, que repete a ida e volta: o mesmo cuidado (a rodada com menos gente), e registrar o transcrito e a lixeira.

## 6. O que mudou nas rodadas de teste da 6.0 (para o bloco de encerramento)

- **`70d52cec`**: de `pontuada` para **`revisao1`**; os 2 itens da revisão de `pontuado` para **`aprovado`** (nota 65 num, a justificativa
  de teste no outro), 2 linhas em `ob_cx_review_marks` e 1 evento `revisao1_aplicada`.
- **`46d046ef`**: inalterada (só `dry_run`); 2 linhas novas em `ob_cx_sheet_files` (export e upload, a purgar pelo cron).
- O **bloco único da [6.0](INTEGRACAO-site-6-0.md#as-rodadas--️-não-encerradas-gesto-da-dona) continua valendo**: a prévia agora mostra
  `70d52cec revisao1 0` (em vez de `pontuada 0`), e o bloco não depende da fase (`phase <> 'abortada'`). **Ensaiado de novo** às ~21:10 UTC
  numa transação desfeita: `mensagens = 7`, `rodadas = 5`, `textos_restantes = 0`, `abortadas = 5`. A justificativa de teste da
  `0e6a549b` não tem dado de pessoa.

## 7. Suítes

| Suíte | Resultado |
|---|---|
| `021` (Node, ob-cx-sheet) | **25/25**; mutantes **35/35** (7 novos da 7.0) |
| `028` (Node, revisão 2) | **12/12**; mutantes **17/17** (3 novos) |
| `018` (banco) | **34/34** do arquivo (`[ARQUIVO md5=d5a40d3d…]`, 83.766 bytes, 21:08 UTC; 6 casos novos: 29–34). As duas rodadas antes desta: a 1ª (20:43, `047e48f4…`) **estourou com um erro de SQL fora de asserção** — `operator is not unique: unknown - unknown`, a precedência `-` × `->` no caso 33 da própria suíte —, **sem placar** (nada prova quais casos passaram antes dela; m4 do review); a 2ª (20:50, `5e33324…`) chegou ao 34 e reprovou pelo tempo (4.392/4.939 ms com 50 empresas, calculando por pessoa — o que levou à `053c`) |
| `025` (banco) | **35/35** do arquivo (`[ARQUIVO md5=9ba4b5b5…]`, 56.632 bytes, 21:14 UTC) — o caso 34 de volume agora com empresa e site para cada pessoa (1.000 em 600) e o tempo da ida. ⚠️ **O limite do 34 mudou de 2 s para 4 s nesta rodada** (m3 do review): antes da 7.0 a volta media 1.307–1.327 ms (17:31 e 19:49) com 1.000 linhas **sem** empresa e o limite era 2 s (a guarda do M2 da 6.0 da feature original); com 600 empresas com site a volta mediu 2.021 ms. Isso foi corrigido no tratamento (§8): o limite virou **por linha** e **por empresa** |
| `006` (blindagem) | **12/12** do arquivo (`[ARQUIVO md5=a01cdab4…]`, 10.725 bytes, 21:15 UTC) — as cinco funções novas dentro da guarda pelo prefixo |
| **Depois do tratamento do review** (§8) — `018` | **35/35** do arquivo (`7524f0c2…`, 90.016 bytes, 21:58 UTC; 29/30/33/34 ajustados, **35** novo). `[018/34]`: sem empresa 53 / 533 ms, em 600 empresas com site 645 / 1.141 ms → **0,05 / 0,53 ms por linha** e **0,99 / 1,01 ms por empresa** (ida / volta) |
| idem — `025` | **35/35** (`5ba7fc56…`, 58.194 bytes, 22:05 UTC). `[025/34]`: sem empresa ida 83 / volta 1.297 ms, em 600 empresas com site 763 / 1.995 ms → **0,08 / 1,30 ms por linha** e **1,13 / 1,16 ms por empresa** |
| idem — `006` | **12/12** (`a01cdab4…`, 22:06 UTC) |
| idem — `021` / `028` (Node, contra a v6 publicada) | **26/26** (mutantes **36/36**) / **13/13** (**18/18**) |

## 8. O tratamento do review (22/10, ~21:30–22:00 UTC) — [`07_task_review.md`](07_task_review.md), seção "Tratamento"

- **Migration `ob_cx_planilha_site_v1e_review`** ([`053e`](../../053e_ob_cx_planilha_site_review.sql), `216032a2…`, 12.374 bytes,
  md5 de `schema_migrations` = arquivo; guarda: `ob_cx_site_celulas` `e4eda264…` e `ob_cx_review_row_values` `f27b4a29…`). Corpos de
  agora: `ob_cx_site_celulas` **`4bbf1e31…`**, `ob_cx_review_row_values` **`56105422…`** (= arquivo). **Prova reversa** numa transação
  desfeita: o `create or replace` da `053c` (de `schema_migrations`) devolve `f27b4a29…`, o da `053d` devolve `e4eda264…`, e o da `053e`
  devolve `56105422…` de novo.
  - **m1/m2** — "Ofertas que encaixam": a **oferta desta análise primeiro e marcada** ("Modernização de legado (oferta desta análise):
    aderência alta"), na versão do snapshot; "não encaixa" **só para ela**; das outras, **só as que encaixam**, na versão ativa do
    catálogo na hora da exportação. Nenhuma encaixando e a desta análise também não: a célula diz isso uma vez.
  - **m6** — na lista de quem saiu, a coluna Concorrente diz só "Sim"/"Não"; a confiança que aparece é a do Motivo (a gravada na
    triagem). Na revisão (quem passou) segue a da leitura atual.
- **Edge `ob-cx-sheet` v6** (**M1**) — publicada pelo MCP (versão **10** da plataforma), **`cc5b5a99…`, 33.981 bytes**, publicado = arquivo
  pelo `supabase functions download`. O **Porte** entra nas colunas só de leitura da volta (`CHAVES_SO_LEITURA` = as seis do site +
  `porte`): não vai ao banco e aparece em `colunas_so_leitura`. Nenhum apply mudou.
- **O cenário do M1 na `500406c5`** (rodada de teste em `pontuada`, 10 na revisão, só `dry_run`, só contadores): as linhas como a v6 manda
  (sem o Porte) → **10 iguais, meta 100%**; com o Porte de hoje (como a v5 mandava) → 10 iguais, 100%; com o **Porte de antes da `053`**
  (o caso de uma planilha exportada antes, ou de um texto que mudou) → **10 editadas, `nao_aplicadas: {porte: 10}`, meta 0%** — o que a v6
  agora evita. O mesmo cenário em fixture é o caso **35** da `018`.
- **m3** — os casos de volume (`018/34` e `025/34`) medem primeiro as 1.000 linhas **sem empresa** (o custo por linha, limite **< 2 ms**,
  a guarda antiga) e depois as mesmas em 600 empresas com site (o custo **a mais por empresa**, limite **< 3 ms**). Números no §7.
- **m4** — a frase da 1ª rodada da `018` corrigida (§7); a `07_task.md` e a `tasks.md` marcadas.
- **m5** — §5.
