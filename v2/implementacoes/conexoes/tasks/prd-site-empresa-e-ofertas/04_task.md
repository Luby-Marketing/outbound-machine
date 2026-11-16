# Tarefa 4.0: Aprofundamento dos bons alvos e o Markdown no Storage

## Visão geral

Para cada empresa com "bom alvo = sim" — ou "não" com confiança baixa —, a `ob-cx-site` lê até 20 páginas
(até 4 níveis), escolhidas pelos links da home, e o `anthropic/claude-sonnet-5.5` resume a empresa ligada a **todas as
ofertas ativas**, com ganchos para a mensagem (fato + endereço). O texto das páginas vai para o bucket privado
`cx-sites` e é substituído a cada releitura; o expirado é apagado.

<skills>
### Conformidade com skills

- `supabase` — Storage com `service_role`.
- `verification-before-completion`.
</skills>

<requirements>
- Etapa `deep` na fila só para os casos do RF-14.
- Escolha de páginas: até 4 níveis e no máximo 20, priorizando serviços, soluções, produtos, sobre, cases, clientes e
  carreiras; sempre filtradas pelo `robots.txt`; `Crawl-delay` respeitado (lote menor).
- Resumo pelo Sonnet 5.5 **com** `data_collection:"deny"` e `require_parameters`, sem `temperature`, prompt
  `ob_cx_site_deep_v1` do banco.
- Evidência conferida em todos os níveis; **gancho sem URL é descartado** (o defeito do jev na sonda).
- Markdown em `cx-sites/<company_slug>/<lido_em>/<n>.md`; a releitura substitui; a purga dos expirados roda no `poll`.
- Custo do lote (`x-c4-cost`) e da IA em `ob_cx_site_calls`.
</requirements>

### Herdado do review da 2.0 (registrado em 21/10 — [`02_task_review.md`](02_task_review.md), seção "Tratamento")

- **m1 — o `deep` leva `lido_em`.** O item `deep` da claim traz `site.lido_em`; o `apply` do aprofundamento concluído
  **exige** `p_resultado.lido_em` igual a ele. Se a home foi relida durante o voo, o job vai a
  `cancelado/leitura_trocada` (o custo é gravado, o resumo não) — nunca resumo de uma leitura pendurado na decisão de
  outra.
- **M1 — quem cria o `deep`.** Além do `apply` da home (na rodada que leu), a **claim** cria o `deep` da rodada que
  reaproveitou uma home com `aprofundar` e sem resumo (`ob_cx_site_deeps_faltando`). A edge não precisa fazer nada:
  ela só recebe o item.
- **m2 — a purga lista por empresa.** Reler a home zera o `storage_prefix` anterior; a purga **não** pode partir só de
  `ob_cx_sites.storage_prefix` das linhas vencidas. Ela lista o bucket por `<company_slug>/` e remove tudo o que for
  diferente do prefixo atual (ou tudo, se a leitura atual não é válida). Critério: nenhum objeto no bucket sem o
  registro em `ob_cx_sites`.
- **m7 — o validador do `resumo`.** Uma função imutável `ob_cx_site_resumo_ok(jsonb)`, chamada pelo `apply` **e** por um
  CHECK novo (`add constraint`): chaves fechadas (ofertas e ganchos), trecho de evidência ≤ ~300 caracteres, gancho
  só com `url` http(s), nenhum nome de pessoa da página de equipe ("nome de página de equipe nunca vira contato").

### Herdado do review da 3.0 (registrado em 21/10 — [`03_task_review.md`](03_task_review.md), seção "Tratamento")

O que a edge `ob-cx-site` v3 já entrega e o aprofundamento **tem** de seguir (CX-110…CX-115 no `../../README.md`):

- **O robots.txt antes de qualquer GET** (m3) e **o host validado a cada salto** (m6): as páginas internas do
  aprofundamento passam pelo mesmo `conferir`/`hostValido` da home (um robots por origem, cacheado na empresa); nada de
  `redirect: "follow"` em fetch nosso.
- **O disjuntor (M2):** erro de configuração do OpenRouter (401/402, 404/400 de parâmetros, política ou modelo, 503 de
  roteamento) ou do crawl4ai (402, 401, 403 sem o código do provedor) **para o `poll`** — nada mais é pago (`c.parado`
  conferido antes de cada chamada paga), o que não foi pago volta à fila como `configuracao`. O Sonnet do resumo entra
  no mesmo `IA_CONFIG`; a falha de UMA empresa (JSON ilegível, saída cortada, sem lastro) continua por empresa.
- **403/502 só viram situação com o código do provedor** (M1): `blocked`/`login-wall`/`no-answer`/`origin-error`.
- **A leitura invalidada (`ob_cx_site_reler`):** `invalidado_em` faz `valido_ate` cair; o `apply` do deep já devolve
  `cancelado/sem_leitura_da_home` ou `leitura_trocada` — o resumo nunca cai numa leitura invalidada.
- **A decisão é a versão 2** (motivo do bom alvo em código, `ob_cx_site_motivos_bom_alvo()`): o `deep` lê `bom_alvo.valor`,
  `confianca` e `motivo` como **códigos**; o RF-14 no banco não mudou (`sim`, ou `nao` de confiança `baixa`, nunca
  concorrente). `pouca_informacao` é sempre "sim" de confiança baixa — é o caso que mais pede o aprofundamento.
