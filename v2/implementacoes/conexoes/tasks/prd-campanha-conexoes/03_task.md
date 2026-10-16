# Tarefa 3.0: `ob-cx-enrich`, `ob_cx_enrich_runs` e o cron de espera

**Status:** ✅ entregue em 14–15/10/2026; **review tratado em 15/10** ([`03_task_review.md`](03_task_review.md), seção "Tratamento"). Provas da 3.1 nos contratos **CX-34/CX-35**; `009` aplicada em cinco partes (o conector recusa migration com `DROP … IF EXISTS`/`TRUNCATE`) + `_v2_suite` + o review (`_v3_review`, `_v4_has_work`, delta em `012`), as 21 funções = arquivo por md5 de `prosrc`; edge `ob-cx-enrich` **v2** = arquivo (md5 `d9a0d35c…`, pela CLI); cron `ob_cx_enrich_poll` (`010`). Suítes `009` **29/29**, `010` **7/7**, `011` **37/37** com **35 de 35** mutantes, `006` **12/12**. Sonda `ob-cx-probe-apify` desativada (410). Integração com 5 conexões: perfis e empresas colhidos **pelo cron**, US$ 0,0401, 5/5 com empresa por página, zero uso da sessão (README). ⚠️ Gesto da dona: **apagar a sonda `ob-cx-probe-apify` pelo painel**. ⚠️ **O tempo de 811 perfis não foi medido** — só o run de 5 (~10 s, quase só partida); a medição é o 1º run da rede inteira.

## Visão geral

A parte assíncrona e **a única que gasta dinheiro**: a edge `ob-cx-enrich` planeja, dispara, colhe e cancela runs da
Apify para enriquecer **pessoa e empresa sem usar a sessão de ninguém** (RF-06/07), e o cron `ob_cx_enrich_poll` colhe
o resultado enquanto o usuário faz outra coisa (RF-03).

Vem antes da triagem por dois motivos: define o que a nota pode afirmar (RF-12) e é de onde sai a **empresa** — que
não existe na lista (prova do RF-33) e sem a qual a regra de bloqueio da 4.0 não casa com nada.

<skills>
### Conformidade com skills

- **`supabase`** — `deploy_edge_function`, `apply_migration`, `query_logs`, Edge Function Secrets.
- **`supabase-postgres-best-practices`** — `pg_cron`, escritor único, idempotência de colheita.
- **`outbound-campaigns:motor-outbound-base`** — o padrão de lote/orçamento/retomada do enriquecimento.
</skills>

<requirements>
- **Contrato da edge:** `{action:"plan"|"start"|"poll"|"cancel", round_id}` → `{reuso, a_buscar, custo_projetado,
  runs}`. `plan` é **read-only** e é o que responde "quanto tempo leva e quanto custa" **antes** de gastar (regra de UX
  do PRD).
- **Run assíncrono, sempre.** `POST /v2/acts/{ator}/runs` + `GET /v2/actor-runs/{runId}` +
  `/v2/datasets/{id}/items?offset&limit`. O caminho síncrono (`run-sync-get-dataset-items`) **não é usado**: trava em
  300 s, devolve 408 e o run **continua rodando** — paga-se e perde-se o resultado.
- **Teto duro no próprio run:** `maxTotalChargeUsd` e `maxItems`. Nenhuma projeção substitui o teto; o gasto nunca
  passa do `budget_usd` da rodada, e `spent_usd` é atualizado com o **custo real** do run, não com o projetado.
- **Um teto só para a rodada** (decisão 24): a meta do PRD é **US$ 15 por rodada**, e perfil + empresa saem do mesmo
  `budget_usd`. Dois tetos independentes somariam acima da meta sem ninguém violar nenhum deles. No pior preço de
  tabela, 1.500 conexões dão ~US$ 12 só de Apify — a folga é pequena e tem de ser calculada no `plan`, não assumida.
- **`profileScraperMode` tem de ser fixado explicitamente** no run do ator de perfil (`"no email"`, US$ 4/mil, contra
  US$ 10/mil no modo com e-mail). A feature **não** usa e-mail: ele não serve à mensagem de LinkedIn, e o default do
  ator nunca foi conferido.
- **O contrato de entrada é por ator, mas a divergência registrada era falso alarme:** o ator de perfil aceita
  `queries` **e** `publicIdentifiers` (conferido no schema dele). O que precisa de prova é outra coisa — o **elo
  pessoa → empresa**: a URL da empresa vem de `experience[].companyLinkedinUrl`, **não** de `currentPosition`, e às
  vezes é URL de busca em vez de página. Sem esse elo, o ator de empresa recebe entrada inútil.
