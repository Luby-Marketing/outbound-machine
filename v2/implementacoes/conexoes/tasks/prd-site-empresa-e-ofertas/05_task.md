# Tarefa 5.0: Ligação à leitura dos perfis e à triagem

## Visão geral

A tarefa que **liga** a leitura do site à análise. O plano da etapa 5 passa a mostrar a linha do site e o custo somado;
o mesmo "sim" (`enriquecimento_autorizado`) autoriza ler os sites; o cron `ob_cx_site_poll` no minuto 35 e o
encadeamento por `pg_net` fazem a fila andar sozinha; a triagem espera os sites e ganha o motivo
**`empresa_concorrente`**, o único corte automático da feature.

<skills>
### Conformidade com skills

- `supabase`, `supabase-postgres-best-practices` — cron, `pg_net`.
- `verification-before-completion`.
</skills>

<requirements>
- `ob_cx_enrich_plan` devolve a linha do site e o total somado (RF-07, RF-22); a skill lê `total_pior_caso_usd`.
- A empresa entra na fila do site quando a colheita a grava com site e sem leitura válida — só em rodada com
  `enriquecimento_autorizado`.
- Cron `ob_cx_site_poll` em `35 * * * *` chamando `ob_cx_site_kick`; o fim de um `poll` com trabalho chama o kick
  (encadeamento); um worker por vez.
- `ob_cx_screen` recusa `enriquecimento_incompleto` também com site pendente.
- Motivo `empresa_concorrente` em `ob_cx_screen_verdicts` na prioridade: empresa bloqueada > **concorrente** > opt-out >
  já abordado nesta oferta > sem empresa; texto em `ob_cx_motivo_legivel`.
- "Não é bom alvo" **não corta** (RF-21): fica no cache e aparece na planilha (7.0).
- Mudança em função viva da feature com prova reversa por md5 e suítes da `013`/`014`/`015` verdes.
</requirements>

### Herdado do review da 2.0 (registrado em 21/10 — [`02_task_review.md`](02_task_review.md), seção "Tratamento")

- **A reserva do site no saldo do enriquecimento** (5.1): `ob_cx_enrich_reserve`/`_has_work`/`_plan` passam a descontar
  `ob_cx_site_reservado(round)` — que já soma os jobs em voo **e os presumidos abertos** (M2, CX-97). Funções vivas:
  prova reversa por md5.
- **m4 — estimativa × limite na conversa.** `ob_cx_site_plan.custo_pior_caso_usd` é o **total** (conhecidas +
  desconhecidas pela razão empresas/pessoa do cache) e é **estimativa** (`custo_base`: créditos no máximo + IA pela meta
  do PRD, uma tentativa). O **limite** é o teto da rodada: cada empresa só entra em voo com a reserva
  (`por_empresa_usd.home_reserva` 0,032 / `deep_reserva` 0,145) dentro do saldo. A skill mostra "estimativa US$ X" e
  "o teto de US$ Y é o limite", nunca o número como garantia; `cabe_no_teto = false` vira a pergunta do RF-22.
- **`completo: true` do plano também vale para rodada sem nenhum job** (antes da colheita enfileirar as empresas): a
  espera da triagem (5.4) não pode usar só esse campo — tem de saber que a colheita terminou.
- **O cancelamento trava job → rodada**, na ordem do `apply` (job `FOR UPDATE` → rodada `FOR NO KEY UPDATE` → site), ou
  abre deadlock com ele. E fecha os jobs `em_voo` da rodada cancelada: hoje um job morto de rodada inativa fica
  `em_voo` com a reserva na própria rodada (não trava mais a empresa — M4 —, mas o `plan` dela o mostra em voo).
- **O cron `ob_cx_site_poll` (`35 * * * *`) chama `ob_cx_site_kick()`**, que só chama a edge com trabalho
  (`has_work`, a mesma regra da claim) **e** com o lease do worker livre (`worker_em_voo` caso contrário).
- **A `040` roda escopada** (`p_rounds` = as rodadas da fixture, o kick numa cópia com o `has_work` escopado): pode e deve
  rodar de novo com a fila viva em uso. Durante ela, uma claim viva espera a trava e cai no `lock_timeout` de 5 s.

### Herdado do review da 3.0 (registrado em 21/10 — [`03_task_review.md`](03_task_review.md), seção "Tratamento")

- **Quem religa a rodada parada pelo disjuntor** (M2): o `apply` grava `site_configuracao`/`site_credito_esgotado` e a
  rodada para até o **`site_retomado`** (ninguém o escreve ainda — Dívidas). Com o cron, a parada é a regra: a skill
  (8.0) diz `parou_por` + `o_que_fazer` e pergunta.
