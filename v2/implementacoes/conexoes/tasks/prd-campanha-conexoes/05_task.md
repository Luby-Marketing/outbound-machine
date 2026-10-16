# Tarefa 5.0: Revisão 1 — `ob-cx-ai score`, corte por nota, `ob-cx-sheet` e `ob_cx_apply_review`

**Status:** ✅ entregue em 15/10/2026 — **review feita (MUDANÇAS SOLICITADAS) e tratada no mesmo dia** (ver
[05_task_review.md](05_task_review.md) § Tratamento). Migrations `ob_cx_prompts_score_v1` (`017`), `ob_cx_score_review_v1`,
`_v2_reincluida` (`019`), `_v3_saida_cortada` (`022`), `_v4a_fila`/`_v4b_legiveis_recut`/`_v4c_apply_review`/`_v4d_purga`
(`023a–d`) e `ob_cx_prompt_juiz_v1` (`024a`) — md5 de `schema_migrations` = o arquivo em **todas menos a
`ob_cx_score_review_v1`** (`886fc9c9…`), que não tem arquivo próprio: o `018` em disco é o **estado atual** (v1 + `019` +
`022` + `023`), conferido por `diff` contra os deltas e pelo `md5(prosrc)` de cada função.
A `024b` (ajuste do prompt da nota) foi **aplicada pela dona no SQL Editor** em 15/10 (o conector tinha recusado o `UPDATE`). Edges **`ob-cx-ai` v5**
(md5 `eeaeec6f…`) e **`ob-cx-sheet` v2** (`dbac5332…`), publicadas = repositório (conferido pela CLI). Suítes `018` **28/28**
(`2955524f…`), `020` **36/36** (45/45 mutantes), `021` **23/23** (28/28 mutantes), `006` **12/12**. Contratos **CX-49…CX-55** e
a integração real no `../../README.md`. ⚠️ A meta "≥ 60% aprovadas sem ajuste" **não foi medida** — o mecanismo (carimbo, agora
por rodada e sem regredir) está provado; quem mede é a dona no piloto (9.0). As quatro rodadas de teste foram
**abortadas pela dona** em 15/10, e o Talent Pool segue pelo nome real na planilha (decisão dela; ver o README).

## Visão geral

Fecha a **primeira revisão humana**: a IA pontua quem sobreviveu à triagem, **o corte por nota acontece aqui**, a
planilha sai para o Excel, o usuário ajusta no próprio arquivo e devolve, e o servidor lê o arquivo de volta. Nenhuma
fase avança sem o "sim" explícito (RF-22).

Quatro peças: `ob-cx-ai score` (nota + justificativa, RF-12), o **corte por `cut_score`** (que a 4.0 não podia fazer,
porque a nota ainda não existia — decisão 21), `ob-cx-sheet export`/`import` (as duas pontas do CSV, RF-18/19) e
`ob_cx_apply_review` (a RPC que aplica a planilha, com `dry_run` default `true`).

<skills>
### Conformidade com skills

- **`outbound-campaigns:motor-outbound-base`** — contrato de CSV e a regra de **nunca inline de planilha**: parse,
  validação e dedup são server-side.
- **`outbound-campaigns:lista-cold-call`** — o padrão *view + RPC com `dry_run` default `true` + lote idempotente*.
- **`supabase`** — Storage (upload assinado), edge, `apply_migration`.
</skills>

<requirements>
- **`ob-cx-ai score`**: lote, orçamento e retomada (`{processados, restantes, reinvocar, custo}`); prompt versionado em
  `prompts`/`prompt_configs`, como o resto do motor. Nota por pessoa **contra o `offer_snapshot`** da rodada — nunca
  contra o catálogo, que pode ter mudado.
- **A justificativa é uma frase, legível por leigo, e só afirma o que o enriquecimento mostrou** (RF-12). Barreira
  determinística **antes** de a linha chegar ao usuário: faixa da nota, justificativa não vazia, uma frase, e nenhum
  campo (empresa, cargo, indústria) que não exista no enriquecimento daquela pessoa. Texto reprovado **volta à fila**;
  nunca texto inventado e nunca conserto silencioso.
- **O corte por nota é sugestão, não lei** (RF-15): aplica `cut_score` da rodada **depois** da pontuação, a planilha
  traz **só quem passou**, ordenada por nota, e quem ficou de fora vira **contagem por motivo**.
- **A lista completa dos que saíram é exportável a pedido** (RF-15, segunda metade): mesma planilha, nominal, com o
  motivo de cada um — triagem (4.0) e corte por nota juntos. Sem isso o RF-15 fica meio cumprido.
- **`export`**: CSV **UTF-8 com BOM**, separador **vírgula** (decisão da dona), ordenado por nota, uma linha por
  pessoa, com as colunas do RF-18 (nome, cargo, empresa, indústria e porte, oferta, nota, justificativa, idioma, marca
  de campanha em andamento, link do perfil), **as marcas da 4.0** (`em_campanha`, `ja_respondeu`) e a **coluna-chave
  opaca `#id`**. Entregue por **URL assinada** em `lead-imports/conexoes/<round>/`.