- **`201` com zero linha é FALHA** (`zero_linhas`), nunca "essa pessoa não tem dados". `FAILED`/`ABORTED` ⇒ item
  `sem_dado` **com motivo** (RF-10), que não é erro da rodada: fica registrado e a pessoa sai.
- **Casamento da linha com quem a pediu** por `originalQuery`/`requestId`, que o ator devolve.
- **Cache sem prazo e reusado** (RF-11): `ob_cx_profiles`/`ob_cx_companies` por `public_identifier` e por empresa. O
  `plan` mostra `reuso` × `a_buscar`, e rodar outra oferta sobre a mesma rede **não paga de novo** (RF-32).
- **`ob_leads.company` depende disto.** A empresa enriquecida é o que faz o nível "provável" do bloqueio casar na 4.0 e
  na 7.0; empresa vazia é um item que a 4.0 tem de tratar, não um silêncio.
- **Cron `ob_cx_enrich_poll` em minutos ÍMPARES: `17,27,47,57 * * * *`.** ⚠️ Correção de um erro do techspec: os
  minutos antigos (`6,16,…,56`) eram **todos pares** e `ob_tick_*` roda `*/2` — colidiriam em **100%** das execuções,
  o oposto do que estava escrito. Os ímpares disponíveis excluem `…9` (`ob_eng_tick`), `…3` (`ob_drain_email`) e `37`
  (`ob_li_comment_watch`). ⚠️ E vale **raciocinar sobre quando o pg_net DRENA**, não sobre quando o cron roda — ele
  flusha em rajada (medido: ~2 min depois, 17 chamadas num segundo).
- **Colheita idempotente:** colher o mesmo run duas vezes não duplica linha, não soma custo duas vezes e não reabre
  item removido. `poll` respeita teto de tempo e lote, e devolve `reinvocar` em vez de estourar o limite da edge.
- **LGPD:** gravar **só o que decide**; o payload cru do ator **não** é persistido. A rede inteira é enriquecida,
  inclusive quem nunca será contatado.
- **Observabilidade:** view `ob_cx_cost_daily`, `ob_cx_enrich_runs` com ator, `runId`, `datasetId`, itens e custo real,
  e evento por fase em `ob_cx_events`. A espera é visível pela view — **alerta no Discord fica fora** (acrescentar ramo
  a `ob_engine_alerts` é recortar um corpo vivo de 33 KB e exige prova reversa por md5).
- **`APIFY_API_TOKEN` fica nos Edge Function Secrets** (criado em 13/10), **não** no Vault.
- ⚠️ **Contrato CX-27:** esta tarefa cria o **elo run → pedidos** (para um run `FAILED` saber quem marcar `sem_dado`) e
  o registro do custo de **OpenRouter** por chamada que a 5.0 vai usar — nas tabelas `ob_cx_*`, sem tocar o motor.
- ⚠️ **Contrato CX-33 (herdado da 2.0):** o motivo **`fora_da_rede`** é **reservado à listagem** — ela marca quem sumiu
  da rede e o desfaz se a pessoa reaparecer. A 3.0 **nunca** grava esse motivo e **nunca** enriquece item `sem_dado`
  com `motivo = 'fora_da_rede'` (pagaria para enriquecer quem não é mais conexão). Retentar `sem_dado` da própria 3.0
  (ex.: run que falhou) é permitido; o de outro motivo, não.
- A 3.0 enriquece só itens `listado`. Se a última listagem devolveu **`queda_suspeita: true`**, a rede veio menor do que
  a rodada tinha e ninguém foi marcado — **relistar antes de enriquecer**, para não pagar por quem já saiu.
</requirements>

## Subtarefas

- [x] 3.1 **Três provas antes de escrever o adaptador**, com chamadas de 1 item: (a) `profileScraperMode` fixado e o
  preço que ele cobra; (b) o elo pessoa → empresa (`experience[].companyLinkedinUrl`), medindo quantas vezes vem URL
  de busca; (c) o preço real do ator de empresa (tabela diz US$ 3 e US$ 4 em lugares diferentes). Registrar os três
  como contrato.
