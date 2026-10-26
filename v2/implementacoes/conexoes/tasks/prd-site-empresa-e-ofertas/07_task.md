# Tarefa 7.0: As seis colunas novas na planilha

**Status:** ✅ concluída em 22/10/2026 (UTC); review (APROVADO COM OBSERVAÇÕES, 1 Major e 6 Minor) tratado no mesmo dia — seção
"Tratamento" de [`07_task_review.md`](07_task_review.md). Migrations `053`–`053e`, edge `ob-cx-sheet` **v6**; registro em
[`INTEGRACAO-site-7-0.md`](INTEGRACAO-site-7-0.md). Fica só **gesto da dona**: esvaziar a lixeira do Drive (as 3 planilhas da ida e
volta) e, quando quiser, o bloco de encerramento das rodadas de teste da 6.0 (a `70d52cec` foi para `revisao1` nesta tarefa).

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

### Herdado do review da 5.0 (registrado em 22/10 — [`05_task_review.md`](05_task_review.md), seção "Tratamento")

- **O `site.nao_e_bom_alvo` da triagem é só a HOME** (CX-132): conta os aprovados cuja decisão da home diz "não". A coluna
  "bom alvo" da planilha usa o **bom alvo final** (decisão 14: home `sim` OU `deep` com ≥ 1 oferta aderente — herdado da 4.0) —
  não reaproveitar o número da triagem como se fosse a coluna.
- **A confiança do concorrente na lista "ficou de fora"** (m5, CX-142): o `motivo_detalhe` do `empresa_concorrente` é
  `{fonte: 'site', lido_em, confianca}`; a frase legível segue em `ob_cx_motivo_legivel` ("Empresa concorrente da Luby (pelo site
  dela)"). Mostrar a confiança (ou destacar a `baixa`) **se a dona quiser** — o piso de confiança do corte é decisão dela, ponto
  aberto (Dívidas do README).

### Herdado da 6.0 (registrado em 22/10 — [`INTEGRACAO-site-6-0.md`](INTEGRACAO-site-6-0.md); contratos CX-143–CX-153)

- **O bom alvo final já existe como função**: `ob_cx_site_bom_alvo_final(decisao, resumo)` (`049`, imutável, só para as funções do
  banco) — home `sim` OU `deep` com >= 1 oferta `alta`/`media`/`baixa` (decisão 14); senão `nao` (só com o "não" da home); sem bom alvo e
  sem aderência, nulo. A coluna "bom alvo com o motivo" da planilha usa **esta** regra (o `ob_cx_sites.decisao` é o registro da home); o
  motivo legível continua `ob_cx_site_motivo_legivel` do código da home.
- **"Ofertas que encaixam"**: a aderência por oferta só vale na **versão do snapshot da rodada** (`ob_cx_site_resumo_cobre`, `049b`); a
  oferta de outra versão é "não dá para saber", nunca "nenhuma" — a mesma regra do `ob_cx_pessoa` (CX-147).
- **Países do site** são só para a coluna (e para o mercado que escolhe o porte, `ob_cx_mercado_da_empresa`): nunca fato na nota nem na
  mensagem (m8 da 3.0).
- O `ob_cx_pessoa` mudou de assinatura (`p_oferta jsonb default null`); quem chamar com dois argumentos recebe a pessoa sem `mercado` e
  sem a aderência da oferta.

### Herdado do review da 6.0 (registrado em 22/10 — [`06_task_review.md`](06_task_review.md), seção "Tratamento"; contratos CX-154–CX-160)

- **A coluna de porte da planilha usa o `porte_alcanca` do banco**, não o texto da faixa (M1): `ob_cx_pessoa(...)->empresa->>'porte_alcanca'`
  (`sim` / `nao` / `nao_da_para_saber`, pela regra isolada `ob_cx_porte_alcanca`, `051`) e o `porte_minimo` que valeu — para a dona ver o
  que a nota viu. A frase legível é desta tarefa ("alcança o porte mínimo de 200", "abaixo do mínimo", "não dá para saber"); "não dá para
  saber" nunca vira "não".