- **A volta precisa de upload, e isso faltava no plano:** o bucket `lead-imports` é **privado**, então o `import` não
  "acha" o arquivo — a edge emite uma **URL de upload assinada** (`create-upload`), o usuário/skill faz `PUT` do
  arquivo ajustado e só então `import` lê **no servidor** (RF-19 — o ajuste nunca é colado na conversa). É o mesmo
  caminho do `ob-ingest-leads`.
- **⚠️ Ponto aberto a decidir na 5.1:** o Excel pt-BR **não separa** automaticamente CSV com vírgula — ele abre tudo
  numa coluna. As opções, sem reabrir a decisão da vírgula por conta própria: linha `sep=,` no topo (Excel entende,
  outros parsers passam a ver uma linha extra), entregar `.csv` e orientar "Dados → De um arquivo de texto", ou voltar
  para `;`. **Decisão da dona.**
- **`import`**: tolerante a `,` **ou** `;`, com ou sem BOM, porque o Excel pt-BR re-salva com `;`. O casamento é pelo
  `#id`; **linha removida é pessoa removida**; linha com `#id` desconhecido é **rejeitada com motivo**, nunca criada.
- **Registrar o que mudou na volta** (é o que torna a meta "≥ 60% aprovadas sem ajuste" mensurável): por linha,
  se veio igual, editada ou removida. Sem esse carimbo, a meta não existe.
- **`ob_cx_apply_review(p_round_id, p_fase, p_rows, p_dry_run default true)` é read-only em `dry_run`** — zero escrita,
  provado. Só depois do "sim" roda com `false`.
- **Idempotência:** reimportar a mesma planilha não muda nada na segunda vez e **não reabre item removido**.
- **LGPD:** o arquivo cru é removido do Storage depois do `import`; a planilha não é o lugar onde o dado mora.
- **Fase e trilha:** `triada → pontuada → revisao1`, com evento por fase (contadores e custo) em `ob_cx_events`.
- **Erro nomeado:** `sem_saida_util` (modelo não devolveu nada aproveitável, volta à fila) é distinto de
  `secret_ausente`, `http_429` e `orcamento_esgotado`.
- ⚠️ **Contrato CX-27:** a coluna do carimbo `igual`/`editada`/`removida` por item e por revisão nasce aqui.
</requirements>

## Subtarefas

- [x] 5.1 Fixar com a dona: modelo do OpenRouter, teto de gasto da fase de IA e **como a planilha abre no Excel**
  (o ponto aberto do separador). Registrar como contrato. — *Haiku 5.5; **sem teto para a IA**; a planilha é aberta no
  **Google Sheets** ⇒ vírgula (provado no Sheets de verdade); integração numa rodada de teste com as 5 já enriquecidas
  (CX-49/CX-50).*
- [x] 5.2 Migration dos prompts da pontuação em `prompts`/`prompt_configs`. — *`017`, `ob_cx_score_v1`.*
- [x] 5.3 Edge `ob-cx-ai`, ação `score`, com lote/orçamento/retomada e a barreira determinística. — *v5 (depois do review:
  + o **juiz** `ob_cx_score_juiz_v1`); "orçamento" é o de tempo (sem teto de dinheiro, decisão da dona); capacidades do
  modelo antes de reservar (CX-49/CX-52).*
- [x] 5.4 O corte por `cut_score` + a exportação da lista completa dos que saíram (RF-15). — *`ob_cx_score_finish` +
  `ob_cx_review_rows(…, 'fora')` (CX-53); depois do review, `ob_cx_score_recut` refaz o corte sem pagar a nota.*
- [x] 5.5 Edge `ob-cx-sheet`: `export`, `create-upload` e `import` (URL assinada nas duas pontas, separador
  tolerante, purga do cru). — *CX-55.*
- [x] 5.6 `ob_cx_apply_review` com `dry_run` default `true`, os contadores e o carimbo de igual/editada/removida. — *mais
  `reincluida` (o corte é sugestão); tabela `ob_cx_review_marks` (CX-54).*
- [x] 5.7 Suíte Node das duas edges + suíte de banco da RPC. — *`020`, `021`, `018` (+ mutantes).*
- [x] 5.8 Integração real na rodada de teste: `score` → `export` → ajuste à mão → `PUT` → `import` com `dry_run` →
  `import` real. — *o ajuste "à mão" foi simulado por mim, salvo no formato do Excel pt-BR; ver o README.*
- [x] 5.9 Snapshots, `INDEX.md` e contratos no `conexoes/README.md`.

## Detalhes de implementação

Ver `techspec.md` § "Principais interfaces" (contratos das edges e da RPC), § "Pontos de integração" (OpenRouter e
Storage) e § "Considerações técnicas → decisões 2 e 3". O caminho de upload a copiar é o do `ob-ingest-leads`
(`create-upload` → `PUT` → `process`). A lição de calibração a honrar: **juiz que lista o que o dado não sustenta**
funciona melhor que proibição genérica no prompt do redator.