- **`ob_cx_site_reler(p_company_slugs, p_round_id, p_actor, p_dry_run default true)`** existe (`042e`): invalida a leitura
  e reabre o job home numa rodada **ativa** — o caminho para "ler de novo o site da X" sem esperar os 90 dias.
- **Ritmo entre execuções (m15, registrado):** o limite por minuto é contado **por execução**; dois `poll` encadeados
  pelo `pg_net` podem passar de 10/min — o `429` é transitório (devolução sem custo), mas o cron não deve somar ao kick.
- **Reserva da home:** `ob_cx_site_parametros().home.ia_max_usd` — ver a decisão do review (m1) no README antes de ligar
  o cron (a chamada abortada é estimada em `IA_CUSTO_ESTIMADO_USD`).

### Herdado do review da 4.0 (registrado em 21/10 — [`04_task_review.md`](04_task_review.md), seção "Tratamento")

- **O cron é o relógio da purga (M2, CX-119).** Desde a `044d`, o `ob_cx_site_kick()` também chama a edge **sem
  trabalho**, quando `ob_cx_site_purga_lista(1)` não está vazia — com `{"action": "poll", "purga": true}`: a edge toma só
  o lease do worker (claim com `p_rounds` vazio), purga, solta e **não encadeia**. Logo o cron `ob_cx_site_poll` (5.3)
  **garante a purga mesmo sem nenhuma rodada lendo site** (entre análises, depois do piloto): o Markdown vencido,
  invalidado pelo `ob_cx_site_reler` ou de empresa sem cache sai em **no máximo um período do cron** (com `35 * * * *`,
  1 h). Por isso: o comando do cron chama o kick **sem condição própria** (nada de `where has_work` no SQL do cron, nada
  de "só com rodada ativa") — a condição é a do kick; e o `has_work` **não** muda (a triagem, 5.4, espera por ele e não
  pode ficar presa a uma purga). Prova na 5.6: com uma leitura invalidada e a fila vazia, `cron.job_run_details` + a
  resposta em `net._http_response` (`purga: {apagados: N}`, `processados: 0`).
- **`crawl_delay_alto`** (M1): o `deep` de um site com `Crawl-delay` acima de 20 s fecha `falhou/crawl_delay_alto` **sem
  pagar a home** (o resumo não caberia num `poll`). A empresa fica com a decisão da home e sem resumo — não é motivo de
  corte na triagem; se a 7.0 mostrar o estado do aprofundamento, a frase é dela.

## Subtarefas

- [x] 5.1 `ob_cx_enrich_plan` e `has_work` com o site (migração `045`). — *`ob_cx_site_v5a_etapa5` (`71aeb769…`): a linha do site,
  o total somado, o saldo sem o preso do site, o "sim" com tudo reaproveitado (CX-128/CX-129); do review, `045d` (a margem da
  reserva no total e no `cabe_no_teto`, o `so_site` só sem empresa a buscar, a IA da home pela medida — CX-139/CX-141); `045` 06–08, 15, 17.*
- [x] 5.2 Entrada na fila a partir da colheita (sem mexer na `ob-cx-enrich`: pelo SQL do `apply`/`has_work`). — *pela **claim**
  (`ob_cx_site_homes_faltando`, CX-127 — com a rede já lida a colheita nem roda); `045` 01–03; ao vivo, as 21 homes criadas pela claim do cron.*
- [x] 5.3 Cron `ob_cx_site_poll` e encadeamento (migração `046`, com o "sim" da dona para o cron). O cron chama o kick
  sem condição própria: é ele que garante a purga do Markdown sem rodada (M2 do review da 4.0, acima). — *jobid 78, `35 * * * *`, só
  o kick (CX-134); 16 execuções `succeeded` (a purga ociosa, o 402 parando sem pagar, a cadeia, os últimos deeps; as 12 com a
  rodada parada sem chamar a edge); 7 polls encadeados; `045` 11. Do review, `apply` v8 + edge v12: o `deep` que nunca cabe termina (CX-140).*
- [x] 5.4 Triagem: espera dos sites e `empresa_concorrente` (migração `047`). — *`ob_cx_site_v5c_triagem` (`f733218f…`), a regra única
  `ob_cx_site_pendencia` (CX-130–CX-132); do review, `047b` (`245a5f72…`): sem nenhum "sim", `leitura_do_site_nao_autorizada`
  (CX-137); o teto que acaba no meio com nome e as duas saídas (CX-138); a `confianca` no detalhe do concorrente (CX-142).*
