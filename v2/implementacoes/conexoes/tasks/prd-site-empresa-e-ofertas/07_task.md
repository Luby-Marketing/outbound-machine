# Tarefa 7.0: As seis colunas novas na planilha

## Visão geral

A planilha da revisão 1 ganha seis colunas lidas do cache do site: setor pelo site, potencial cliente, concorrente, bom
alvo com o motivo, países e ofertas que encaixam (RF-19). Como a revisão 2 reaproveita as colunas da revisão 1, elas
aparecem nas duas. São só de leitura: a volta continua aplicando apenas nota e justificativa.

<skills>
### Conformidade com skills

- `verification-before-completion`.
</skills>

<requirements>
- `ob_cx_review_row_values` com as 6 chaves novas; empresa sem leitura → célula vazia, nunca "não".
- `ob-cx-sheet`: 6 títulos legíveis em `COLUNAS_REVISAO`, motivo e confiança em **texto** (RF de acessibilidade).
- A lista "fora" mantém "Motivo" como **última** coluna.
- A volta: colunas novas são de leitura; mudança nelas não é aplicada nem quebra o import.
- Tempo da revisão 2 com ~285 linhas abaixo do `statement_timeout` de 8 s (o achado da 6.0 da feature original).
</requirements>

### Herdado do review da 3.0 (registrado em 21/10 — [`03_task_review.md`](03_task_review.md), seção "Tratamento")

- **"Redireciona para outro domínio" (RF-09, item 1)** é a coluna **`ob_cx_sites.redireciona_outro_dominio`** (m11):
  `true` quando o endereço do cadastro levou a outro domínio (Faurecia → `forvia.com`), `false` no mesmo domínio
  (`go.fidelity.com` → `www.fidelity.com`), nulo sem endereço seguido. Não derivar de `url_cadastro` × `url_lida`.
- **O motivo do bom alvo** vai para a planilha pelo texto de **`ob_cx_site_motivo_legivel(decisao->bom_alvo->>'motivo')`**
  (M5): o código é o dado; a frase é do banco. Decisão de **versão 1** (motivo livre) não existe mais no cache depois da
  releitura de 21/10 — se aparecer, mostrar o motivo como veio.

### Herdado do review da 4.0 (registrado em 21/10 — [`04_task_review.md`](04_task_review.md), seção "Tratamento")

- **O "bom alvo" que a planilha mostra (m6, RF-14):** **home `sim`, OU `deep` com ≥ 1 oferta aderente** (aderência
  afirmada com evidência conferida — `alta`, `media` ou `baixa`; `nenhuma` e `null` não contam). O "não" de confiança
  baixa que o aprofundamento achou aderente aparece como **bom alvo pelo site aprofundado** (com o motivo da home ao
  lado), nunca como "não é bom alvo" ao lado de "ofertas que encaixam: alta". A `decisao` da home fica como está (é o
  registro dela). ⚠️ Se `baixa` conta como aderente é para confirmar com a dona (o mesmo texto está na `06_task.md`).
- **"Ofertas que encaixam"** sai do `resumo.ofertas` só com aderência **não nula**; a de versão diferente da do snapshot
  da rodada não aparece (m8, `06_task.md`). `null` é célula vazia, nunca "não".
- **O `deep` que não aconteceu** tem motivo em código no job: `crawl_delay_alto` (o site pede mais de 20 s entre
  pedidos — sem custo), `tentativas_esgotadas`, `resumo_indisponivel`, `sem_conteudo`. Se a planilha mostrar o estado do
  aprofundamento, a frase legível é desta tarefa (hoje nenhuma coluna o mostra).

## Subtarefas

- [ ] 7.1 `ob_cx_review_row_values` com as 6 chaves (migração `051`).
- [ ] 7.2 `ob-cx-sheet` com os títulos; deploy e snapshot.
- [ ] 7.3 Suítes `021`/`028` (cabeçalho de 19 colunas) e `018` ajustadas; mutantes verdes.
- [ ] 7.4 Integração: export e volta de uma planilha de teste no Google Sheets (UTF-8, vírgula), conferida por md5.

## Detalhes de implementação

`techspec.md` § "Visão dos componentes" (linhas `ob_cx_review_row_values` e `ob-cx-sheet`).

## Critérios de sucesso

- As 6 colunas nas duas revisões, com textos em português e sem código.
- Import de planilha editada só aplica nota e justificativa; as colunas novas não geram pendência.

## Testes da tarefa

- [ ] Testes unitários — `021`/`028` e casos novos na `018`.
- [ ] Testes de integração — ida e volta real pelo Google Sheets.
- [ ] Testes E2E — coberto pela 9.0.

## Arquivos relevantes

- `023b_ob_cx_score_review_v4.sql`, `023c_…`, `025d_…`, `edge-functions/ob-cx-sheet/index.ts`
- **Criados:** `051_ob_cx_planilha_site.sql`