- **O objeto do site tem as chaves projetadas** (`ob_cx_site_da_pessoa`, `051`): os ganchos saem só com `trecho`/`url` (o `fato` não sai do
  banco por ali). Se uma coluna precisar de outra chave, ela é lida do cache (`ob_cx_sites`), nunca do objeto da pessoa.
- **Numeração**: a `051`, a `052` e a `052b` foram usadas pelo review da 6.0 — a migração da 7.1 é a **`053`**.

## Subtarefas

- [x] 7.1 `ob_cx_review_row_values` com as 6 chaves (migração **`053`** — a `051`/`052`/`052b` foram do review da 6.0). — `053` (as
  chaves, os legíveis, `ob_cx_site_celulas`, `ob_cx_porte_planilha`), `053b` (textos), `053c` (por empresa: por pessoa 1.000 linhas
  iam a 4,4 s), `053d` (plpgsql, mesmo md5 de saída) e, no review, `053e` (m1/m2/m6). Prova reversa nas duas trocas da função viva.
- [x] 7.2 `ob-cx-sheet` com os títulos; deploy e snapshot. — v5 (as seis só de leitura) e, no review, **v6** (o Porte também só de
  leitura — M1); publicada = arquivo (`cc5b5a99…`, versão 10 da plataforma, conferida pela CLI).
- [x] 7.3 Suítes `021`/`028` (cabeçalho de 19 colunas) e `018` ajustadas; mutantes verdes. — `021` **26/26** (36/36), `028`
  **13/13** (18/18), `018` **35/35**, `025` **35/35**, `006` **12/12**.
- [x] 7.4 Integração: export e volta de uma planilha de teste no Google Sheets (UTF-8, vírgula), conferida por md5. — revisão 1 na
  `70d52cec` (gravada) e revisão 2 na `46d046ef` (`dry_run`), pelo conector do Google Drive; os bytes voltaram iguais (menos BOM e CRLF
  final), só nota e justificativa aplicadas; as três planilhas na lixeira do Drive. `INTEGRACAO-site-7-0.md` §3–§5.

## Detalhes de implementação

`techspec.md` § "Visão dos componentes" (linhas `ob_cx_review_row_values` e `ob-cx-sheet`).

## Critérios de sucesso

- [x] As 6 colunas nas duas revisões, com textos em português e sem código. — `018/29`, `018/32` (todo setor e mercado traduzidos,
  nenhum "_"), `021/20`, `028/01`; no dado real, as 43 leituras do cache sem código (review).
- [x] Import de planilha editada só aplica nota e justificativa; as colunas novas não geram pendência. — a volta real pelo Google
  Sheets (`nao_aplicadas: {}`); `021/21`, `028/12`, `018/33`; e, do review (M1), o **Porte** também não conta como ajuste
  (`021/22`, `028/13`, `018/35`).
- [x] Tempo da revisão 2 com ~285 linhas abaixo de 8 s. — ~0,4 s na ida e ~0,5 s na volta (285 pessoas em 170 empresas); os casos de
  volume com limite por linha e por empresa (m3).

## Testes da tarefa

- [x] Testes unitários — `021`/`028` e casos novos na `018` (29–35) e na `025` (34).
- [x] Testes de integração — ida e volta real pelo Google Sheets (revisão 1 gravada, revisão 2 em `dry_run`).
- [ ] Testes E2E — coberto pela 9.0.

## Arquivos relevantes

- `023b_ob_cx_score_review_v4.sql`, `023c_…`, `025d_…`, `edge-functions/ob-cx-sheet/index.ts`
- **Criados:** `053_ob_cx_planilha_site.sql` + as fatias `053b_…_textos`, `053c_…_por_empresa`, `053d_…_plpgsql` e, do review,
  `053e_…_review` (a `051` foi usada pelo review da 6.0); `INTEGRACAO-site-7-0.md` (a ida e volta pelo Google Sheets, os tempos, o
  tratamento)