- [x] 5.5 Suítes: `045` (plano e autorização), `013`/`014`/`015` ajustadas e verdes. — *depois do review: `045` **17/17**, `013`
  **19/19**, `014` 6/6, `015` 5/5, `040` 36/36, `042` 19/19, `044` 12/12, `009` 29/29, `010` 7/7, `006` 12/12 (do arquivo, md5 em
  `query_logs`); Node `043` **84/84**, **131/131** mutantes.*
- [x] 5.6 Integração: rodada de teste até a triagem; `cron.job_run_details` provando o minuto 35 sem colidir com o
  `ob_tick`. — *rodada `aaadb23a` (21 empresas) até `triada` e encerrada; 15 execuções lado a lado com o `ob_tick_linkedin`, sem
  erro; [`INTEGRACAO-site-5-0.md`](INTEGRACAO-site-5-0.md). As correções do review foram provadas só nas suítes (nenhuma rodada nova).*

## Detalhes de implementação

`techspec.md` § "Visão dos componentes" (linhas `ob_cx_enrich_plan`, `ob_cx_screen`, cron) e decisão 6.

## Critérios de sucesso

- [x] Um "sim" só autoriza perfis e sites; o quadro mostra os dois custos somados. — *o "sim" real (`so_site`, Apify US$ 0); e,
  desde o review, a triagem **exige** o "sim" quando há site a ler (M1, CX-137) e o total soma a margem da reserva (CX-139).*
- [~] A fila esvazia sem ação humana (cron + encadeamento) no ritmo do plano gratuito. — *ao vivo a cadeia e o cron das 14:35
  esvaziaram a fila, mas houve três gestos à mão (o `site_retomado` depois do 402 — não existe RPC, 8.0 —, o poll de verificação e
  o kick das 13:45, antes da v11); os dois estados em que ela nunca esvaziava (teto no meio e `deep` que nunca cabe) foram
  fechados no review (CX-138, CX-140) e provados **só nas suítes**.*
- [x] Concorrente sai com o motivo escrito; nenhum outro corte novo. — *7 de 7 cortados `empresa_concorrente` com o texto
  legível, 14 aprovados, nenhum outro motivo novo; o detalhe guarda a confiança (CX-142; o piso é decisão da dona).*

## Testes da tarefa

- [x] Testes unitários — `045` e os casos novos da `013`. — *`045` 17/17 (13 da entrega + 4 do review), `013` 19/19 (16 exige a
  recusa sem o "sim"); Node `043` 84/84 (82–84 do review: o cenário do revisor é o 83).*
- [~] Testes de integração — rodada de teste real até `triada`; cron e encadeamento auditados. — *feito ao vivo (rodada
  `aaadb23a`); o "não é bom alvo" que marca sem cortar e a rede do RF-14 não apareceram ao vivo (nenhum "não" fora dos
  concorrentes) — provados só nas suítes (`013` 19, `042` 06, `045` 09–10, `043` 80); as correções do review, só nas suítes.*
- [x] Testes E2E — não se aplica.

**Status:** ✅ concluída em 22/10/2026 (UTC) — review (MUDANÇAS SOLICITADAS: 3 Major, 5 Minor) tratado no mesmo dia, ver
"Tratamento" em [`05_task_review.md`](05_task_review.md). Ressalvas: a fila sem mão humana e o "não é bom alvo" só provados
nas suítes depois do review (`[~]`); o piso de confiança do corte de concorrente é decisão da dona (ponto aberto); a skill 0.7.0
não traduz a recusa nova — não rodar em rede real até a 8.0. Rodada `aaadb23a` encerrada; sem commit.

## Arquivos relevantes

- `012_ob_cx_enrich_review.sql`, `013_ob_cx_screen.sql`, `016_ob_cx_screen_review.sql`, `010_ob_cx_enrich_cron.sql`
- **Criados:** `045_ob_cx_site_etapa5.sql`, `045b_ob_cx_site_rf14_rede.sql`, `045c_ob_cx_site_sem_tempo.sql`,
  `046_ob_cx_site_cron.sql`, `047_ob_cx_screen_concorrente.sql`, `045_ob_cx_site_etapa5.test.sql`, do review
  `045d_ob_cx_site_review_5_0.sql` e `047b_ob_cx_screen_review_5_0.sql`, [`INTEGRACAO-site-5-0.md`](INTEGRACAO-site-5-0.md),
  [`05_task_review.md`](05_task_review.md)
- **Alterados:** `edge-functions/ob-cx-site/index.ts` (v10 → v12), `043_ob_cx_site.unit.test.mjs`, `043_ob_cx_site.mutantes.mjs`,
  `013`, `015`, `040`, `042`, `044`, `009` (`.test.sql`)