## Critérios de sucesso

- [~] **≥ 60% das linhas aprovadas sem ajuste** na rodada de teste — **medido pelo carimbo** da 5.6, não estimado. — *o
  carimbo **mede** (`aprovadas_sem_ajuste_pct` na resposta e no evento); o ajuste da integração foi simulado por mim (20%,
  de propósito, para exercitar todos os carimbos). A medida real é a dona revisando no piloto (9.0).*
- [~] Nenhuma justificativa afirma empresa, cargo ou indústria que não esteja no enriquecimento daquela pessoa. — *o
  review (M1) provou 7 de 7 fatos inventados passando na barreira da v4: estava marcado `[x]` errado. Hoje são **duas
  camadas** (CX-52): a determinística, com o corpus **só da pessoa** (o vocabulário da oferta não vale mais), e o **juiz**
  que lista o que o perfil não sustenta. Os 7 escapes do review reprovam na `020` (12b/12c) e o juiz rodou ao vivo (`net`
  238810). Fica `[~]` porque o juiz é probabilístico — afirmação em minúscula, sem termo próprio, só ele pega — mesmo com a `024b`
  aplicada.*
- [x] A planilha abre no Excel pt-BR **com acento correto e em colunas** (pela decisão da 5.1), e volta tanto salva com
  `,` quanto com `;`. — *a 5.1 trocou o alvo para o **Google Sheets** (provado lá); a volta foi provada ao vivo com `;` em
  latin-1 e na suíte com `,`/`;`, com e sem BOM.*
- [x] A lista completa dos cortados sai a pedido, nominal e com motivo. — *depois do review: as colunas da revisão com
  `Motivo` no fim, o motivo do `/bloqueio` e `por_motivo` numa conta só (provado ao vivo, `net` 238808).*
- [x] Tirar uma linha tira a pessoa da rodada; reimportar não a traz de volta. — *com os freios do review (M5): nenhuma
  remoção enquanto houver `#id` desconhecido, remover mais da metade pede confirmação, e o arquivo errado é recusado pelo
  conteúdo (`planilha_errada`).*
- [x] `dry_run` não escreve **nada** (provado por contagem antes/depois e por trilha vazia). — *md5 de itens + marcas + fase
  + trilha, na suíte e ao vivo (`23da9136…`).*
- [x] `#id` desconhecido é rejeitado com motivo legível, e o resto da planilha é aplicado.
- [x] O arquivo cru não fica no Storage depois do `import`. — *Storage 3 → 0 ao vivo; depois do review o cru sai **sempre**
  (também quando o registro do import falha), e o cron `ob_cx_sheet_purge` apaga o que ficou para trás e o órfão.*

## Testes da tarefa

- [x] **Testes unitários** — Node: separador `,`/`;`, BOM presente e ausente, coluna faltando, `#id` desconhecido,
  linha removida, planilha vazia, caractere acentuado, aspas e vírgula dentro do campo; barreira determinística
  reprovando campo inventado, nota fora da faixa e justificativa com mais de uma frase. Banco: `dry_run` read-only,
  corte na borda do `cut_score`, idempotência, item removido que não reabre, carimbo de igual/editada/removida.
- [x] **Testes de integração** — a rodada real da 5.8, com `net._http_response` auditado em **forma** e o custo
  comparado ao teto; o ciclo completo de Storage (URL assinada de ida, `PUT`, leitura, purga); os bloqueios da edge
  (segredo ausente/errado, rodada inexistente, fase errada) **sem** chamada ao provedor.
- [x] **Testes E2E** — não se aplica nesta tarefa (o E2E é o piloto da 9.0).

## Arquivos relevantes

- `techspec.md` § "Principais interfaces" · § "Pontos de integração" · decisões 2 e 3.
- `revisao-do-plano.md` — M6 (o corte é daqui), M9 (upload que faltava), meta 3 (carimbo da volta).
- `../../cold-call/006_ob_cold_call_review_ajustes.sql` — prior art de view + RPC `dry_run` + lote idempotente.
- `../../fase2/edge-functions/ob-ingest-leads/index.ts` — `create-upload` → `PUT` → parse server-side.
- **Criados** (os números 014–016 da proposta já eram da 4.0): `../../edge-functions/ob-cx-ai/index.ts` ·
  `../../edge-functions/ob-cx-sheet/index.ts` · `../../017_ob_cx_prompts_score.sql` · `../../018_ob_cx_score_review.sql`
  (estado atual) + `.test.sql` · `../../019_ob_cx_apply_review_reincluida.sql`, `../../022_ob_cx_score_saida_cortada.sql`,
  `../../023a…023d_ob_cx_score_review_v4.sql` e `../../024a_ob_cx_prompt_juiz.sql` (os deltas aplicados) ·
  `../../024b_ob_cx_prompt_score_regra_oferta.sql` (aplicada pela dona no SQL Editor) · `../../020_ob_cx_ai.unit.test.mjs` + `.mutantes.mjs` · `../../021_ob_cx_sheet.unit.test.mjs` +
  `.mutantes.mjs`.