- [x] 3.2 Migration do escritor único da colheita, a atualização de `spent_usd` e a view `ob_cx_cost_daily`.
- [x] 3.3 Edge `ob-cx-enrich` com as quatro ações, lote, orçamento e retomada, no padrão do `ob-enrich-leads`.
- [x] 3.4 Cron `ob_cx_enrich_poll` em `17,27,47,57`, com o segredo lido do Vault dentro do SQL.
- [x] 3.5 Suíte Node da edge (sem rede) + suíte de banco do escritor e da view.
- [x] 3.6 Integração real com **5 conexões** da rodada de teste, com o "sim" da dona antes de qualquer run pago;
  medir tempo e custo e comparar com o teto.
- [x] 3.7 Snapshots, `INDEX.md`, `CREDENCIAIS.md` (`APIFY_API_TOKEN`) e contratos no `conexoes/README.md`.

## Detalhes de implementação

Ver `techspec.md` § "Pontos de integração" (as quatro linhas da Apify), § "Visão dos componentes" (cron e minutos) e
§ "Considerações técnicas → decisão 4". O padrão de lote/orçamento/retomada a copiar é
`../../enriquecimento/edge-functions/ob-enrich-leads/index.ts`. Os números medidos (tempos, campos por ator, custo de
tabela) estão em [`../../CLAUDE.md`](../../CLAUDE.md) § "(b) Enriquecer perfil e empresa sem sessão".

**Decisão de ator (24):** **manter** `harvestapi~linkedin-profile-scraper` e `harvestapi~linkedin-company`, sob as
três provas da 3.1 — eles foram os provados em 13/10 e entregam todos os campos que a nota precisa. Plano B
registrado, se o elo pessoa → empresa não se sustentar: `dev_fusion~linkedin-profile-scraper` resolve pessoa **e**
empresa numa chamada a US$ 10/mil, perdendo sede, especialidades e ano de fundação. Descartados por falta de campo ou
por um perfil por run: `apimaestro/profile-detail`, `up2data` (sem `skills`), `apimaestro/company-detail`.

## Critérios de sucesso

- `plan` devolve `reuso`, `a_buscar` e `custo_projetado` **sem gastar nada**, e o número bate com o que o `start`
  cobra depois.
- O custo real do run **nunca** passa do teto, e o teto está no próprio run (`maxTotalChargeUsd`), não só na nossa
  conta. Perfil + empresa somados cabem no `budget_usd` único.
- `profileScraperMode` aparece explicitamente no corpo do run (nenhum default implícito).
- Campo de entrada errado é detectado como `zero_linhas` e **não** como "não tem dados".
- Run `FAILED`/`ABORTED` deixa os itens `sem_dado` com motivo legível, e a rodada segue.
- Chamar `poll` duas vezes no mesmo run não duplica item nem custo; a rodada interrompida no meio continua.
- Rodar uma **segunda oferta** sobre a mesma rede gasta ~zero (reuso do cache).
- **O tempo de 811 perfis é medição, não extrapolação:** registrar o número real observado.

## Testes da tarefa

- [x] **Testes unitários** — Node: as quatro ações, classificação de erro (`secret_ausente` × `secret_lookup_failed` ×
  `http_429` × `apify_run_failed` × `zero_linhas`), lote e `reinvocar`, teto de tempo, `profileScraperMode` sempre
  presente no corpo; banco: colheita idempotente, custo real, `sem_dado` com motivo, `ob_cx_cost_daily`, teto único
  respeitado somando perfil + empresa.
- [x] **Testes de integração** — a rodada de 5 da 3.6, auditada por `net._http_response` em **forma** (chave, tipo,
  tamanho — nunca texto de perfil) e por `ob_cx_enrich_runs.cost_usd` contra o teto; o cron executando pelo menos uma
  colheita real (`cron.job_run_details` — vazio significa que **não rodou**) e **sem colidir** com o `ob_tick` no
  mesmo segundo.
- [ ] **Testes E2E** — não se aplica nesta tarefa.

## Arquivos relevantes

- `techspec.md` § "Pontos de integração" · § "Visão dos componentes" · decisão 4.
- `../../CLAUDE.md` § prova de premissa (b) — atores, campos, tempos e custo.
- `../../enriquecimento/edge-functions/ob-enrich-leads/index.ts` — lote, orçamento, retomada.
- `revisao-do-plano.md` § "Ator da Apify" — a comparação que sustenta a decisão 24.
- **Criados (proposta):** `edge-functions/ob-cx-enrich/index.ts` · `../../009_ob_cx_enrich_apply.sql` + `.test.sql` ·
  `../../010_ob_cx_enrich_cron.sql` · `../../011_ob_cx_enrich.unit.test.mjs`.