- **Tempo:** a IA só começa com o timeout inteiro pela frente (`IA_MIN_MS = IA_MS`); a vez do provedor só é reservada se,
  na hora dela, couberem a leitura e o que vem depois (m15). Calibrar o orçamento do deep pelos mesmos números.

## Subtarefas

- [x] 4.1 Prompt `ob_cx_site_deep_v1` (migração `044`). — *`ob_cx_site_v4a_prompt_deep`, md5 = arquivo; texto `4a3d1426…`.*
- [x] 4.2 Etapa `deep` na edge: escolha de páginas, `/scrape/batch`, resumo, gravação no Storage, purga. — *v8 na entrega, **v9**
  com o review (`1f651c4c…`, 109.195 bytes, publicado = arquivo); banco `044b`/`044c` + `044d`/`044e` do review.*
- [x] 4.3 Suíte Node (casos novos na `043`) e mutantes. — *`043` **79/79**, **123 de 123** mutantes; SQL `044` **12/12** (nova).*
- [x] 4.4 Integração: 3 empresas da rede (as mesmas da sonda: Kev Seguros, Sicoob Crediceripa, Softplan), comparando
  com o resumo da sonda. — *as 3 + MadeiraMadeira e Sisprime (v7/v8) e, no review, a Pipefy em leitura nova (v9);
  [`INTEGRACAO-site-4-0.md`](INTEGRACAO-site-4-0.md).*

## Detalhes de implementação

`techspec.md` § "Pontos de integração" (linha do Sonnet e do Storage) e § "Modelos de dados" (`ob_cx_sites.resumo`).
`sonda.md` § Estágio C.

## Critérios de sucesso

- [x] ≥ 2 ganchos com URL por empresa aprofundada; nenhum gancho sem URL gravado. — *3–4 por empresa na v7/v8, 2 na Pipefy
  (v9); 0 sem URL (edge + validador do banco).*
- [~] Custo por empresa ≤ 25 créditos e ≤ US$ 0,05 (meta do PRD), medido. — *créditos ✅ (5,5–11,25). **US$ não fechou com
  folga:** em leitura nova, Sicoob 0,0447 e Pipefy 0,0481 abaixo, Kev ≈ 0,050 no limite, Sisprime 0,0507 acima — mediana ≈ 0,049;
  o pior caso (2 chamadas do Sonnet, ≈ 0,08–0,09) não foi medido. Dívida com as alavancas (cache de prompt, texto em 20 mil,
  menos páginas) para a dona escolher — README e `INTEGRACAO-site-4-0.md`.*
- [x] Nenhum objeto no bucket sem o registro em `ob_cx_sites`; expirado removido. — *99 objetos com registro e a lista da
  purga vazia ao fim; o expirado sai também sem trabalho na fila (o kick que purga, `044d` — provado ao vivo: 20 objetos da
  Sisprime); no regime do cron, 90 dias + no máximo um período dele (`05_task.md`).*

## Testes da tarefa

- [x] Testes unitários — casos `deep` na `043` (escolha de páginas, robots no lote, ganchos sem URL, Storage falso). — *`043`
  79/79 (casos 39 e 60–79), 123/123 mutantes; `044` 12/12; `040` 36/36, `042` 19/19, `006` 12/12 de novo.*
- [x] Testes de integração — 3 empresas reais; objetos no bucket conferidos por forma (contagem, tamanho). — *6 empresas, 7
  aprofundamentos (rodada de teste `6457647e`), bucket conferido por contagem, tamanho e `mimetype`, nenhum objeto aberto.*
- [x] Testes E2E — não se aplica.

**Status:** ✅ concluída em 21/10/2026 (UTC) — review (MUDANÇAS SOLICITADAS: 4 Major, 10 Minor) tratado no mesmo dia, ver
"Tratamento" em [`04_task_review.md`](04_task_review.md). Ressalva: a meta de US$ 0,05 por empresa está no limite (`[~]`,
decisão de custo da dona). Sem cron (é da 5.0); a rodada `6457647e` foi encerrada depois, em 21/10, a pedido da dona; sem commit.

## Arquivos relevantes

- `edge-functions/ob-cx-site/index.ts`, `edge-functions/ob-cx-sheet/index.ts` (molde de Storage e purga)
- **Criados:** `044_ob_cx_site_prompt_deep.sql`, `044b_ob_cx_site_resumo.sql`, `044c_ob_cx_site_apply_v5.sql`,
  `044d_ob_cx_site_review_4_0.sql` e `044e_ob_cx_site_resumo_equipe_retirado.sql` (do review), `044_ob_cx_site_resumo.test.sql`,
  [`INTEGRACAO-site-4-0.md`](INTEGRACAO-site-4-0.md), [`04_task_review.md`](04_task_review.md)
- **Alterados:** `043_ob_cx_site.unit.test.mjs`, `043_ob_cx_site.mutantes.mjs`, `040_ob_cx_site.test.sql`,
  `042_ob_cx_site_decisao.test.sql`, `../../README.md` (CX-116–CX-126, Dívidas), `techspec.md`, e os contratos para as
  próximas em `05_task.md`, `06_task.md`, `07_task.md`, `09_task.md` (hoje `13_task.md`)
